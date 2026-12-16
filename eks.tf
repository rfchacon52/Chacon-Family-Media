module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.30.2"

  name               = var.cluster_name
  kubernetes_version = "1.37"

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  endpoint_private_access      = true
  endpoint_public_access       = true
  endpoint_public_access_cidrs = var.eks_public_access_cidrs
  enabled_log_types            = ["api", "audit", "authenticator"]
  authentication_mode          = "API_AND_CONFIG_MAP"

  enable_cluster_creator_admin_permissions = true
  enable_irsa                              = true

  encryption_config = null
  create_kms_key    = false

  create_security_group              = false
  create_node_security_group         = false
  create_primary_security_group_tags = false

  create_cloudwatch_log_group            = true
  cloudwatch_log_group_retention_in_days = 7

  iam_role_name            = "${var.cluster_name}-role"
  iam_role_use_name_prefix = false

  addons = {
    coredns = {
      resolve_conflicts_on_create = "OVERWRITE"
      resolve_conflicts_on_update = "OVERWRITE"
    }
    kube-proxy = {
      resolve_conflicts_on_create = "OVERWRITE"
      resolve_conflicts_on_update = "OVERWRITE"
    }
    vpc-cni = {
      before_compute              = true
      resolve_conflicts_on_create = "OVERWRITE"
      resolve_conflicts_on_update = "OVERWRITE"
    }
  }

  eks_managed_node_groups = {
    spot_workers = {
      name            = "spot-workers"
      use_name_prefix = false

      capacity_type  = "SPOT"
      instance_types = var.node_instance_types
      ami_type       = "AL2023_x86_64_STANDARD"

      min_size     = 1
      max_size     = 3
      desired_size = 2
      update_config = {
        max_unavailable = 1
      }

      use_latest_ami_release_version = false
      create_launch_template         = false
      use_custom_launch_template     = false
      create_security_group          = false

      iam_role_name            = "${var.cluster_name}-node-role"
      iam_role_use_name_prefix = false
    }
  }

}

# Immutable versioned Piwigo image artifacts are published here by the app workflow.
resource "aws_ecr_repository" "piwigo" {
  name                 = "${var.cluster_name}-piwigo"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }
}

# OIDC-backed IAM role for Piwigo pods to access the S3 photos bucket.
resource "aws_iam_role" "piwigo_s3_role" {
  name = "${var.cluster_name}-piwigo-s3-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRoleWithWebIdentity"
      Principal = {
        Federated = module.eks.oidc_provider_arn
      }
      Condition = {
        StringEquals = {
          "${module.eks.oidc_provider}:sub" = "system:serviceaccount:piwigo:piwigo-sa"
          "${module.eks.oidc_provider}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "piwigo_s3_policy" {
  name = "${var.cluster_name}-piwigo-s3-policy"
  role = aws_iam_role.piwigo_s3_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.photos.arn
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
        ]
        Resource = "${aws_s3_bucket.photos.arn}/*"
      }
    ]
  })
}
