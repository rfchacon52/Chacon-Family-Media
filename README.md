# Chacon Family Photo Gallery (AWS EKS + Piwigo + MySQL)

100% Infrastructure-as-Code deployment of [Piwigo](https://piwigo.org/) on **Amazon EKS** in private subnets with **MySQL 8.4** (EBS `gp3`), shared **Amazon EFS** storage, private **Amazon S3** photo storage via **IRSA**, and optional **ACM + Route 53 HTTPS**—automated through **GitHub Actions** using native S3 state locking (`use_lockfile = true`).

---

## Architecture & Network Diagram

> `![Chacon Family AWS Network Diagram](docs/network-diagram.png)`

```mermaid
flowchart TB
    Users(["External Users / Internet"])
    R53["Route 53 + ACM TLS<br/>(Optional: enable_https = true)"]
    IGW["Internet Gateway (IGW)"]
    EKS_CP["Amazon EKS Control Plane<br/>(chacon-cluster) + OIDC / IRSA"]
    S3["Amazon S3 Bucket<br/>(chacon-gallery-photos-xxxx)"]
    EFS["Amazon EFS<br/>(piwigo-efs-pvc: /config & /gallery)"]

    Users <--> R53 <--> IGW

    subgraph VPC["AWS VPC: chacon-cluster-vpc (10.0.0.0/16)"]
        S3_EP["S3 VPC Gateway Endpoint<br/>($0 NAT Data Cost)"]

        subgraph AZA["Availability Zone A (us-east-1a)"]
            subgraph PUB_A["Public Subnet A (10.0.1.0/24)"]
                NAT["NAT Gateway + Elastic IP"]
                NLB_A["Internet-Facing NLB"]
            end

            subgraph PRIV_A["Private Subnet A (10.0.11.0/24)"]
                NODE_A["EKS Spot Worker Node<br/>(t3a/t3.medium)"]
                ING_A["Ingress-Nginx Pod"]
                SVC["K8s Services (ClusterIP)<br/>piwigo-service / piwigo-mysql"]
                PIW_1["Piwigo Pod (Replica 1)"]
                MYSQL["MySQL 8.4 Pod<br/>(EBS gp3 PVC: data-piwigo-mysql-0)"]
                MT_A["EFS Mount Target A<br/>(TCP 2049)"]
            end
        end

        subgraph AZB["Availability Zone B (us-east-1b)"]
            subgraph PUB_B["Public Subnet B (10.0.2.0/24)"]
                NLB_B["Internet-Facing NLB"]
            end

            subgraph PRIV_B["Private Subnet B (10.0.12.0/24)"]
                NODE_B["EKS Spot Worker Node<br/>(t3a/t3.medium)"]
                ING_B["Ingress-Nginx Pod"]
                PIW_2["Piwigo Pod (Replica 2)"]
                MT_B["EFS Mount Target B<br/>(TCP 2049)"]
            end
        end
    end

    %% Inbound user traffic
    IGW --> NLB_A
    IGW --> NLB_B
    NLB_A --> ING_A --> SVC --> PIW_1
    NLB_B --> ING_B --> SVC --> PIW_2

    %% Database & shared EFS storage
    PIW_1 & PIW_2 --> MYSQL
    PIW_1 & PIW_2 -. "RWX NFS (2049)" .-> MT_A & MT_B -.-> EFS

    %% Outbound egress via single NAT Gateway
    NODE_A & NODE_B -. "Outbound Internet" .-> NAT --> IGW

    %% Control plane & private S3 endpoint
    EKS_CP <--> NODE_A & NODE_B
    NODE_A & NODE_B -. "IRSA + Private Route" .-> S3_EP -.-> S3
```

---

## Repository Layout

```text
.
├── .github/workflows/
│   └── main.yml               # Manual plan / apply / destroy CI/CD pipeline
├── docs/
│   └── network-diagram.png    # Optional static architecture graphic
├── scripts/
│   └── update-lockfile.sh     # Refreshes cross-platform .terraform.lock.hcl
├── .terraform.lock.hcl        # Pinned provider hashes (linux_amd64 + macOS)
├── versions.tf                # Terraform/provider versions, S3 backend, exec auth
├── backup.tf                  # Daily AWS Backup plan for the project's EFS and S3 resources
├── autoscaler.tf              # EKS Cluster Autoscaler, IRSA permissions, and node-group discovery
├── Backup_restore.md          # Backup coverage, schedule, and restore procedures
├── variables.tf               # Input variables, AZ data source, CIDR locals
├── vpc.tf                     # VPC, public/private subnets, NAT GW, S3 Endpoint
├── s3.tf                      # Hardened private S3 gallery bucket
├── eks.tf                     # EKS cluster, private Spot nodes, OIDC/IRSA
├── storage.tf                 # EBS/EFS CSI add-ons, EFS filesystem, StorageClasses, PVCs
├── mysql.tf                   # Auto-generated DB secrets, MySQL 8.4 Deployment & Service
├── dns_tls.tf                 # Optional ACM TLS certificate & Route 53 CNAME
├── k8s.tf                     # Ingress-Nginx (NLB) & 2-replica EFS-backed Piwigo app
├── outputs.tf                 # Cluster, NAT, EFS, IRSA, URL, & sensitive DB outputs
└── README.md
```

---

## Terraform File Breakdown (`.tf`)

| File | Responsibility | Key Resources |
| :--- | :--- | :--- |
| **`versions.tf`** | Pins Terraform (`>= 1.17.0`) and providers (`aws`, `helm`, `kubernetes`, `random`, `tls`), declares `backend "s3" {}` for dynamic CI `-backend-config` flags, and uses `aws eks get-token` exec auth to avoid 15-minute token timeouts. | `terraform`, `provider "aws"`, `provider "kubernetes"`, `provider "helm"` |
| **`variables.tf`** | Defines configurable inputs (`aws_region`, `cluster_name`, `node_instance_types`, `mysql_database`, `mysql_user`, `enable_https`, `route53_zone_name`, `domain_name`), fetches available AZs, and sets VPC/subnet CIDRs. | `variable.*`, `data.aws_availability_zones.available`, `locals` |
| **`vpc.tf`** | Creates multi-AZ networking: public subnets (`10.0.1.0/24`, `10.0.2.0/24`) for the NLB and single NAT Gateway, private subnets (`10.0.11.0/24`, `10.0.12.0/24`) for EKS ENIs, Spot nodes, and EFS mount targets, standalone `aws_route` rules, and a free S3 Gateway Endpoint. | `aws_vpc`, `aws_internet_gateway`, `aws_subnet`, `aws_nat_gateway`, `aws_route_table`, `aws_vpc_endpoint.s3` |
| **`s3.tf`** | Provisions a uniquely named gallery bucket with Public Access Block, `BucketOwnerEnforced` ownership, versioning, and AES-256 encryption. | `random_id.suffix`, `aws_s3_bucket.photos`, `aws_s3_bucket_*` |
| **`backup.tf`** | Creates an AWS Backup vault, daily 05:00 UTC plan with 35-day retention, service role, and EFS/S3/MySQL EBS resource selections. | `aws_backup_vault`, `aws_backup_plan`, `aws_backup_selection`, `aws_iam_role.backup`, `aws_ec2_tag.mysql_ebs_backup` |
| **`autoscaler.tf`** | Deploys the EKS Cluster Autoscaler with IRSA, narrowly scoped Auto Scaling permissions, and discovery tags on the managed Spot node group's Auto Scaling group. | `helm_release.cluster_autoscaler`, `aws_iam_role.cluster_autoscaler`, `aws_autoscaling_group_tag` |
| **`eks.tf`** | Creates EKS control-plane/node IAM roles, 7-day CloudWatch control-plane logs (`api`, `audit`, `authenticator`), EKS cluster (`API_AND_CONFIG_MAP`), private Spot nodes (`t3a.medium`/`t3.medium`), and an OIDC provider + least-privilege IRSA role scoped to `piwigo:piwigo-sa`. | `aws_eks_cluster`, `aws_eks_node_group`, `aws_cloudwatch_log_group`, `aws_iam_openid_connect_provider`, `aws_iam_role.piwigo_s3_role` |
| **`storage.tf`** | Installs managed `aws-ebs-csi-driver` and `aws-efs-csi-driver` EKS add-ons with IRSA roles, provisions an encrypted EFS filesystem with private-subnet mount targets (TCP 2049 from EKS SG), and creates `gp3-ebs`/`efs-sc` StorageClasses plus `data-piwigo-mysql-0` (10Gi RWO) and `piwigo-efs-pvc` (20Gi RWX). | `aws_eks_addon`, `aws_efs_file_system`, `aws_efs_mount_target`, `kubernetes_storage_class_v1`, `kubernetes_persistent_volume_claim_v1` |
| **`mysql.tf`** | Generates 24-character `random_password` secrets (no plaintext passwords in Git), stores them in `mysql-secret`, deploys MySQL 8.4 (`Recreate` strategy for RWO EBS) with TCP probes, and exposes `piwigo-mysql` (`ClusterIP:3306`). | `random_password`, `kubernetes_secret_v1`, `kubernetes_deployment_v1.mysql`, `kubernetes_service_v1.mysql` |
| **`dns_tls.tf`** | Optional HTTPS layer (`enable_https = true`). Requests an ACM cert, creates Route 53 DNS validation records, awaits issuance, and points `domain_name` (CNAME) to the Ingress-Nginx NLB. | `aws_acm_certificate`, `aws_route53_record`, `aws_acm_certificate_validation` |
| **`k8s.tf`** | Installs `ingress-nginx` via Helm (internet-facing cross-zone NLB with optional ACM TLS on 443), creates the `piwigo` namespace and IRSA-annotated `piwigo-sa`, deploys 2 AZ-spread Piwigo pods mounting EFS at `/config` and `/gallery`, and configures the ClusterIP Service and Ingress. | `helm_release.nginx_ingress`, `kubernetes_namespace_v1`, `kubernetes_service_account_v1`, `kubernetes_deployment_v1.piwigo`, `kubernetes_ingress_v1` |
| **`outputs.tf`** | Exposes operational details (`piwigo_url`, `nlb_hostname`, `cluster_name`, `nat_gateway_public_ip`, `efs_file_system_id`, `s3_bucket_name`, `mysql_service_host`) and sensitive MySQL credentials. | `output.*` |

See [Backup_restore.md](./Backup_restore.md) for AWS Backup setup, coverage limitations, and EFS/S3 restore procedures.

---

## EKS Cluster Autoscaling

`autoscaler.tf` installs the Kubernetes Cluster Autoscaler using the official Helm chart (`9.61.0`). Its image tag is derived from the EKS cluster's Kubernetes minor version so the autoscaler stays compatible with the control plane.

- The autoscaler discovers only the `spot-workers` managed node group's Auto Scaling group using the `k8s.io/cluster-autoscaler/*` tags.
- It scales nodes when pods cannot be scheduled and can scale down underutilized nodes when workloads can be safely moved. It does not change application replica counts; use an HPA separately if pod-level scaling is needed.
- The group remains bounded by `min_size = 1` and `max_size = 3` in `eks.tf`. The autoscaler changes desired capacity; Terraform ignores desired-size drift so it will not undo autoscaler decisions.
- It may drain nodes with reschedulable `kube-system` pods (for example, CoreDNS) so the small node group can scale down; DaemonSet workloads are recreated on remaining nodes after a node is removed.
- The autoscaler runs in `kube-system` with IRSA. Read-only discovery permissions use `*`; capacity-changing permissions are restricted to this node group's Auto Scaling group.
- Scaling capacity up can increase EC2/Spot costs. Actual Spot capacity is subject to AWS availability.

After applying, verify the controller and inspect its logs:

```bash
kubectl get deployment cluster-autoscaler -n kube-system
kubectl logs deployment/cluster-autoscaler -n kube-system --tail=100
```

---

## Helper Script (`scripts/update-lockfile.sh`)

Because infrastructure, storage, MySQL, and Piwigo are all managed by Terraform, no manual deployment scripts are required. Keep this one script for refreshing provider hashes locally whenever you upgrade providers in `versions.tf`:

```bash
#!/usr/bin/env bash
set -euo pipefail

terraform providers lock \
  -platform=linux_amd64 \
  -platform=darwin_arm64 \
  -platform=darwin_amd64
```

---

## Prerequisites

* **GitHub Repository Secrets:** `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` (or OIDC role) with permissions for `autoscaling`, `backup`, `ec2`, `eks`, `iam` (including `iam:PassRole`), `s3`, `elasticfilesystem`, `logs`, and (if using HTTPS) `acm` and `route53`.
* **Github actions `.github/workflows/main.yml` 
---

## Deployment & Teardown Runbook

### 1. Deploy the Full Stack (GitHub Actions)

1. Commit and push all `.tf` files, `.terraform.lock.hcl`, and `.github/workflows/main.yml` to `main`.
2. Open **Actions** -> **Chacon-Family-Workflow** -> **Run workflow**.
3. Run `action: plan` to review the execution plan, then run `action: apply`.
4. *(Optional HTTPS)* Add a `terraform.tfvars` file (or pass `TF_VAR_*` env vars) before running `apply`:
   ```hcl
   enable_https      = true
   route53_zone_name = "yourdomain.com"
   domain_name       = "photos.yourdomain.com"
   ```

### 2. Retrieve Credentials & Complete the Piwigo Setup Wizard

Connect `kubectl` locally and pull the auto-generated database password and Piwigo URL:

```bash
aws eks update-kubeconfig --name chacon-cluster --region us-east-1

# Print Piwigo URL (NLB hostname)
kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='http://{.status.loadBalancer.ingress[0].hostname}{"\n"}'

# Print auto-generated MySQL application password
kubectl get secret mysql-secret -n piwigo \
  -o jsonpath='{.data.mysql-password}' | base64 -d && echo
```

Open the URL in your browser and enter the database settings in the Piwigo installer:
* **Host:** `piwigo-mysql`
* **User:** `piwigo`
* **Password:** `<decoded mysql-password from above>`
* **Database name:** `piwigo`

### 3. Teardown (Stop EKS, NAT Gateway, EBS, & EFS Billing)

Run **Actions** -> **Chacon-Family-Workflow** -> **Run workflow** with:
* `action`: `destroy`
* `confirm_destroy`: `DESTROY`

Because Terraform owns the Helm release, Kubernetes PVCs (`reclaim_policy = "Delete"`), EFS mount targets, and EKS cluster, `terraform destroy` tears down resources in reverse dependency order cleanly.

### 4. Outputs
```text
Outputs:
cluster_endpoint = "https://3EC9B09E0E45DF97AFD4FBF45B980373.gr7.us-east-1.eks.amazonaws.com"
cluster_name = "chacon-cluster"
efs_file_system_id = "fs-0b89e7655a8945971"
mysql_database = "piwigo"
mysql_password = <sensitive>
mysql_root_password = <sensitive>
mysql_service_host = "piwigo-mysql"
mysql_user = "piwigo"
nat_gateway_public_ip = "54.158.110.221"
nlb_hostname = "ac0b6bbcfe51a45f6a5b35bc650d2285-240672c007df4672.elb.us-east-1.amazonaws.com"
piwigo_irsa_role_arn = "arn:aws:iam::***:role/chacon-cluster-piwigo-s3-role"
piwigo_url = "http://ac0b6bbcfe51a45f6a5b35bc650d2285-240672c007df4672.elb.us-east-1.amazonaws.com"
s3_bucket_name = "chacon-gallery-photos-ad65f180"
```

### 5. Final steps update-kubeconfig and and check that pods are running
Verify your active AWS CLI identity and cluster status
Run the commands below (replace us-east-1 if you deployed chacon-cluster 

aws sts get-caller-identity
aws eks describe-cluster \
  --name chacon-cluster \
  --region us-east-1 \
  --query "cluster.{status:status,endpoint:endpoint,publicAccess:resourcesVpcConfig.endpointPublicAccess}"

Verification: The first command prints the AWS account and IAM principal you intend to use; the second returns "status": "ACTIVE".

Add chacon-cluster to ~/.kube/config
Run update-kubeconfig to write the cluster endpoint, certificate authority, and aws eks get-token exec authenticator into your kubeconfig (adding --alias chacon-cluster keeps the context name short):

aws eks update-kubeconfig \
  --region us-east-1 \
  --name chacon-cluster \
  --alias chacon-cluster

Verification: The output displays Added new context chacon-cluster to /Users/rchacon/.kube/config (or Updated context... if it already existed).

 **Confirm** chacon-cluster is the active context
  kubectl config current-context
Verification: The command returns chacon-cluster.

**Verify Pods are running** 
kubectl get pods -A
```text
NAMESPACE       NAME                                        READY   STATUS    RESTARTS   AGE
ingress-nginx   ingress-nginx-controller-56b4f49c8b-5np9r   1/1     Running   0          43m
kube-system     aws-node-pnght                              2/2     Running   0          44m
kube-system     aws-node-v9859                              2/2     Running   0          44m
kube-system     coredns-5cc864d5d8-h68j4                    1/1     Running   0          47m
kube-system     coredns-5cc864d5d8-qfpg9                    1/1     Running   0          47m
kube-system     ebs-csi-controller-665864484f-nnjzr         6/6     Running   0          43m
kube-system     ebs-csi-controller-665864484f-r6drv         6/6     Running   0          43m
kube-system     ebs-csi-node-gskmh                          3/3     Running   0          43m
kube-system     ebs-csi-node-jv6sw                          3/3     Running   0          43m
kube-system     efs-csi-controller-5c954555f5-bx8l4         3/3     Running   0          43m
kube-system     efs-csi-controller-5c954555f5-vqplv         3/3     Running   0          43m
kube-system     efs-csi-node-6qmx6                          3/3     Running   0          43m
kube-system     efs-csi-node-wn2x6                          3/3     Running   0          43m
kube-system     kube-proxy-5qj69                            1/1     Running   0          44m
kube-system     kube-proxy-zfqxn                            1/1     Running   0          44m
piwigo          mysql-548ff44dd8-vxvr6                      1/1     Running   0          43m
piwigo          piwigo-app-bdcc76768-b76wn                  1/1     Running   0          42m
piwigo          piwigo-app-bdcc76768-hsb2w                  1/1     Running   0          42m

```
### 6. Install K9s for troubleshooting and view configs
```text
   export TERM=xterm-256color
   export KUBE_EDITOR=vim
   brew install derailed/k9s/k9s
```

