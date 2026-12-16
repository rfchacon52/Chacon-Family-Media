variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Name of the Amazon EKS cluster"
  type        = string
  default     = "chacon-cluster"
}

variable "eks_public_access_cidrs" {
  description = "IPv4 CIDRs allowed to reach the public EKS API endpoint"
  type        = list(string)
  nullable    = false

  validation {
    condition = length(var.eks_public_access_cidrs) > 0 && alltrue([
      for cidr in var.eks_public_access_cidrs :
      can(cidrnetmask(cidr)) && try(cidrnetmask(cidr) != "0.0.0.0", false)
    ])
    error_message = "Provide at least one valid IPv4 CIDR; 0.0.0.0/0 is not allowed."
  }
}

variable "node_instance_types" {
  description = "EC2 Spot instance types for EKS worker nodes (medium recommended for CSI + MySQL + Piwigo)"
  type        = list(string)
  default     = ["t3a.medium", "t3.medium"]
}

variable "mysql_database" {
  description = "MySQL database name for Piwigo"
  type        = string
  default     = "piwigo"
}

variable "mysql_user" {
  description = "MySQL application username for Piwigo"
  type        = string
  default     = "piwigo"
}

variable "enable_https" {
  description = "Enable ACM TLS termination on the NLB and Route 53 DNS record"
  type        = bool
  default     = false
}

variable "route53_zone_name" {
  description = "Existing Route 53 public hosted zone name (e.g. chaconfamily.com)"
  type        = string
  default     = ""
}

variable "domain_name" {
  description = "Subdomain FQDN for Piwigo (e.g. photos.chaconfamily.com)"
  type        = string
  default     = ""
}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  vpc_cidr             = "10.0.0.0/16"
  public_subnet_cidrs  = ["10.0.1.0/24", "10.0.2.0/24"]
  private_subnet_cidrs = ["10.0.11.0/24", "10.0.12.0/24"]
  azs                  = slice(data.aws_availability_zones.available.names, 0, 2)
}
