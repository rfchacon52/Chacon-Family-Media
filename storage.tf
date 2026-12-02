# ==============================================================================
# AWS EBS CSI Driver (IRSA + Managed EKS Add-on)
# ==============================================================================
resource "aws_iam_role" "ebs_csi" {
  name = "${var.cluster_name}-ebs-csi-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRoleWithWebIdentity"
      Principal = {
        Federated = aws_iam_openid_connect_provider.eks.arn
      }
      Condition = {
        StringEquals = {
          "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub" = "system:serviceaccount:kube-system:ebs-csi-controller-sa"
          "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
  role       = aws_iam_role.ebs_csi.name
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.chacon_cluster.name
  addon_name                  = "aws-ebs-csi-driver"
  service_account_role_arn    = aws_iam_role.ebs_csi.arn
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [
    aws_eks_node_group.spot_nodes,
    aws_iam_role_policy_attachment.ebs_csi,
  ]
}

# ==============================================================================
# AWS EFS CSI Driver (IRSA + Managed EKS Add-on)
# ==============================================================================
resource "aws_iam_role" "efs_csi" {
  name = "${var.cluster_name}-efs-csi-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRoleWithWebIdentity"
      Principal = {
        Federated = aws_iam_openid_connect_provider.eks.arn
      }
      Condition = {
        StringEquals = {
          "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub" = "system:serviceaccount:kube-system:efs-csi-controller-sa"
          "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "efs_csi" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEFSCSIDriverPolicy"
  role       = aws_iam_role.efs_csi.name
}

resource "aws_eks_addon" "efs_csi" {
  cluster_name                = aws_eks_cluster.chacon_cluster.name
  addon_name                  = "aws-efs-csi-driver"
  service_account_role_arn    = aws_iam_role.efs_csi.arn
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [
    aws_eks_node_group.spot_nodes,
    aws_iam_role_policy_attachment.efs_csi,
  ]
}

# ==============================================================================
# Amazon EFS File System & Private-Subnet Mount Targets
# ==============================================================================
resource "aws_efs_file_system" "piwigo" {
  creation_token   = "${var.cluster_name}-piwigo-efs"
  encrypted        = true
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"

  tags = {
    Name = "${var.cluster_name}-piwigo-efs"
  }
}

resource "aws_security_group" "efs" {
  name        = "${var.cluster_name}-efs-sg"
  description = "Allow NFS (2049) from EKS cluster nodes to EFS"
  vpc_id      = aws_vpc.eks_vpc.id

  tags = {
    Name = "${var.cluster_name}-efs-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "efs_nfs" {
  security_group_id            = aws_security_group.efs.id
  description                  = "Allow NFS from EKS cluster security group"
  referenced_security_group_id = aws_eks_cluster.chacon_cluster.vpc_config[0].cluster_security_group_id
  from_port                    = 2049
  to_port                      = 2049
  ip_protocol                  = "tcp"
}

resource "aws_efs_mount_target" "piwigo" {
  count = 2

  file_system_id  = aws_efs_file_system.piwigo.id
  subnet_id       = aws_subnet.private[count.index].id
  security_groups = [aws_security_group.efs.id]
}

# ==============================================================================
# Kubernetes StorageClasses (gp3 EBS for MySQL + EFS Access Points for Piwigo)
# ==============================================================================
resource "kubernetes_storage_class_v1" "gp3_ebs" {
  metadata {
    name = "gp3-ebs"
  }

  storage_provisioner    = "ebs.csi.aws.com"
  reclaim_policy         = "Delete" # Change to "Retain" for production DB durability
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true

  parameters = {
    type      = "gp3"
    encrypted = "true"
  }

  depends_on = [aws_eks_addon.ebs_csi]
}

resource "kubernetes_storage_class_v1" "efs" {
  metadata {
    name = "efs-sc"
  }

  storage_provisioner = "efs.csi.aws.com"
  reclaim_policy      = "Delete"

  parameters = {
    provisioningMode = "efs-ap"
    fileSystemId     = aws_efs_file_system.piwigo.id
    directoryPerms   = "755"
  }

  depends_on = [
    aws_eks_addon.efs_csi,
    aws_efs_mount_target.piwigo,
  ]
}

# ==============================================================================
# PersistentVolumeClaims (in 'piwigo' Namespace)
# ==============================================================================
resource "kubernetes_persistent_volume_claim_v1" "mysql_data" {
  # Required for WaitForFirstConsumer so Terraform does not block before pod scheduling
 
  wait_until_bound = false

  metadata {
    name      = "data-piwigo-mysql-0"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = kubernetes_storage_class_v1.gp3_ebs.metadata[0].name

    resources {
      requests = {
        storage = "10Gi"
      }
    }
  }
}

resource "kubernetes_persistent_volume_claim_v1" "piwigo_efs" {
  wait_until_bound = false

depends_on = [
    aws_eks_node_group.spot_nodes,
    aws_eks_addon.efs_csi_driver
  ]

  metadata {
    name      = "piwigo-efs-pvc"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
  }

  spec {
    access_modes       = ["ReadWriteMany"]
    storage_class_name = kubernetes_storage_class_v1.efs.metadata[0].name

    resources {
      requests = {
        storage = "20Gi"
      }
    }
  }
}
