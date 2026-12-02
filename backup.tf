resource "aws_backup_vault" "project" {
  name          = "${var.cluster_name}-backup-vault"
  force_destroy = false
}

resource "aws_backup_plan" "daily" {
  name = "${var.cluster_name}-daily-backups"

  rule {
    rule_name                    = "daily-project-backups"
    target_vault_name            = aws_backup_vault.project.name
    schedule                     = "cron(0 5 ? * * *)"
    schedule_expression_timezone = "Etc/UTC"

    lifecycle {
      delete_after = 35
    }

    recovery_point_tags = {
      BackupPlan = "daily"
    }
  }
}

resource "aws_iam_role" "backup" {
  name = "${var.cluster_name}-backup-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Principal = {
        Service = "backup.amazonaws.com"
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "backup" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_iam_role_policy_attachment" "restore" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores"
}

resource "aws_iam_role_policy_attachment" "s3_backup" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Backup"
}

resource "aws_iam_role_policy_attachment" "s3_restore" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Restore"
}

resource "aws_backup_selection" "daily" {
  name         = "${var.cluster_name}-daily-backup-selection"
  plan_id      = aws_backup_plan.daily.id
  iam_role_arn = aws_iam_role.backup.arn

  resources = [
    aws_efs_file_system.piwigo.arn,
    aws_s3_bucket.photos.arn,
  ]

  depends_on = [
    aws_iam_role_policy_attachment.backup,
    aws_iam_role_policy_attachment.restore,
    aws_iam_role_policy_attachment.s3_backup,
    aws_iam_role_policy_attachment.s3_restore,
    aws_s3_bucket_versioning.photos,
  ]
}

data "kubernetes_persistent_volume_claim_v1" "mysql_data" {
  metadata {
    name      = kubernetes_persistent_volume_claim_v1.mysql_data.metadata[0].name
    namespace = kubernetes_persistent_volume_claim_v1.mysql_data.metadata[0].namespace
  }

  depends_on = [kubernetes_deployment_v1.mysql]
}

data "kubernetes_persistent_volume_v1" "mysql_data" {
  metadata {
    name = data.kubernetes_persistent_volume_claim_v1.mysql_data.spec[0].volume_name
  }
}

resource "aws_ec2_tag" "mysql_ebs_backup" {
  resource_id = data.kubernetes_persistent_volume_v1.mysql_data.spec[0].persistent_volume_source[0].csi[0].volume_handle
  key        = "BackupPlan"
  value      = "chacon-family-daily"
}

resource "aws_backup_selection" "mysql_ebs" {
  name         = "${var.cluster_name}-mysql-ebs-backup-selection"
  plan_id      = aws_backup_plan.daily.id
  iam_role_arn = aws_iam_role.backup.arn

  resources = ["arn:aws:ec2:*:*:volume/*"]

  condition {
    string_equals {
      key   = "aws:ResourceTag/BackupPlan"
      value = "chacon-family-daily"
    }
  }

  depends_on = [
    aws_ec2_tag.mysql_ebs_backup,
    aws_iam_role_policy_attachment.backup,
    aws_iam_role_policy_attachment.restore,
  ]
}
