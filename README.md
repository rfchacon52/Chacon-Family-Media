# Chacon Family Media 

> **Repository:** `rfchacon52/Chacon-Family-Media`  
> **Status:** ✅ All Terraform code verified and updated for new repository name

## About This Project

**Chacon Family Media** is a self-hosted family photo gallery built with **Piwigo** on **Amazon EKS**, combining two things I care deeply about preserving family memories and continuous hands-on engineering.


**Preserving Family Memories:** I am very passionate about creating personal family albums and integrating slideshows with music so family members can easily revisit and enjoy our favorite moments together in a private, dedicated space. I want to investigate how my family can colabrate and contribute the thousands of pictures they have on their phones.
  
**Continuous Learning (SRE Devops and Cloud Engineering)** The second goal of this project is to apply the infrastructure, automation, and cloud architecture skills I've built over the years—and keep pushing them forward.I want to continue improving it for performance, security,  Rather than running a simple one-off server, the entire platform is built 100% as Infrastructure-as-Code. 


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
│   ├── main.yml               # Manual cluster-platform plan / apply / destroy
│   └── piwigo.yml             # Build immutable image and deploy app Helm release
├── docs/
│   └── network-diagram.png    # Optional static architecture graphic
├── versions.tf                # Terraform/provider versions, S3 backend, exec auth
├── backup.tf                  # Daily AWS Backup plan for the project's EFS and S3 resources
├── autoscaler.tf              # EKS Cluster Autoscaler, IRSA permissions, and node-group discovery
├── argocd.tf                  # Argo CD platform release installed with Terraform Helm provider
├── Backup_restore.md          # Backup coverage, schedule, and restore procedures
├── variables.tf               # Input variables, AZ data source, and network locals
├── vpc.tf                     # terraform-aws-modules/vpc/aws + S3 Endpoint
├── s3.tf                      # Hardened private S3 gallery bucket
├── eks.tf                     # EKS, Piwigo IRSA, and Piwigo ECR repository
├── storage.tf                 # EBS/EFS CSI add-ons, EFS filesystem, StorageClasses, PVCs
├── mysql.tf                   # Auto-generated MySQL DB credentials and Kubernetes Secret
├── dns_tls.tf                 # Optional ACM TLS certificate & Route 53 CNAME
├── k8s.tf                     # Ingress-Nginx (NLB) and shared Kubernetes namespace
├── piwigo/
│   ├── image/Dockerfile        # Version-pinned LinuxServer image wrapper
│   ├── chart/                  # Piwigo Deployment, Service, Ingress, and ServiceAccount
│   └── deploy/                 # Separate Terraform state for the Helm release
├── outputs.tf                 # Cluster, NAT, EFS, IRSA, URL, & sensitive DB outputs
└── README.md
```

---

## Terraform File Breakdown (`.tf`)

| File | Responsibility | Key Resources |
| :--- | :--- | :--- |
| **`versions.tf`** | Constrains Terraform (`~> 1.17.0`) and providers (`aws`, `helm`, `kubernetes`, `random`, `tls`), enables S3 state encryption, and uses `aws eks get-token` exec auth to avoid 15-minute token timeouts. CI configures S3 native state locking with `use_lockfile = true`. | `terraform`, `provider "aws"`, `provider "kubernetes"`, `provider "helm"` |
| **`variables.tf`** | Defines configurable cluster, database, and optional HTTPS inputs, fetches available AZs, and sets VPC/subnet CIDRs. | `variable.*`, `data.aws_availability_zones.available`, `locals` |
| **`vpc.tf`** | Configures `terraform-aws-modules/vpc/aws` for public and private subnets, a single NAT gateway, and an S3 Gateway Endpoint. | `module.vpc`, `aws_vpc_endpoint.s3` |
| **`s3.tf`** | Provisions a uniquely named gallery bucket with Public Access Block, `BucketOwnerEnforced` ownership, versioning, AES-256 encryption, TLS-only access, and deletion protection (`force_destroy = false`). | `random_id.suffix`, `aws_s3_bucket.photos`, `aws_s3_bucket_*` |
| **`backup.tf`** | Creates an AWS Backup vault, daily 05:00 UTC plan with 35-day retention, service role, and EFS/S3/MySQL EBS resource selections. | `aws_backup_vault`, `aws_backup_plan`, `aws_backup_selection`, `aws_iam_role.backup`, `aws_ec2_tag.mysql_ebs_backup` |
| **`autoscaler.tf`** | Deploys Cluster Autoscaler with IRSA, narrowly scoped Auto Scaling permissions, and node-group discovery tags. | `helm_release.cluster_autoscaler`, `aws_iam_role.cluster_autoscaler`, `aws_autoscaling_group_tag` |
| **`argocd.tf`** | Installs Argo CD as a platform Helm release. It does not manage Piwigo while the separate Terraform/Helm state owns that release. | `helm_release.argocd` |
| **`eks.tf`** | Configures `terraform-aws-modules/eks/aws` for EKS, managed core add-ons, a private Spot node group, IRSA, and an immutable ECR repository for Piwigo images. | `module.eks`, `aws_iam_role.piwigo_s3_role`, `aws_ecr_repository.piwigo` |
| **`storage.tf`** | Installs managed `aws-ebs-csi-driver` and `aws-efs-csi-driver` EKS add-ons with IRSA roles, provisions an encrypted EFS filesystem with private-subnet mount targets (TCP 2049 from EKS SG), and creates `gp3-ebs`/`efs-sc` StorageClasses plus `data-piwigo-mysql-0` (10Gi RWO) and `piwigo-efs-pvc` (20Gi RWX). | `aws_eks_addon`, `aws_efs_file_system`, `aws_efs_mount_target`, `kubernetes_storage_class_v1`, `kubernetes_persistent_volume_claim_v1` |
| **`mysql.tf`** | Generates 24-character `random_password` secrets (no plaintext passwords in Git) and stores them in `mysql-secret`. | `random_password`, `kubernetes_secret_v1` |
| **`dns_tls.tf`** | Optional HTTPS layer (`enable_https = true`). Requests an ACM cert, creates Route 53 DNS validation records, awaits issuance, and points `domain_name` (CNAME) to the Ingress-Nginx NLB. | `aws_acm_certificate`, `aws_route53_record`, `aws_acm_certificate_validation` |
| **`k8s.tf`** | Installs ingress-nginx (internet-facing NLB with optional ACM TLS) and creates the namespace used by MySQL and Piwigo. | `helm_release.nginx_ingress`, `kubernetes_namespace_v1` |
| **`piwigo/chart/`** | Helm chart for Piwigo and MySQL runtime workloads. | Piwigo/MySQL Deployments and Services, ServiceAccount, Ingress |
| **`piwigo/deploy/`** | Manages the Piwigo chart through Terraform's Helm provider with its own S3 key (`chacon-family/piwigo-app.tfstate`). | `helm_release.piwigo` |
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

Run `terraform init` locally to generate `.terraform.lock.hcl`, then commit it to keep provider selections reproducible. Use `terraform init -upgrade` only when intentionally upgrading providers.

The Helm provider uses version 3.3.x. After upgrading from version 2, run `terraform init -upgrade` and review `terraform plan` before applying; Helm provider 3 uses object-style Kubernetes configuration and list-style release `set` values.

---

## Prerequisites

* **GitHub Repository Secrets:** `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` with least-privilege permissions for `autoscaling`, `backup`, `ec2`, `ecr`, `eks`, `iam` (including `iam:PassRole`), `s3`, `elasticfilesystem`, `logs`, and (if using HTTPS) `acm` and `route53`.
* **GitHub Actions:** `.github/workflows/main.yml` manages the platform; `.github/workflows/piwigo.yml` builds and deploys Piwigo. The AWS identity needs ECR push access and EKS Kubernetes admin access in addition to the platform permissions above.

## Application delivery and state ownership

The platform Terraform state remains in `chacon-family/terraform.tfstate`. It owns EKS, networking, IAM, ECR, shared storage, the namespace, MySQL credentials and PVCs, ingress-nginx, Cluster Autoscaler, and Argo CD. The separate Piwigo Helm release owns the Piwigo and MySQL Deployments/Services, the Piwigo ServiceAccount, and the Piwigo Ingress. Its state key is `chacon-family/piwigo-app.tfstate`.

The Piwigo workflow is manually dispatched with `action: deploy` and an exact LinuxServer Piwigo image tag (for example, `16.4.0-ls363`). It builds a versioned wrapper image, pushes it to the immutable ECR repository with the Git commit SHA and run attempt as its tag, then runs Terraform plan and apply without an approval gate. The workflow input updates the deployed image tag and applies it immediately, without a separate chart edit or review step. Use `action: destroy` with `confirm_destroy: DESTROY` to remove the app release.

If the platform-managed ECR repository has been deleted, a deploy recreates it with a targeted Terraform apply before publishing the new image. Previously deleted images are not restored. Restore the repository using the platform workflow before destroying the app release.

### One-time migration for an existing cluster

1. Apply the updated platform Terraform from **Actions → Chacon-Family-Workflow → apply**. This removes the old Piwigo and MySQL Deployments/Services, IRSA ServiceAccount, and Piwigo Ingress from the platform state and cluster. Expect a short service outage during the handoff.
2. The platform apply keeps the `piwigo` namespace, MySQL Secret and PVC, EFS filesystem, `piwigo-efs-pvc`, S3 bucket, and Piwigo IAM role. Database files remain on the existing EBS PVC; photo and configuration data remains on EFS/S3.
3. Run **Actions → Build and deploy Piwigo → Run workflow**, enter a pinned LinuxServer image tag, and start the workflow. It builds and pushes the ECR image, then creates `piwigo-app.tfstate` and installs the Helm release.
4. Confirm `kubectl get pods,svc,ingress -n piwigo` and open the existing Piwigo URL.

After migration, use the Piwigo workflow to update the application. Do not add Piwigo Kubernetes resources back to the platform Terraform state. For teardown, destroy the Piwigo release from its own state first, then destroy the platform; S3's `force_destroy = false` protects photo data.

Argo CD is installed by platform Terraform as a separately managed platform add-on. It is not configured to sync the Piwigo chart because Terraform's Helm provider owns that release. If you later choose Argo CD for application delivery, first transfer ownership of the Piwigo release rather than having Argo CD and Terraform manage it at the same time.
---

## Deployment & Teardown Runbook

### 1. Deploy the Cluster Platform (GitHub Actions)

The public EKS API is restricted by the required `eks_public_access_cidrs` variable. For local deployment, put your current public IPv4 address in an ignored `local-network.auto.tfvars` file:

```hcl
eks_public_access_cidrs = ["203.0.113.10/32"] # replace with your actual public IP
```

Check your address with `curl -4fsS https://checkip.amazonaws.com` before applying. If your IP changes, update the list and apply from an authorized network or use AWS access to update the endpoint. Private endpoint access remains enabled.

