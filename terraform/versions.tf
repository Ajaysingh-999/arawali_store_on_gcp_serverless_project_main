terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google      = { source = "hashicorp/google", version = "~> 6.0" }
    google-beta = { source = "hashicorp/google-beta", version = "~> 6.0" }
    random      = { source = "hashicorp/random", version = "~> 3.6" }
    archive     = { source = "hashicorp/archive", version = "~> 2.6" }
    time        = { source = "hashicorp/time", version = "~> 0.12" }
  }

  # bucket / prefix are passed with -backend-config (see README + workflows)
  backend "gcs" {}
}

provider "google" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}
