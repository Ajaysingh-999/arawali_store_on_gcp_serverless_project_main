variable "project_id" {
  type        = string
  description = "Google Cloud project ID (billing must be enabled)"
}

variable "region" {
  type        = string
  default     = "us-central1"
  description = "Region for functions, Cloud SQL, Firestore and the VPC connector"
}

variable "project_name" {
  type    = string
  default = "shopnova"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "domain" {
  type        = string
  default     = ""
  description = "Optional custom domain (A record must point to the load balancer IP). Empty = use <ip>.sslip.io"
}

variable "db_tier" {
  type        = string
  default     = "db-f1-micro"
  description = "Cloud SQL machine tier"
}

variable "db_name" {
  type    = string
  default = "shop"
}

variable "db_username" {
  type    = string
  default = "shop_app"
}

variable "smtp_host" {
  type        = string
  description = "SMTP server hostname, e.g. smtp.gmail.com or smtp.sendgrid.net"
}

variable "smtp_port" {
  type        = number
  default     = 587
  description = "587 (STARTTLS) or 465 (implicit TLS). Port 25 is blocked on Google Cloud."
}

variable "smtp_username" {
  type        = string
  description = "SMTP login user"
}

variable "smtp_password" {
  type        = string
  sensitive   = true
  description = "SMTP password / app password / API key"
}

variable "smtp_from_email" {
  type        = string
  description = "From address for order confirmation emails (must be allowed by your SMTP provider)"
}

variable "alarm_email" {
  type        = string
  description = "Email that receives Cloud Monitoring alert notifications"
}
