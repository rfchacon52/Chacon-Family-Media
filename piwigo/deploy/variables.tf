variable "aws_region" {
  description = "AWS region containing the EKS cluster and supporting resources"
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Existing EKS cluster name"
  type        = string
  default     = "chacon-cluster"
}

variable "image_tag" {
  description = "Immutable ECR image tag to deploy, normally the source commit SHA"
  type        = string

  validation {
    condition     = length(var.image_tag) > 0 && var.image_tag != "latest"
    error_message = "image_tag must be a non-empty immutable version tag, not latest."
  }
}

variable "s3_bucket_name" {
  description = "Existing private bucket used for Piwigo photos"
  type        = string
}

variable "domain_name" {
  description = "Optional Piwigo hostname; leave empty to route by the NLB hostname"
  type        = string
  default     = ""
}
