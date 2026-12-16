# Cloud Armor replaces AWS WAF: OWASP preconfigured rules + per-IP rate limit.
# Attached to the API backend services (catalog / cart / orders).
resource "google_compute_security_policy" "api" {
  name        = "${local.name}-armor"
  description = "WAF rules + rate limiting for the ${local.name} API"

  dynamic "rule" {
    for_each = {
      1000 = "sqli-v33-stable"
      1001 = "xss-v33-stable"
      1002 = "lfi-v33-stable"
      1003 = "rce-v33-stable"
    }
    content {
      action      = "deny(403)"
      priority    = tonumber(rule.key)
      description = "OWASP ${rule.value}"
      match {
        expr {
          expression = "evaluatePreconfiguredWaf('${rule.value}', {'sensitivity': 1})"
        }
      }
    }
  }

  # ~1000 requests / 5 min / IP  ==  200 requests / minute / IP
  rule {
    action      = "throttle"
    priority    = 2000
    description = "Rate limit per IP"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
    rate_limit_options {
      conform_action = "allow"
      exceed_action  = "deny(429)"
      enforce_on_key = "IP"
      rate_limit_threshold {
        count        = 200
        interval_sec = 60
      }
    }
  }

  rule {
    action      = "allow"
    priority    = 2147483647
    description = "Default rule"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  depends_on = [google_project_service.apis]
}
