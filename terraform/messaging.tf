# Pub/Sub replaces EventBridge bus + rule + SQS (+ DLQ):
#
#   cart function --publish--> topic "checkout"
#       |-- subscription "orders"   (push -> order-processor, retries, then dead-letter topic)
#       |-- subscription "notifier" (push -> notifier, order confirmation email)
resource "google_pubsub_topic" "checkout" {
  name = "${local.name}-checkout"

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic" "orders_dlq" {
  name = "${local.name}-orders-dlq"

  depends_on = [google_project_service.apis]
}

# A subscription on the DLQ topic keeps dead-lettered messages for 14 days (and makes them measurable)
resource "google_pubsub_subscription" "orders_dlq" {
  name                       = "${local.name}-orders-dlq-sub"
  topic                      = google_pubsub_topic.orders_dlq.id
  message_retention_duration = "1209600s"
  ack_deadline_seconds       = 60

  expiration_policy {
    ttl = "" # never expire
  }
}

# Identity used by Pub/Sub to call the (IAM-protected) push targets
resource "google_service_account" "pubsub_invoker" {
  account_id   = substr("${local.name}-pubsub-push", 0, 30)
  display_name = "${local.name} Pub/Sub push invoker"

  depends_on = [google_project_service.apis]
}

# Pub/Sub service agent (needed to dead-letter messages)
resource "google_project_service_identity" "pubsub" {
  provider = google-beta
  project  = var.project_id
  service  = "pubsub.googleapis.com"

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic_iam_member" "dlq_publisher" {
  topic  = google_pubsub_topic.orders_dlq.name
  role   = "roles/pubsub.publisher"
  member = "serviceAccount:${google_project_service_identity.pubsub.email}"
}

resource "google_pubsub_subscription_iam_member" "orders_subscriber" {
  subscription = google_pubsub_subscription.orders.name
  role         = "roles/pubsub.subscriber"
  member       = "serviceAccount:${google_project_service_identity.pubsub.email}"
}

resource "google_pubsub_subscription" "orders" {
  name                 = "${local.name}-orders-sub"
  topic                = google_pubsub_topic.checkout.id
  ack_deadline_seconds = 60 # must be >= function timeout

  push_config {
    push_endpoint = google_cloudfunctions2_function.order_processor.service_config[0].uri
    oidc_token {
      service_account_email = google_service_account.pubsub_invoker.email
      audience              = google_cloudfunctions2_function.order_processor.service_config[0].uri
    }
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "300s"
  }

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.orders_dlq.id
    max_delivery_attempts = 5 # Pub/Sub minimum is 5 (SQS version used 3)
  }

  depends_on = [google_cloud_run_service_iam_member.push_invoker]
}

resource "google_pubsub_subscription" "notifier" {
  name                 = "${local.name}-notifier-sub"
  topic                = google_pubsub_topic.checkout.id
  ack_deadline_seconds = 60

  push_config {
    push_endpoint = google_cloudfunctions2_function.notifier.service_config[0].uri
    oidc_token {
      service_account_email = google_service_account.pubsub_invoker.email
      audience              = google_cloudfunctions2_function.notifier.service_config[0].uri
    }
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "120s"
  }

  depends_on = [google_cloud_run_service_iam_member.push_invoker]
}
