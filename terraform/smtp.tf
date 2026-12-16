# SMTP password lives in Secret Manager, not in plain function config.
# Note: the value also ends up in the Terraform state (GCS bucket) - keep that bucket private.
resource "google_secret_manager_secret" "smtp_password" {
  secret_id = "${local.name}-smtp-password"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "smtp_password" {
  secret      = google_secret_manager_secret.smtp_password.id
  secret_data = var.smtp_password
}
