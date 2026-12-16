# ---------- build service account (used by Cloud Build when deploying functions) ----------
resource "google_service_account" "build" {
  account_id   = substr("${local.name}-build", 0, 30)
  display_name = "${local.name} function build"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "build" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/artifactregistry.writer",
    "roles/storage.objectViewer",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.build.email}"
}

# ---------- one runtime service account per function (least privilege, like the Lambda roles) ----------
resource "google_service_account" "fn" {
  for_each     = local.functions
  account_id   = substr("${local.name}-${each.key}", 0, 30)
  display_name = "${local.name} ${each.key} function"

  depends_on = [google_project_service.apis]
}

# catalog: read products
resource "google_project_iam_member" "catalog_firestore" {
  project = var.project_id
  role    = "roles/datastore.viewer"
  member  = "serviceAccount:${google_service_account.fn["catalog"].email}"
}

# cart: read/write carts + publish checkout events
resource "google_project_iam_member" "cart_firestore" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.fn["cart"].email}"
}

resource "google_pubsub_topic_iam_member" "cart_publish" {
  topic  = google_pubsub_topic.checkout.name
  role   = "roles/pubsub.publisher"
  member = "serviceAccount:${google_service_account.fn["cart"].email}"
}

# orders + order-processor: Cloud SQL connections + DB password secret
resource "google_project_iam_member" "orders_sql_client" {
  for_each = toset(["orders", "order-processor"])
  project  = var.project_id
  role     = "roles/cloudsql.client"
  member   = "serviceAccount:${google_service_account.fn[each.key].email}"
}

resource "google_secret_manager_secret_iam_member" "orders_db_password" {
  for_each  = toset(["orders", "order-processor"])
  secret_id = google_secret_manager_secret.db_password.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.fn[each.key].email}"
}

# notifier: SMTP password secret
resource "google_secret_manager_secret_iam_member" "notifier_smtp" {
  secret_id = google_secret_manager_secret.smtp_password.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.fn["notifier"].email}"
}

# IAM changes take a short while to propagate; deploying functions too early can fail
resource "time_sleep" "iam_propagation" {
  create_duration = "60s"

  depends_on = [
    google_project_iam_member.build,
    google_project_iam_member.catalog_firestore,
    google_project_iam_member.cart_firestore,
    google_project_iam_member.orders_sql_client,
    google_secret_manager_secret_iam_member.orders_db_password,
    google_secret_manager_secret_iam_member.notifier_smtp,
    google_pubsub_topic_iam_member.cart_publish,
  ]
}
