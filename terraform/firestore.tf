# Firestore (native mode) replaces both DynamoDB tables:
#   products  -> collection "products"  (doc id = product_id, equality filter on "category")
#   cart      -> collection "carts"     (doc id = user id, TTL on "expire_at" = 7 days)
resource "google_firestore_database" "default" {
  project                 = var.project_id
  name                    = "(default)"
  location_id             = var.region
  type                    = "FIRESTORE_NATIVE"
  delete_protection_state = "DELETE_PROTECTION_DISABLED"
  deletion_policy         = "DELETE"

  depends_on = [google_project_service.apis]
}

resource "google_firestore_field" "cart_ttl" {
  project    = var.project_id
  database   = google_firestore_database.default.name
  collection = "carts"
  field      = "expire_at"

  index_config {}
  ttl_config {}
}
