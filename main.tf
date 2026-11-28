terraform {
  required_version = ">= 1.5.0"
  backend "s3" {}
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.12"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.27"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "random_id" "suffix" {
  byte_length = 4
}

# --- Minimal VPC (Public Subnets Only to eliminate costly NAT Gateways) ---
resource "aws_vpc" "eks_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags                 = { Name = "chacon-cluster-vpc" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.eks_vpc.id
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.eks_vpc.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true
  tags = {
    Name                     = "chacon-cluster-public-a"
    "kubernetes.io/role/elb" = "1"
  }
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.eks_vpc.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = data.aws_availability_zones.available.names[1]
  map_public_ip_on_launch = true
  tags = {
    Name                     = "chacon-cluster-public-b"
    "kubernetes.io/role/elb" = "1"
  }
}

resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.eks_vpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
}

resource "aws_route_table_association" "a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table_association" "b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public_rt.id
}

# --- S3 Bucket for Gallery Pictures ---
resource "aws_s3_bucket" "photos" {
  bucket        = "chacon-gallery-photos-${random_id.suffix.hex}"
  force_destroy = true
}

# --- IAM Roles for EKS & Nodes ---
resource "aws_iam_role" "cluster_role" {
  name = "chacon-cluster-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cluster_AmazonEKSClusterPolicy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
  role       = aws_iam_role.cluster_role.name
}

resource "aws_iam_role" "node_role" {
  name = "chacon-node-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_worker" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
  role       = aws_iam_role.node_role.name
}

resource "aws_iam_role_policy_attachment" "node_cni" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
  role       = aws_iam_role.node_role.name
}

resource "aws_iam_role_policy_attachment" "node_registry" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
  role       = aws_iam_role.node_role.name
}

# --- EKS Cluster ---
resource "aws_eks_cluster" "chacon_cluster" {
  name     = "chacon-cluster"
  role_arn = aws_iam_role.cluster_role.arn

  vpc_config {
    subnet_ids              = [aws_subnet.public_a.id, aws_subnet.public_b.id]
    endpoint_public_access  = true
    endpoint_private_access = true
  }

  depends_on = [aws_iam_role_policy_attachment.cluster_AmazonEKSClusterPolicy]
}

# --- Node Group (Cheapest Spot Instances) ---
resource "aws_eks_node_group" "spot_nodes" {
  cluster_name    = aws_eks_cluster.chacon_cluster.name
  node_group_name = "spot-workers"
  node_role_arn   = aws_iam_role.node_role.arn
  subnet_ids      = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  capacity_type  = "SPOT"
  instance_types = ["t3a.small", "t3.small", "t2.small"]

  scaling_config {
    desired_size = 2
    max_size     = 3
    min_size     = 1
  }

  depends_on = [
    aws_iam_role_policy_attachment.node_worker,
    aws_iam_role_policy_attachment.node_cni,
    aws_iam_role_policy_attachment.node_registry,
  ]
}

# --- Kubernetes & Helm Providers Configuration ---
data "aws_eks_cluster_auth" "cluster" {
  name = aws_eks_cluster.chacon_cluster.name
}

provider "kubernetes" {
  host                   = aws_eks_cluster.chacon_cluster.endpoint
  cluster_ca_certificate = base64decode(aws_eks_cluster.chacon_cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
}

provider "helm" {
  kubernetes {
    host                   = aws_eks_cluster.chacon_cluster.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.chacon_cluster.certificate_authority[0].data)
    token                  = data.aws_eks_cluster_auth.cluster.token
  }
}

# --- Ingress Controller (Ingress-Nginx with NLB) ---
resource "helm_release" "nginx_ingress" {
  name             = "ingress-nginx"
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  namespace        = "ingress-nginx"
  create_namespace = true

  set {
    name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-type"
    value = "nlb"
  }

  depends_on = [aws_eks_node_group.spot_nodes]
}

# --- Piwigo Deployment (2 Pods) ---
resource "kubernetes_namespace" "piwigo" {
  metadata {
    name = "piwigo"
  }
}

resource "kubernetes_deployment" "piwigo" {
  metadata {
    name      = "piwigo-app"
    namespace = kubernetes_namespace.piwigo.metadata[0].name
  }

  spec {
    replicas = 2
    selector {
      match_labels = {
        app = "piwigo"
      }
    }

    template {
      metadata {
        labels = {
          app = "piwigo"
        }
      }

      spec {
        container {
          name  = "piwigo"
          image = "linuxserver/piwigo:latest"

          port {
            container_port = 80
          }

          env {
            name  = "S3_BUCKET_NAME"
            value = aws_s3_bucket.photos.bucket
          }
          env {
            name  = "AWS_REGION"
            value = "us-east-1"
          }

          resources {
            limits = {
              cpu    = "250m"
              memory = "512Mi"
            }
            requests = {
              cpu    = "100m"
              memory = "256Mi"
            }
          }
        }
      }
    }
  }

  depends_on = [aws_eks_node_group.spot_nodes]
}

# --- Kubernetes Service ---
resource "kubernetes_service" "piwigo_service" {
  metadata {
    name      = "piwigo-service"
    namespace = kubernetes_namespace.piwigo.metadata[0].name
  }

  spec {
    selector = {
      app = "piwigo"
    }

    port {
      port        = 80
      target_port = 80
    }

    type = "ClusterIP"
  }
}

# --- Kubernetes Ingress Resource ---
resource "kubernetes_ingress_v1" "piwigo_ingress" {
  metadata {
    name      = "piwigo-ingress"
    namespace = kubernetes_namespace.piwigo.metadata[0].name
    annotations = {
      "kubernetes.io/ingress.class" = "nginx"
    }
  }

  spec {
    rule {
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service.piwigo_service.metadata[0].name
              port {
                number = 80
              }
            }
          }
        }
      }
    }
  }

  depends_on = [helm_release.nginx_ingress]
}

# --- Outputs ---
output "s3_bucket_name" {
  value = aws_s3_bucket.photos.bucket
}

output "cluster_name" {
  value = aws_eks_cluster.chacon_cluster.name
}
