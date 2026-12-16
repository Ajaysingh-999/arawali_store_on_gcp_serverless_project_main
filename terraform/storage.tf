# Frontend bucket (served through the load balancer + Cloud CDN)
resource "google_storage_bucket" "frontend" {
  name                        = "${local.name}-frontend-${var.project_id}"
  location                    = var.region
  force_destroy               = true
  uniform_bucket_level_access = true
  public_access_prevention    = "inherited"

  website {
    main_page_suffix = "index.html"
    not_found_page   = "index.html"
  }

  depends_on = [google_project_service.apis]
}

# Cloud CDN backend buckets read objects anonymously, so the static assets must be public.
# (Only the static frontend lives here - the API and data are not in this bucket.)
resource "google_storage_bucket_iam_member" "frontend_public" {
  bucket = google_storage_bucket.frontend.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}

# Function source code
resource "google_storage_bucket" "source" {
  name                        = "${local.name}-fn-src-${var.project_id}"
  location                    = var.region
  force_destroy               = true
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  depends_on = [google_project_service.apis]
}
