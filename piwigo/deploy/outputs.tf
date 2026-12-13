output "release_name" {
  value = helm_release.piwigo.name
}

output "image" {
  value = "${data.aws_ecr_repository.piwigo.repository_url}:${var.image_tag}"
}
