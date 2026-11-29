# ==============================================================================
# Auto-Generated MySQL Credentials (Stored in Encrypted Remote State & K8s Secret)
# ==============================================================================
resource "random_password" "mysql_root" {
  length           = 24
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "random_password" "mysql_user" {
  length           = 24
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "kubernetes_secret_v1" "mysql_secret" {
  metadata {
    name      = "mysql-secret"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
  }

  type = "Opaque"

  data = {
    mysql-root-password = random_password.mysql_root.result
    mysql-database      = var.mysql_database
    mysql-user          = var.mysql_user
    mysql-password      = random_password.mysql_user.result
  }
}

# ==============================================================================
# MySQL 8.4 Deployment (Single Replica + Recreate Strategy for RWO EBS Volume)
# ==============================================================================
resource "kubernetes_deployment_v1" "mysql" {
  metadata {
    name      = "mysql"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
    labels = {
      "app.kubernetes.io/name" = "mysql"
    }
  }

  spec {
    replicas = 1

    # Required so the RWO EBS volume cleanly unmounts before a replacement pod starts
    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = {
        "app.kubernetes.io/name" = "mysql"
      }
    }

    template {
      metadata {
        labels = {
          "app.kubernetes.io/name" = "mysql"
        }
      }

      spec {
        container {
          name              = "mysql"
          image             = "mysql:8.4"
          image_pull_policy = "IfNotPresent"

          port {
            name           = "mysql"
            container_port = 3306
          }

          env {
            name = "MYSQL_ROOT_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.mysql_secret.metadata[0].name
                key  = "mysql-root-password"
              }
            }
          }

          env {
            name = "MYSQL_DATABASE"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.mysql_secret.metadata[0].name
                key  = "mysql-database"
              }
            }
          }

          env {
            name = "MYSQL_USER"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.mysql_secret.metadata[0].name
                key  = "mysql-user"
              }
            }
          }

          env {
            name = "MYSQL_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.mysql_secret.metadata[0].name
                key  = "mysql-password"
              }
            }
          }

          volume_mount {
            name       = "mysql-data"
            mount_path = "/var/lib/mysql"
          }

          resources {
            requests = {
              cpu    = "200m"
              memory = "512Mi"
            }
            limits = {
              cpu    = "1000m"
              memory = "1Gi"
            }
          }

          readiness_probe {
            tcp_socket {
              port = 3306
            }
            initial_delay_seconds = 20
            period_seconds        = 10
          }

          liveness_probe {
            tcp_socket {
              port = 3306
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }
        }

        volume {
          name = "mysql-data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.mysql_data.metadata[0].name
          }
        }
      }
    }
  }

  depends_on = [
    kubernetes_persistent_volume_claim_v1.mysql_data,
    kubernetes_secret_v1.mysql_secret,
  ]
}

resource "kubernetes_service_v1" "mysql" {
  metadata {
    name      = "piwigo-mysql"
    namespace = kubernetes_namespace_v1.piwigo.metadata[0].name
    labels = {
      "app.kubernetes.io/name" = "mysql"
    }
  }

  spec {
    type = "ClusterIP"

    selector = {
      "app.kubernetes.io/name" = "mysql"
    }

    port {
      name        = "mysql"
      port        = 3306
      target_port = 3306
    }
  }
}
