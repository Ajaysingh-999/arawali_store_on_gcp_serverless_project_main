data "google_project" "current" {
  project_id = var.project_id
}

locals {
  name = "${var.project_name}-${var.environment}"

  # public API functions (behind the load balancer) and every function
  api_functions = toset(["catalog", "cart", "orders"])
  functions     = toset(["catalog", "cart", "orders", "order-processor", "notifier"])

  # HTTPS host name: your own domain, or <ip-with-dashes>.sslip.io when none is given
  site_domain = var.domain != "" ? var.domain : "${replace(google_compute_global_address.lb.address, ".", "-")}.sslip.io"

  apis = [
    "apikeys.googleapis.com",
    "artifactregistry.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudfunctions.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "compute.googleapis.com",
    "firestore.googleapis.com",
    "iam.googleapis.com",
    "identitytoolkit.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "pubsub.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "servicenetworking.googleapis.com",
    "sqladmin.googleapis.com",
    "storage.googleapis.com",
    "vpcaccess.googleapis.com",
  ]
}

resource "google_project_service" "apis" {
  for_each           = toset(local.apis)
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}