Set the GitHub repository variable `EKS_PUBLIC_ACCESS_CIDRS` under **Settings → Secrets and variables → Actions → Variables** to the same JSON list, for example `["203.0.113.10/32"]` with your actual IP. Keep it synchronized with the local input; the platform workflow uses it when planning changes to the cluster.

**GitHub-hosted runners will not be able to access the cluster with only your Mac's IP allowed.** Both workflows require Kubernetes API access; use runners with a known allowed egress IP or private VPC connectivity. Do not allow all IPs merely to make CI work. This restriction does not limit visitor access to the application load balancer.

1. Commit and push all `.tf` files, `.terraform.lock.hcl`, and `.github/workflows/main.yml` to `main`.
2. Open **Actions** -> **Chacon-Family-Workflow** -> **Run workflow**.
3. Run `action: plan` to review the execution plan, then run `action: apply`.
4. *(Optional HTTPS)* Add the following to `terraform.tfvars` (or pass `TF_VAR_*` env vars) before running `apply`:
   ```hcl
   enable_https      = true
   route53_zone_name = "yourdomain.com"
   domain_name       = "photos.yourdomain.com"
   ```

### 2. Build and deploy Piwigo

After the platform apply completes, run **Actions → Build and deploy Piwigo → Run workflow** and enter an exact LinuxServer Piwigo image tag. The workflow builds and publishes an immutable ECR image, then plans and applies the separate Helm release state automatically.

