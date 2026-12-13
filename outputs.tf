output "s3_bucket_name" {
  description = "Name of the private S3 gallery bucket"
  value       = aws_s3_bucket.photos.bucket
}

output "cluster_name" {
  description = "EKS cluster name"
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS API server endpoint"
  value       = module.eks.cluster_endpoint
}

output "nat_gateway_public_ip" {
  description = "Static outbound IP of the NAT Gateway"
  value       = module.vpc.nat_public_ips[0]
}

output "efs_file_system_id" {
  description = "EFS filesystem ID backing Piwigo /config and /gallery"
  value       = aws_efs_file_system.piwigo.id
}

output "piwigo_irsa_role_arn" {
  description = "IAM Role ARN bound to the Piwigo Kubernetes ServiceAccount"
  value       = aws_iam_role.piwigo_s3_role.arn
}

output "piwigo_ecr_repository_url" {
  description = "ECR repository used by the Piwigo image publishing workflow"
  value       = aws_ecr_repository.piwigo.repository_url
}

output "piwigo_domain_name" {
  description = "Configured Piwigo hostname, if set"
  value       = var.domain_name
}

output "nlb_hostname" {
  description = "AWS NLB DNS hostname provisioned by Ingress-Nginx"
  value       = try(data.kubernetes_service_v1.ingress_nginx.status[0].load_balancer[0].ingress[0].hostname, "pending")
}

output "piwigo_url" {
  description = "URL to access Piwigo"
  value       = var.enable_https ? "https://${var.domain_name}" : "http://${try(data.kubernetes_service_v1.ingress_nginx.status[0].load_balancer[0].ingress[0].hostname, "pending")}"
}

output "mysql_service_host" {
  description = "Internal Kubernetes DNS name for MySQL (use in Piwigo setup wizard)"
  value       = "piwigo-mysql"
}

output "mysql_database" {
  description = "MySQL database name"
  value       = var.mysql_database
}

output "mysql_user" {
  description = "MySQL application username"
  value       = var.mysql_user
}

output "mysql_password" {
  description = "Auto-generated MySQL application password (retrieve via terraform output -raw mysql_password)"
  value       = random_password.mysql_user.result
  sensitive   = true
}

output "mysql_root_password" {
  description = "Auto-generated MySQL root password"
  value       = random_password.mysql_root.result
  sensitive   = true
}
