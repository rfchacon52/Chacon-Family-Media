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

  set {
    name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-type"
    value = "nlb"
  }

  set {
    name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-scheme"
    value = "internet-facing"
  }

  set {
    name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-cross-zone-load-balancing-enabled"
    value = "true"
  }

  # Optional ACM TLS termination on NLB port 443 -> HTTP port 80 inside VPC
  dynamic "set" {
    for_each = var.enable_https ? {
      ssl_cert = {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-ssl-cert"
        value = aws_acm_certificate_validation.piwigo[0].certificate_arn
      }
      ssl_ports = {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-ssl-ports"
        value = "https"
      }
      backend_protocol = {
        name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/aws-load-balancer-backend-protocol"
        value = "http"
      }
      target_port_https = {
        name  = "controller.service.targetPorts.https"
        value = "http"
      }
    } : {}

    content {
      name  = set.value.name
      value = set.value.value
    }
  }

  depends_on = [aws_eks_node_group.spot_nodes]
}

data "kubernetes_service_v1" "ingress_nginx" {
  metadata {
    name      = "ingress-nginx-controller"
    namespace = helm_release.nginx_ingress.namespace
  }

  depends_on = [helm_release.nginx_ingress]
}

# ==============================================================================
# Piwigo Namespace, IRSA ServiceAccount, & 2-Replica EFS-Backed Deployment
# ==============================================================================
resource "kubernetes_namespace_v1" "piwigo" {
  metadata {
    name = "piwigo"
  }

  depends_on = [aws_eks_node_group.spot_nodes]
}

resource "kubernetes_service_account_v1" "piwigo" {
  metadata {
    name      = "piwigo-sa"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
    annotations = {
      "eks.amazonaws.com/role-arn" = aws_iam_role.piwigo_s3_role.arn
    }
  }
}

resource "kubernetes_deployment_v1" "piwigo" {
  metadata {
    name      = "piwigo-app"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
    labels = {
      "app.kubernetes.io/name" = "piwigo"
    }
  }

  spec {
    replicas = 2

    selector {
      match_labels = {
        "app.kubernetes.io/name" = "piwigo"
      }
    }

    template {
      metadata {
        labels = {
          "app.kubernetes.io/name" = "piwigo"
        }
      }

      spec {
        service_account_name            = kubernetes_service_account_v1.piwigo.metadata[0].name
        automount_service_account_token = true

        topology_spread_constraint {
          max_skew           = 1
          topology_key       = "topology.kubernetes.io/zone"
          when_unsatisfiable = "ScheduleAnyway"

          label_selector {
            match_labels = {
              "app.kubernetes.io/name" = "piwigo"
            }
          }
        }

        container {
          name              = "piwigo"
          image             = "linuxserver/piwigo:latest"
          image_pull_policy = "IfNotPresent"

          port {
            name           = "http"
            container_port = 80
          }

          env {
            name  = "PUID"
            value = "1000"
          }

          env {
            name  = "PGID"
            value = "1000"
          }

          env {
            name  = "TZ"
            value = "UTC"
          }

          env {
            name  = "S3_BUCKET_NAME"
            value = aws_s3_bucket.photos.bucket
          }

          env {
            name  = "AWS_REGION"
            value = var.aws_region
          }

          volume_mount {
            name       = "efs-storage"
            mount_path = "/config"
            sub_path   = "config"
          }

          volume_mount {
            name       = "efs-storage"
            mount_path = "/gallery"
            sub_path   = "gallery"
          }

          resources {
            requests = {
              cpu    = "100m"
              memory = "256Mi"
            }
            limits = {
              cpu    = "500m"
              memory = "512Mi"
            }
          }

          readiness_probe {
            http_get {
              path = "/"
              port = 80
            }
            initial_delay_seconds = 15
            period_seconds        = 10
          }

          liveness_probe {
            http_get {
              path = "/"
              port = 80
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }
        }

        volume {
          name = "efs-storage"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.piwigo_efs.metadata[0].name
          }
        }
      }
    }
  }

  depends_on = [
    kubernetes_deployment_v1.mysql,
    kubernetes_persistent_volume_claim_v1.piwigo_efs,
  ]
}

resource "kubernetes_service_v1" "piwigo_service" {
  metadata {
    name      = "piwigo-service"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
    labels = {
      "app.kubernetes.io/name" = "piwigo"
    }
  }

  spec {
    type = "ClusterIP"

    selector = {
      "app.kubernetes.io/name" = "piwigo"
    }

    port {
      name        = "http"
      port        = 80
      target_port = 80
    }
  }
}

resource "kubernetes_ingress_v1" "piwigo_ingress" {
  metadata {
    name      = "piwigo-ingress"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
  }

  spec {
    ingress_class_name = "nginx"

    rule {
      host = var.enable_https ? var.domain_name : null

      http {
        path {
          path      = "/"
          path_type = "Prefix"

          backend {
            service {
              name = kubernetes_service_v1.piwigo_service.metadata[0].name
              port {
                number = 80
              }
            }
          }
        }
      }
    }
  }

  depends_on = [helm_release.nginx_ingress]
}
