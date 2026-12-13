# ==============================================================================
# Ingress Controller (Ingress-Nginx with Internet-Facing NLB in Public Subnets)
# ==============================================================================
resource "helm_release" "nginx_ingress" {
  name             = "ingress-nginx"
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  namespace        = "ingress-nginx"
  create_namespace = true
  atomic           = true
  timeout          = 300

  set = concat(
    [
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-type"
        value = "nlb"
      },
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-scheme"
        value = "internet-facing"
      },
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-cross-zone-load-balancing-enabled"
        value = "true"
      },
    ],
    var.enable_https ? [
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-backend-protocol"
        value = "http"
      },
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-ssl-cert"
        value = aws_acm_certificate_validation.piwigo[0].certificate_arn
      },
      {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-ssl-ports"
        value = "https"
      },
      {
        name  = "controller.service.targetPorts.https"
        value = "http"
      },
    ] : []
  )

}

data "kubernetes_service_v1" "ingress_nginx" {
  metadata {
    name      = "ingress-nginx-controller"
    namespace = helm_release.nginx_ingress.namespace
  }

}

# ==============================================================================
# Shared namespace for Piwigo and its MySQL dependency
# ==============================================================================
resource "kubernetes_namespace_v1" "piwigo" {
  metadata {
    name = "piwigo"
  }

}

