resource "google_monitoring_notification_channel" "email" {
  display_name = "${local.name} alerts"
  type         = "email"

  labels = {
    email_address = var.alarm_email
  }

  depends_on = [google_project_service.apis]
}

locals {
  # Cloud Run service name of every function == function name
  fn_service_names = { for f in local.functions : f => "${local.name}-${f}" }
}

# 5xx responses per function (Lambda "Errors" alarm)
resource "google_monitoring_alert_policy" "function_errors" {
  for_each     = local.fn_service_names
  display_name = "${each.value}-errors"
  combiner     = "OR"

  conditions {
    display_name = "${each.value} 5xx responses"
    condition_threshold {
      filter = join(" AND ", [
        "resource.type = \"cloud_run_revision\"",
        "resource.labels.service_name = \"${each.value}\"",
        "metric.type = \"run.googleapis.com/request_count\"",
        "metric.labels.response_code_class = \"5xx\"",
      ])
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  alert_strategy {
    auto_close = "1800s"
  }
}

# Dead-letter subscription not empty (DLQ alarm)
resource "google_monitoring_alert_policy" "dlq" {
  display_name = "${local.name}-orders-dlq-not-empty"
  combiner     = "OR"

  conditions {
    display_name = "Messages waiting in the orders DLQ"
    condition_threshold {
      filter = join(" AND ", [
        "resource.type = \"pubsub_subscription\"",
        "resource.labels.subscription_id = \"${google_pubsub_subscription.orders_dlq.name}\"",
        "metric.type = \"pubsub.googleapis.com/subscription/num_undelivered_messages\"",
      ])
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  alert_strategy {
    auto_close = "1800s"
  }
}

# Load balancer 5xx (API Gateway 5xx alarm)
resource "google_monitoring_alert_policy" "lb_5xx" {
  display_name = "${local.name}-lb-5xx"
  combiner     = "OR"

  conditions {
    display_name = "Load balancer 5xx responses"
    condition_threshold {
      filter = join(" AND ", [
        "resource.type = \"https_lb_rule\"",
        "metric.type = \"loadbalancing.googleapis.com/https/request_count\"",
        "metric.labels.response_code_class = \"500\"",
      ])
      comparison      = "COMPARISON_GT"
      threshold_value = 4
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  alert_strategy {
    auto_close = "1800s"
  }
}

# Cloud SQL CPU (RDS CPU alarm)
resource "google_monitoring_alert_policy" "sql_cpu" {
  display_name = "${local.name}-sql-cpu-high"
  combiner     = "OR"

  conditions {
    display_name = "Cloud SQL CPU > 80%"
    condition_threshold {
      filter = join(" AND ", [
        "resource.type = \"cloudsql_database\"",
        "resource.labels.database_id = \"${var.project_id}:${google_sql_database_instance.main.name}\"",
        "metric.type = \"cloudsql.googleapis.com/database/cpu/utilization\"",
      ])
      comparison      = "COMPARISON_GT"
      threshold_value = 0.8
      duration        = "600s"

      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_MEAN"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  alert_strategy {
    auto_close = "1800s"
  }
}

# Dashboard (CloudWatch dashboard equivalent)
locals {
  dash_tiles = [
    {
      title  = "Function 5xx responses"
      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/request_count\" AND metric.labels.response_code_class=\"5xx\" AND resource.labels.service_name=starts_with(\"${local.name}-\")"
      align  = "ALIGN_SUM"
      group  = ["resource.label.service_name"]
    },
    {
      title  = "Function requests"
      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/request_count\" AND resource.labels.service_name=starts_with(\"${local.name}-\")"
      align  = "ALIGN_SUM"
      group  = ["resource.label.service_name"]
    },
    {
      title  = "Load balancer requests by response class"
      filter = "resource.type=\"https_lb_rule\" AND metric.type=\"loadbalancing.googleapis.com/https/request_count\""
      align  = "ALIGN_SUM"
      group  = ["metric.label.response_code_class"]
    },
    {
      title  = "Pub/Sub undelivered messages"
      filter = "resource.type=\"pubsub_subscription\" AND metric.type=\"pubsub.googleapis.com/subscription/num_undelivered_messages\" AND resource.labels.subscription_id=starts_with(\"${local.name}-\")"
      align  = "ALIGN_MAX"
      group  = ["resource.label.subscription_id"]
    },
    {
      title  = "Cloud SQL CPU utilization"
      filter = "resource.type=\"cloudsql_database\" AND metric.type=\"cloudsql.googleapis.com/database/cpu/utilization\""
      align  = "ALIGN_MEAN"
      group  = ["resource.label.database_id"]
    },
  ]
}

resource "google_monitoring_dashboard" "main" {
  dashboard_json = jsonencode({
    displayName = "${local.name}-dashboard"
    mosaicLayout = {
      columns = 12
      tiles = [for i, t in local.dash_tiles : {
        xPos   = (i % 2) * 6
        yPos   = floor(i / 2) * 4
        width  = 6
        height = 4
        widget = {
          title = t.title
          xyChart = {
            dataSets = [{
              plotType = "LINE"
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = t.filter
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = t.align
                    crossSeriesReducer = t.align == "ALIGN_SUM" ? "REDUCE_SUM" : "REDUCE_MAX"
                    groupByFields      = t.group
                  }
                }
              }
            }]
          }
        }
      }]
    }
  })

  depends_on = [google_project_service.apis]
}
