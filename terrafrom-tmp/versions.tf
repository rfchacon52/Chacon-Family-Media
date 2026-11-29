terraform {
  required_version = "~> 1.17.0"

  backend "s3" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.5"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "chacon-family"
      ManagedBy = "terraform"
    }
  }
}

provider "kubernetes" {
  host                   = aws_eks_cluster.chacon_cluster.endpoint
  cluster_ca_certificate = base64decode(aws_eks_cluster.chacon_cluster.certificate_authority[0].data)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.chacon_cluster.name, "--region", var.aws_region]
  }
}

provider "helm" {
  kubernetes {
    host                   = aws_eks_cluster.chacon_cluster.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.chacon_cluster.certificate_authority[0].data)

    exec  {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.chacon_cluster.name, "--region", var.aws_region]
    }
  }
}