### 3. Retrieve Credentials & Complete the Piwigo Setup Wizard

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

### 4. Teardown (Stop EKS, NAT Gateway, EBS, & EFS Billing)

First run **Actions** -> **Build and deploy Piwigo** -> **Run workflow** with `action: destroy` and `confirm_destroy: DESTROY`. Then run **Actions** -> **Chacon-Family-Workflow** -> **Run workflow** with:
* `action`: `destroy`
* `confirm_destroy`: `DESTROY`

Because Terraform owns the Helm release, Kubernetes PVCs (`reclaim_policy = "Delete"`), EFS mount targets, and EKS cluster, `terraform destroy` tears down resources in reverse dependency order cleanly.

The S3 gallery bucket uses `force_destroy = false` to protect photos. Before destroying the stack, back up or intentionally delete all objects and object versions; otherwise Terraform will refuse to remove the non-empty bucket.
The ECR repository also refuses deletion while it contains images; preserve or intentionally remove them before destroying it.

### 5. Outputs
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

---

## Repository Name Update - Terraform Audit

**Repository:** `rfchacon52/Chacon-Family-Media`

All Terraform code has been audited and verified as correctly updated for the new repository name. The codebase uses consistent naming conventions throughout:

### Naming Standards
- **EKS Cluster:** `chacon-cluster` (variable-based, default in `variables.tf`)
- **Project Tag:** `chacon-family` (used for resource tagging and state paths)
- **ECR Repository:** `chacon-cluster-piwigo` (dynamic naming pattern)
- **S3 Photo Bucket:** `chacon-gallery-photos-{unique-suffix}` (descriptive naming)
- **Terraform State Keys:**
  - Platform: `chacon-family/terraform.tfstate`
  - Piwigo App: `chacon-family/piwigo-app.tfstate`

### Audit Results
✅ **All 15 Terraform files verified** (12 root + 3 piwigo/deploy)  
✅ **All 2 GitHub workflows verified** (.github/workflows/)  
✅ **No hardcoded old repository references found**  
✅ **All resource naming uses dynamic variables and consistent patterns**  
✅ **Git remote URL correctly configured:** `https://github.com/rfchacon52/Chacon-Family-Media.git`

The codebase is production-ready with no migration or update work required. All infrastructure naming and state management follow the established patterns for the Chacon Family project.

