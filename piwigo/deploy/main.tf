terraform {
  required_version = "~> 1.17.0"

  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

data "aws_ecr_repository" "piwigo" {
  name = "${var.cluster_name}-piwigo"
}

data "aws_iam_role" "piwigo" {
  name = "${var.cluster_name}-piwigo-s3-role"
}

data "aws_s3_bucket" "photos" {
  bucket = var.s3_bucket_name
}

provider "helm" {
  kubernetes = {
    host                   = data.aws_eks_cluster.this.endpoint
    cluster_ca_certificate = base64decode(data.aws_eks_cluster.this.certificate_authority[0].data)

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", var.cluster_name, "--region", var.aws_region]
    }
  }
}

resource "helm_release" "piwigo" {
  name             = "piwigo"
  chart            = "${path.module}/../chart"
  namespace        = "piwigo"
  create_namespace = false
  atomic           = true
  timeout          = 600

  values = [yamlencode({
    image = {
      repository = data.aws_ecr_repository.piwigo.repository_url
      tag        = var.image_tag
      pullPolicy = "IfNotPresent"
    }
    serviceAccount = {
      create  = true
      name    = "piwigo-sa"
      roleArn = data.aws_iam_role.piwigo.arn
    }
    aws = {
      region     = var.aws_region
      bucketName = data.aws_s3_bucket.photos.bucket
    }
    ingress = {
      enabled   = true
      className = "nginx"
      host      = var.domain_name
    }
  })]
}
