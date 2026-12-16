# Global external Application Load Balancer + Cloud CDN replaces CloudFront.
#
#   /api/products*  -> catalog function   (serverless NEG)
#   /api/cart*      -> cart function
#   /api/orders*    -> orders function
#   everything else -> Cloud Storage frontend bucket (Cloud CDN)
#
# Single domain, so the browser needs no CORS configuration.

resource "google_compute_global_address" "lb" {
  name = "${local.name}-lb-ip"

  depends_on = [google_project_service.apis]
}

# Google-managed certificate. Provisioning takes ~10-60 minutes after the first apply
# (the domain must resolve to the load balancer IP; <ip>.sslip.io does so automatically).
resource "google_compute_managed_ssl_certificate" "main" {
  # The name must change whenever the domain changes, so create_before_destroy can
  # build the new certificate before removing the old one.
  name = "${substr(local.name, 0, 30)}-cert-${substr(md5(local.site_domain), 0, 8)}"

  managed {
    domains = [local.site_domain]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ---------- frontend (bucket + CDN) ----------
resource "google_compute_backend_bucket" "frontend" {
  name        = "${local.name}-frontend"
  bucket_name = google_storage_bucket.frontend.name
  enable_cdn  = true

  cdn_policy {
    cache_mode        = "CACHE_ALL_STATIC"
    default_ttl       = 3600
    client_ttl        = 3600
    max_ttl           = 86400
    negative_caching  = true
    serve_while_stale = 86400
  }
}

# ---------- API (serverless NEG -> function) ----------
resource "google_compute_region_network_endpoint_group" "api" {
  for_each              = local.api_functions
  name                  = "${local.name}-${each.key}-neg"
  region                = var.region
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = {
      catalog = google_cloudfunctions2_function.catalog.service_config[0].service
      cart    = google_cloudfunctions2_function.cart.service_config[0].service
      orders  = google_cloudfunctions2_function.orders.service_config[0].service
    }[each.key]
  }
}

resource "google_compute_backend_service" "api" {
  for_each              = local.api_functions
  name                  = "${local.name}-${each.key}-backend"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  security_policy       = google_compute_security_policy.api.id
  enable_cdn            = false

  backend {
    group = google_compute_region_network_endpoint_group.api[each.key].id
  }

  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

# ---------- routing ----------
resource "google_compute_url_map" "main" {
  name            = "${local.name}-urlmap"
  default_service = google_compute_backend_bucket.frontend.id

  host_rule {
    hosts        = ["*"]
    path_matcher = "main"
  }

  path_matcher {
    name            = "main"
    default_service = google_compute_backend_bucket.frontend.id

    path_rule {
      paths   = ["/api/products", "/api/products/*"]
      service = google_compute_backend_service.api["catalog"].id
    }
    path_rule {
      paths   = ["/api/cart", "/api/cart/*"]
      service = google_compute_backend_service.api["cart"].id
    }
    path_rule {
      paths   = ["/api/orders", "/api/orders/*"]
      service = google_compute_backend_service.api["orders"].id
    }
  }
}

resource "google_compute_target_https_proxy" "main" {
  name             = "${local.name}-https-proxy"
  url_map          = google_compute_url_map.main.id
  ssl_certificates = [google_compute_managed_ssl_certificate.main.id]
}

resource "google_compute_global_forwarding_rule" "https" {
  name                  = "${local.name}-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_address            = google_compute_global_address.lb.id
  ip_protocol           = "TCP"
  port_range            = "443"
  target                = google_compute_target_https_proxy.main.id
}

# ---------- HTTP -> HTTPS redirect ----------
resource "google_compute_url_map" "redirect" {
  name = "${local.name}-http-redirect"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

resource "google_compute_target_http_proxy" "redirect" {
  name    = "${local.name}-http-proxy"
  url_map = google_compute_url_map.redirect.id
}

resource "google_compute_global_forwarding_rule" "http" {
  name                  = "${local.name}-http"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_address            = google_compute_global_address.lb.id
  ip_protocol           = "TCP"
  port_range            = "80"
  target                = google_compute_target_http_proxy.redirect.id
}
