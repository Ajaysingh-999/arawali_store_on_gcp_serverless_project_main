# Cloud SQL for MySQL (private IP only). RDS Proxy has no direct equivalent on Cloud SQL
# Enterprise; connection count is bounded by max_instance_count + concurrency=1 on the
# orders functions instead (see functions.tf).
resource "random_id" "db_suffix" {
  byte_length = 2 # Cloud SQL instance names cannot be reused for ~1 week after deletion
}

resource "random_password" "db" {
  length  = 24
  special = false
}

resource "google_sql_database_instance" "main" {
  name                = "${local.name}-mysql-${random_id.db_suffix.hex}"
  region              = var.region
  database_version    = "MYSQL_8_0"
  deletion_protection = false

  settings {
    tier                        = var.db_tier
    edition                     = "ENTERPRISE"
    availability_type           = "ZONAL" # set REGIONAL for production
    disk_type                   = "PD_SSD"
    disk_size                   = 10
    disk_autoresize             = true
    deletion_protection_enabled = false

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.main.id
      ssl_mode        = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled            = true
      binary_log_enabled = false
    }
  }

  depends_on = [google_service_networking_connection.private]
}

resource "google_sql_database" "shop" {
  name     = var.db_name
  instance = google_sql_database_instance.main.name
}

resource "google_sql_user" "app" {
  name     = var.db_username
  instance = google_sql_database_instance.main.name
  password = random_password.db.result
}

# DB password lives in Secret Manager and is injected into the orders functions as an env var
resource "google_secret_manager_secret" "db_password" {
  secret_id = "${local.name}-db-password"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "db_password" {
  secret      = google_secret_manager_secret.db_password.id
  secret_data = random_password.db.result
}
