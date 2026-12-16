# ---------- source packages (zip of app/<name>, requirements.txt is installed by Cloud Build) ----------
data "archive_file" "fn" {
  for_each    = toset(["catalog", "cart", "orders", "notifier"])
  type        = "zip"
  source_dir  = "${path.module}/../app/${each.key}"
  output_path = "${path.module}/.build/${each.key}.zip"
}

resource "google_storage_bucket_object" "fn" {
  for_each = data.archive_file.fn
  name     = "${each.key}/${each.value.output_md5}.zip"
  bucket   = google_storage_bucket.source.name
  source   = each.value.output_path
}

# ---------- catalog (public API, via load balancer only) ----------
resource "google_cloudfunctions2_function" "catalog" {
  name     = "${local.name}-catalog"
  location = var.region

  build_config {
    runtime         = "python312"
    entry_point     = "handler"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.fn["catalog"].name
      }
    }
  }

  service_config {
    available_memory      = "256M"
    timeout_seconds       = 10
    min_instance_count    = 0
    max_instance_count    = 20
    service_account_email = google_service_account.fn["catalog"].email
    ingress_settings      = "ALLOW_INTERNAL_AND_GCLB"
    environment_variables = {
      PRODUCTS_COLLECTION = "products"
    }
  }

  depends_on = [time_sleep.iam_propagation, google_firestore_database.default]
}

# ---------- cart ----------
resource "google_cloudfunctions2_function" "cart" {
  name     = "${local.name}-cart"
  location = var.region

  build_config {
    runtime         = "python312"
    entry_point     = "handler"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.fn["cart"].name
      }
    }
  }

  service_config {
    available_memory      = "256M"
    timeout_seconds       = 10
    min_instance_count    = 0
    max_instance_count    = 20
    service_account_email = google_service_account.fn["cart"].email
    ingress_settings      = "ALLOW_INTERNAL_AND_GCLB"
    environment_variables = {
      GCP_PROJECT_ID  = var.project_id
      CART_COLLECTION = "carts"
      CHECKOUT_TOPIC  = google_pubsub_topic.checkout.id
    }
  }

  depends_on = [time_sleep.iam_propagation, google_firestore_database.default]
}

# ---------- orders API (GET /api/orders) - VPC access to Cloud SQL ----------
resource "google_cloudfunctions2_function" "orders" {
  name     = "${local.name}-orders"
  location = var.region

  build_config {
    runtime         = "python312"
    entry_point     = "get_orders"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.fn["orders"].name
      }
    }
  }

  service_config {
    available_memory                 = "512M"
    timeout_seconds                  = 30
    min_instance_count               = 0
    max_instance_count               = 5  # one DB connection per instance (concurrency 1) = bounded connections
    max_instance_request_concurrency = 1
    service_account_email            = google_service_account.fn["orders"].email
    ingress_settings                 = "ALLOW_INTERNAL_AND_GCLB"
    vpc_connector                    = google_vpc_access_connector.main.id
    vpc_connector_egress_settings    = "PRIVATE_RANGES_ONLY"

    environment_variables = {
      GCP_PROJECT_ID              = var.project_id
      DB_INSTANCE_CONNECTION_NAME = google_sql_database_instance.main.connection_name
      DB_NAME                     = var.db_name
      DB_USER                     = var.db_username
    }

    secret_environment_variables {
      key        = "DB_PASSWORD"
      project_id = var.project_id
      secret     = google_secret_manager_secret.db_password.secret_id
      version    = "latest"
    }
  }

  depends_on = [
    time_sleep.iam_propagation,
    google_secret_manager_secret_version.db_password,
    google_sql_user.app,
    google_sql_database.shop,
  ]
}

# ---------- order-processor (Pub/Sub push -> Cloud SQL), same source as orders ----------
resource "google_cloudfunctions2_function" "order_processor" {
  name     = "${local.name}-order-processor"
  location = var.region

  build_config {
    runtime         = "python312"
    entry_point     = "process_order"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.fn["orders"].name
      }
    }
  }

  service_config {
    available_memory                 = "512M"
    timeout_seconds                  = 30
    min_instance_count               = 0
    max_instance_count               = 5
    max_instance_request_concurrency = 1
    service_account_email            = google_service_account.fn["order-processor"].email
    ingress_settings                 = "ALLOW_ALL" # protected by IAM: only the Pub/Sub push identity may invoke
    vpc_connector                    = google_vpc_access_connector.main.id
    vpc_connector_egress_settings    = "PRIVATE_RANGES_ONLY"

    environment_variables = {
      GCP_PROJECT_ID              = var.project_id
      DB_INSTANCE_CONNECTION_NAME = google_sql_database_instance.main.connection_name
      DB_NAME                     = var.db_name
      DB_USER                     = var.db_username
    }

    secret_environment_variables {
      key        = "DB_PASSWORD"
      project_id = var.project_id
      secret     = google_secret_manager_secret.db_password.secret_id
      version    = "latest"
    }
  }

  depends_on = [
    time_sleep.iam_propagation,
    google_secret_manager_secret_version.db_password,
    google_sql_user.app,
    google_sql_database.shop,
  ]
}

# ---------- notifier (Pub/Sub push -> SMTP). Not in the VPC, so it reaches the internet directly ----------
resource "google_cloudfunctions2_function" "notifier" {
  name     = "${local.name}-notifier"
  location = var.region

  build_config {
    runtime         = "python312"
    entry_point     = "handler"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.fn["notifier"].name
      }
    }
  }

  service_config {
    available_memory      = "256M"
    timeout_seconds       = 30
    min_instance_count    = 0
    max_instance_count    = 5
    service_account_email = google_service_account.fn["notifier"].email
    ingress_settings      = "ALLOW_ALL" # protected by IAM: only the Pub/Sub push identity may invoke

    environment_variables = {
      SMTP_HOST     = var.smtp_host
      SMTP_PORT     = tostring(var.smtp_port)
      SMTP_USERNAME = var.smtp_username
      FROM_EMAIL    = var.smtp_from_email
    }

    secret_environment_variables {
      key        = "SMTP_PASSWORD"
      project_id = var.project_id
      secret     = google_secret_manager_secret.smtp_password.secret_id
      version    = "latest"
    }
  }

  depends_on = [time_sleep.iam_propagation, google_secret_manager_secret_version.smtp_password]
}

# ---------- who may call what ----------
# API functions: public at the IAM layer, but reachable ONLY through the load balancer
# (ingress = ALLOW_INTERNAL_AND_GCLB). Authentication of users happens inside the function.
resource "google_cloud_run_service_iam_member" "api_public" {
  for_each = {
    catalog = google_cloudfunctions2_function.catalog.name
    cart    = google_cloudfunctions2_function.cart.name
    orders  = google_cloudfunctions2_function.orders.name
  }
  project  = var.project_id
  location = var.region
  service  = each.value
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Push-triggered functions: only the Pub/Sub push service account may invoke them
resource "google_cloud_run_service_iam_member" "push_invoker" {
  for_each = {
    order-processor = google_cloudfunctions2_function.order_processor.name
    notifier        = google_cloudfunctions2_function.notifier.name
  }
  project  = var.project_id
  location = var.region
  service  = each.value
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.pubsub_invoker.email}"
}
