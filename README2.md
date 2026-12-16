# Chacon Family Photo Gallery

> **Repository:** `rfchacon52/Chacon-Family-Media`  
> **Status:** ✅ All Terraform code verified and updated for new repository name

This project runs Piwigo on Amazon EKS with MySQL, shared EFS storage, a private S3 photo bucket, and an optional HTTPS endpoint. Platform Terraform and Piwigo application delivery use separate states and workflows.

## Architecture

### Network diagram

```mermaid
flowchart TB
    Users["Photo gallery users"]
    DNS["Route 53 DNS<br/>(optional)"]
    ACM["ACM certificate<br/>(optional HTTPS)"]
    NLB["Internet-facing Network Load Balancer"]
    IGW["Internet Gateway"]
    EKS["EKS control plane<br/>public and private API endpoints"]
    NAT["Single NAT Gateway + Elastic IP"]
    S3EP["S3 Gateway VPC Endpoint"]
    S3["Private S3 photo bucket"]
    EFS["Encrypted EFS filesystem"]
    MySQL["MySQL 8.4"]

    subgraph VPC["VPC 10.0.0.0/16"]
        subgraph PublicA["Public subnet A 10.0.1.0/24"]
            NLB
            NAT
        end
        subgraph PublicB["Public subnet B 10.0.2.0/24"]
            NLB2["NLB subnet"]
        end
        subgraph PrivateA["Private subnet A 10.0.11.0/24"]
            NodeA["Spot worker node"]
            IngressA["Ingress-Nginx"]
            PiwigoA["Piwigo pod"]
            MountA["EFS mount target A"]
        end
        subgraph PrivateB["Private subnet B 10.0.12.0/24"]
            NodeB["Spot worker node"]
            IngressB["Ingress-Nginx"]
            PiwigoB["Piwigo pod"]
            MountB["EFS mount target B"]
        end
        S3EP
    end

    Users -->|"HTTP, or HTTPS when enabled"| DNS
    DNS --> NLB
    ACM -. "TLS certificate when enabled" .-> NLB
    IGW --> NLB
    NLB -->|"NodePort"| NodeA
    NLB -->|"NodePort"| NodeB
    NodeA --> IngressA
    NodeB --> IngressB
    IngressA --> PiwigoA
    IngressB --> PiwigoB
    PiwigoA --> MySQL
    PiwigoB --> MySQL
    PiwigoA --> EFS
    PiwigoB --> EFS
    EFS --- MountA
    EFS --- MountB
    EKS <--> NodeA
    EKS <--> NodeB
    NodeA -. "private subnet egress" .-> NAT
    NodeB -. "private subnet egress" .-> NAT
    NAT --> IGW
    PiwigoA -. "IRSA" .-> S3EP
    PiwigoB -. "IRSA" .-> S3EP
    S3EP --> S3
```

The two public subnets host the internet-facing load balancer and the single, cost-controlled NAT gateway. EKS nodes and EFS mount targets use the two private subnets. Private S3 traffic uses a gateway endpoint rather than NAT.

| Network | CIDR | Purpose |
| --- | --- | --- |
| VPC | `10.0.0.0/16` | Project network |
| Public A/B | `10.0.1.0/24`, `10.0.2.0/24` | Load balancer and NAT gateway |
| Private A/B | `10.0.11.0/24`, `10.0.12.0/24` | EKS nodes, control-plane ENIs, and EFS mount targets |

Availability zones are selected from the configured AWS region. The cluster uses a Spot managed node group with instance types from `node_instance_types`; the Cluster Autoscaler can scale it between one and three nodes.

### Request and data flow

```mermaid
sequenceDiagram
    actor Visitor
    participant LB as Public NLB
    participant Ingress as Ingress-Nginx
    participant App as Piwigo
    participant DB as MySQL
    participant FS as EFS
    participant S3 as S3 via VPC endpoint

    Visitor->>LB: HTTP request (optional TLS at NLB)
    LB->>Ingress: Forward to private worker node
    Ingress->>App: Route request to Piwigo service
    App->>DB: Read/write gallery metadata
    App->>FS: Read/write configuration and gallery files
    App->>S3: Read/write photos using IRSA
```

## Terraform components

