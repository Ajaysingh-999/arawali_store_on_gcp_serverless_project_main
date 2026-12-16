output "site_url" {
  description = "Storefront URL (the managed certificate needs 10-60 min before HTTPS works)"
  value       = "https://${local.site_domain}"
}

output "load_balancer_ip" {
  description = "Point your custom domain's A record here (if you set var.domain)"
  value       = google_compute_global_address.lb.address
}

output "frontend_bucket" {
  value = google_storage_bucket.frontend.name
}

output "url_map_name" {
  description = "Used for Cloud CDN cache invalidation"
  value       = google_compute_url_map.main.name
}

output "api_key" {
  description = "Browser API key for Identity Platform (written into frontend/config.js by the workflow)"
  value       = google_apikeys_key.web.key_string
  sensitive   = true
}

output "cloud_sql_connection_name" {
  value = google_sql_database_instance.main.connection_name
}

output "checkout_topic" {
  value = google_pubsub_topic.checkout.id
}

output "orders_dlq_subscription" {
  value = google_pubsub_subscription.orders_dlq.name
}
