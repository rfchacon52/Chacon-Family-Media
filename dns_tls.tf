data "aws_route53_zone" "main" {
  count = var.enable_https ? 1 : 0

  name         = var.route53_zone_name
  private_zone = false

  lifecycle {
    precondition {
      condition     = var.domain_name != "" && var.route53_zone_name != ""
      error_message = "domain_name and route53_zone_name must be set when enable_https is true."
    }
  }
}

resource "aws_acm_certificate" "piwigo" {
  count = var.enable_https ? 1 : 0

  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Name = "${var.cluster_name}-piwigo-cert"
  }
}

resource "aws_route53_record" "acm_validation" {
  for_each = var.enable_https ? {
    for dvo in aws_acm_certificate.piwigo[0].domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = data.aws_route53_zone.main[0].zone_id
}

resource "aws_acm_certificate_validation" "piwigo" {
  count = var.enable_https ? 1 : 0

  certificate_arn         = aws_acm_certificate.piwigo[0].arn
  validation_record_fqdns = [for record in aws_route53_record.acm_validation : record.fqdn]
}

# Maps subdomain (e.g. photos.example.com) to the Ingress-Nginx NLB hostname
resource "aws_route53_record" "piwigo" {
  count = var.enable_https ? 1 : 0

  allow_overwrite = true
  zone_id         = data.aws_route53_zone.main[0].zone_id
  name            = var.domain_name
  type            = "CNAME"
  ttl             = 300
  records         = [data.kubernetes_service_v1.ingress_nginx.status[0].load_balancer[0].ingress[0].hostname]
}