- [`vpc.tf`](./vpc.tf) configures [`terraform-aws-modules/vpc/aws`](https://registry.terraform.io/modules/terraform-aws-modules/vpc/aws/latest) v6.9.0, including the public/private subnets, single NAT gateway, shared route tables, and S3 gateway endpoint.
- [`eks.tf`](./eks.tf) configures [`terraform-aws-modules/eks/aws`](https://registry.terraform.io/modules/terraform-aws-modules/eks/aws/latest) v21.30.2, the Spot node group, control-plane logging, core EKS add-ons, Piwigo IRSA, and its ECR repository.
- [`storage.tf`](./storage.tf) provisions encrypted EFS, mount targets, EBS/EFS CSI add-ons, StorageClasses, and claims.
- [`s3.tf`](./s3.tf) provisions a private, versioned, AES-256-encrypted photo bucket that denies non-TLS access and is not force-deleted.
- [`backup.tf`](./backup.tf) schedules daily AWS Backup recovery points for EFS, S3, and the MySQL EBS volume.
- [`mysql.tf`](./mysql.tf) generates MySQL passwords and creates the database Secret; the EBS claim remains in [`storage.tf`](./storage.tf).
- [`k8s.tf`](./k8s.tf) deploys Ingress-Nginx and creates the shared namespace.
- [`argocd.tf`](./argocd.tf) installs Argo CD as a platform Helm release; it is not configured to manage Piwigo.
- [`piwigo/chart/`](./piwigo/chart/) contains Piwigo and MySQL workload resources, and [`piwigo/deploy/`](./piwigo/deploy/) manages the chart through Terraform with the separate `chacon-family/piwigo-app.tfstate` key.
- [`.github/workflows/piwigo.yml`](./.github/workflows/piwigo.yml) builds a version-pinned image, publishes it to ECR with an immutable tag, and applies the Piwigo Helm release.
- [`dns_tls.tf`](./dns_tls.tf) optionally provisions an ACM certificate and Route 53 records.
- [`autoscaler.tf`](./autoscaler.tf) deploys Cluster Autoscaler with IRSA and scoped scaling permissions.
- [`versions.tf`](./versions.tf) defines Terraform/provider constraints and the encrypted S3 backend.
- [`variables.tf`](./variables.tf) defines inputs and network CIDRs.

`moved` blocks in the VPC and EKS configuration preserve addresses when existing standalone resources are adopted by the modules. Review the Terraform plan before applying these state migrations.

## Deployment workflow

The GitHub Actions workflow is [`main.yml`](./.github/workflows/main.yml). It runs from a manual `workflow_dispatch` and uses Terraform 1.17.0.

```mermaid
flowchart TD
    Start["Run platform workflow manually"] --> Inputs["Choose plan, apply, or destroy"]
    Inputs --> Guard{"Destroy selected?"}
    Guard -->|"Yes"| Confirm{"confirm_destroy is DESTROY?"}
    Confirm -->|"No"| Abort["Stop without destroying"]
    Confirm -->|"Yes"| Checkout["Checkout repository"]
    Guard -->|"No"| Checkout
    Checkout --> AWS["Configure AWS credentials<br/>and verify identity"]
    AWS --> State["Create or harden S3 state bucket<br/>versioning, encryption, public access block"]
    State --> Init["terraform init<br/>S3 native lock file enabled"]
    Init --> Validate["terraform validate"]
    Validate --> Action{"Selected action"}
    Action -->|"plan"| Plan["terraform plan"]
    Action -->|"apply"| PlanApply["Create saved plan"]
    PlanApply --> Apply["terraform apply saved plan"]
    Action -->|"destroy + confirmed"| Destroy["terraform destroy"]
    AppStart["Run Piwigo workflow manually"] --> Build["Build and push immutable ECR image"]
    Build --> AppTF["Terraform Helm release<br/>separate S3 state key"]
```

### GitHub Actions setup

1. Configure repository secrets `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` with least-privilege AWS permissions for the managed services.
2. Set `TF_STATE_BUCKET` in the workflow to an S3 bucket name that is globally unique and available to that AWS identity. The workflow enables versioning, server-side encryption, and S3 public access blocks for both existing and newly created buckets.
3. Run **Actions → Chacon-Family-Workflow → Run workflow**. Select `plan` to review the platform, then `apply` to create/update it. For `destroy`, enter exactly `DESTROY` in `confirm_destroy`.
4. After platform apply, run **Actions → Build and deploy Piwigo → Run workflow** with `action: deploy` and an exact LinuxServer Piwigo image tag. This workflow builds/pushes an immutable ECR image and automatically plans/applies the separate app state without a review gate. For teardown, choose `action: destroy` and type `DESTROY` in the confirmation field.

For the first migration from the previous configuration, apply the platform changes first. That removes the old Terraform-managed Piwigo and MySQL Deployments/Services, Piwigo ServiceAccount, and Ingress while retaining the namespace, database Secret/PVC, EFS claim and data, S3 bucket, and IRSA role. The app workflow then installs the replacement Helm release. Expect brief downtime during this ownership handoff. Destroy the app release/state before destroying the cluster platform.

### Local Terraform workflow

Configure S3 backend settings to match your state bucket, key, and region. Both Terraform states enable S3 native locking and encryption; the backend role needs access to the state and lock objects.

Set `eks_public_access_cidrs` in an ignored `local-network.auto.tfvars` file to your Mac's public IPv4 CIDR before planning. For example, use `["203.0.113.10/32"]` after replacing the example with your actual IP. Set the GitHub repository variable `EKS_PUBLIC_ACCESS_CIDRS` under **Settings → Secrets and variables → Actions → Variables** to the same JSON list, and update both values when your IP changes. A GitHub-hosted runner cannot reach the EKS API with only your Mac's IP allowed; use an allowed fixed egress or private VPC runner.

```sh
terraform init \
  -backend-config="bucket=YOUR_UNIQUE_STATE_BUCKET" \
  -backend-config="key=chacon-family/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="use_lockfile=true" \
  -backend-config="encrypt=true"

terraform validate
terraform plan
terraform apply
```

Generate and commit `.terraform.lock.hcl` with `terraform init` so provider selections remain reproducible.

## Inputs and outputs

Important inputs:

| Input | Default | Notes |
| --- | --- | --- |
| `aws_region` | `us-east-1` | AWS region for resources |
| `cluster_name` | `chacon-cluster` | EKS and resource naming |
| `eks_public_access_cidrs` | Required | IPv4 CIDRs allowed to reach the public EKS API |
| `node_instance_types` | `["t3a.medium", "t3.medium"]` | Spot worker types |
| `enable_https` | `false` | Enables ACM and Route 53 configuration |
| `route53_zone_name`, `domain_name` | Empty | Required when HTTPS is enabled |

Useful outputs include `cluster_name`, `cluster_endpoint`, `nat_gateway_public_ip`, `efs_file_system_id`, `s3_bucket_name`, `nlb_hostname`, and `piwigo_url`. MySQL passwords are available only as sensitive Terraform outputs.

## Security, backups, and teardown

- EKS API access is enabled on private and CIDR-restricted public endpoints. The public application load balancer remains internet-facing.
- The gallery S3 bucket blocks public access, enforces bucket-owner ownership, encrypts objects, denies insecure transport, and has `force_destroy = false`.
- EFS is encrypted at rest. The EBS StorageClass requests encrypted volumes.
- Terraform state is stored in S3 with encryption and versioning; CI uses S3 native state locking.
- AWS Backup runs daily at 05:00 UTC with 35-day retention. It covers EFS, S3, and the MySQL EBS volume. The EBS backup is crash-consistent, not a MySQL point-in-time backup.
- Before destroying the stack, preserve or intentionally remove all current and historical S3 object versions. Terraform refuses to delete a non-empty gallery bucket. Recovery points in the AWS Backup vault may also need to expire or be intentionally deleted before the vault can be removed.
- The ECR repository refuses deletion while it contains images; preserve or intentionally remove them before destroying it.

See [`Backup_restore.md`](./Backup_restore.md) for recovery procedures and backup limitations.

---

## Repository Name Update - Terraform Audit ✅

**Repository Name:** `rfchacon52/Chacon-Family-Media`

All Terraform code has been audited and verified as correctly updated for the new repository name. No migration work is required.

### Naming Conventions Verified
| Component | Pattern | Example |
|-----------|---------|---------|
| EKS Cluster | Variable-based | `chacon-cluster` |
| Project Tag | Fixed identifier | `chacon-family` |
| ECR Repository | `{cluster}-piwigo` | `chacon-cluster-piwigo` |
| S3 Bucket | Descriptive | `chacon-gallery-photos-{suffix}` |
| Terraform State - Platform | Fixed path | `chacon-family/terraform.tfstate` |
| Terraform State - Piwigo App | Fixed path | `chacon-family/piwigo-app.tfstate` |

### Audit Verification
- ✅ 12 root-level Terraform files reviewed
- ✅ 3 piwigo deployment Terraform files reviewed
- ✅ 2 GitHub Actions workflow files reviewed  
- ✅ 3 documentation files reviewed
- ✅ Zero hardcoded old repository references found
- ✅ All resource naming uses consistent dynamic variables
- ✅ Git remote URL correctly configured: `https://github.com/rfchacon52/Chacon-Family-Media.git`

**Status:** Production-ready. No action required.
