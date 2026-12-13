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

