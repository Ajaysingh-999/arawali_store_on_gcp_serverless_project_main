# Identity Platform (Firebase Authentication backend) replaces Amazon Cognito:
# email + password sign-up with e-mail verification. The browser talks to the Identity
# Toolkit REST API directly and sends the ID token as "Authorization: Bearer ...";
# the cart/orders functions verify that token (see app/*/auth.py).
resource "google_identity_platform_config" "main" {
  project = var.project_id

  authorized_domains = ["localhost", local.site_domain]

  sign_in {
    allow_duplicate_emails = false

    email {
      enabled           = true
      password_required = true
    }
  }

  depends_on = [google_project_service.apis]
}

# Verification links in the e-mails point back to the storefront, which completes the
# verification (frontend/index.html handles ?mode=verifyEmail&oobCode=...).
resource "terraform_data" "email_callback" {
  triggers_replace = [local.site_domain]

  provisioner "local-exec" {
    command = <<-EOT
      curl -sS --fail-with-body -X PATCH \
        "https://identitytoolkit.googleapis.com/admin/v2/projects/${var.project_id}/config?updateMask=notification.sendEmail.callbackUri" \
        -H "Authorization: Bearer $(gcloud auth print-access-token)" \
        -H "x-goog-user-project: ${var.project_id}" \
        -H "Content-Type: application/json" \
        -d '{"notification":{"sendEmail":{"callbackUri":"https://${local.site_domain}/"}}}'
    EOT
  }

  depends_on = [google_identity_platform_config.main]
}

# Browser API key, limited to the two Google APIs the login screen calls
resource "google_apikeys_key" "web" {
  name         = "${local.name}-web"
  display_name = "${local.name} web client"
  project      = var.project_id

  restrictions {
    api_targets {
      service = "identitytoolkit.googleapis.com"
    }
    api_targets {
      service = "securetoken.googleapis.com"
    }
  }

  depends_on = [google_project_service.apis]
}
