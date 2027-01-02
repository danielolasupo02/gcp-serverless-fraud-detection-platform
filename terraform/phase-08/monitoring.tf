# Phase 08: turns anomaly log entries into a metric, and emails someone when there are too many.

resource "google_logging_metric" "anomalies" {
  name        = "transaction_anomalies"
  project     = var.project_id
  description = "Anomalies flagged by the detect-anomalies function"

  filter = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${local.function_name}"
    jsonPayload.is_anomaly=true
  EOT

  metric_descriptor {
    metric_kind  = "DELTA"
    value_type   = "INT64"
    display_name = "Transaction anomalies"

    labels {
      key         = "rule"
      value_type  = "STRING"
      description = "Rule that matched"
    }
  }

  # Only a few possible values. A label per account would create a time series per customer.
  label_extractors = {
    rule = "EXTRACT(jsonPayload.detected_rule)"
  }

  depends_on = [google_project_service.required]
}

resource "google_monitoring_notification_channel" "email" {
  project      = var.project_id
  display_name = "Transaction anomaly alerts"
  type         = "email"
  labels = {
    email_address = coalesce(var.alert_email, var.operator_email)
  }

  depends_on = [google_project_service.required]
}

# An alert cannot refer to a metric that Cloud Monitoring has not registered yet.
resource "time_sleep" "metric" {
  create_duration = "90s"

  depends_on = [google_logging_metric.anomalies]
}

resource "google_monitoring_alert_policy" "anomalies" {
  project               = var.project_id
  display_name          = "More than ${var.alert_threshold} transaction anomalies in 5 minutes"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = [google_monitoring_notification_channel.email.id]
  user_labels           = var.labels

  conditions {
    display_name = "Anomalies in 5 minutes"

    condition_threshold {
      filter          = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.anomalies.name}\" AND resource.type=\"cloud_run_revision\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.alert_threshold
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM" # both rules together
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      The function flagged more than ${var.alert_threshold} transactions in 5 minutes.

      1. See which accounts and rules: [anomaly log](https://console.cloud.google.com/logs/query;query=resource.type%3D%22cloud_run_revision%22%0AjsonPayload.is_anomaly%3Dtrue;duration=PT1H?project=${var.project_id})
      2. One account: treat it as possible fraud on that account.
      3. Many accounts: check whether an upstream system is sending wrong amounts or resending events.
      4. Evidence for each one: [audit bucket](https://console.cloud.google.com/storage/browser/${google_storage_bucket.audit.name}/anomalies?project=${var.project_id})
    EOT
  }

  depends_on = [time_sleep.metric]
}

# Watches the pipeline itself: an event here was never checked for anomalies.
resource "google_monitoring_alert_policy" "dead_letter" {
  project               = var.project_id
  display_name          = "Transactions could not be processed"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  user_labels           = var.labels

  conditions {
    display_name = "Messages in the dead-letter queue"

    condition_threshold {
      filter          = "metric.type=\"pubsub.googleapis.com/subscription/num_undelivered_messages\" AND resource.type=\"pubsub_subscription\" AND resource.label.subscription_id=\"${google_pubsub_subscription.dead_letter.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      The function failed 10 times on at least one event, so it was never checked.

      1. Find the cause: [function errors](https://console.cloud.google.com/logs/query;query=resource.type%3D%22cloud_run_revision%22%0AjsonPayload.status%3D%22FAILED%22;duration=P1D?project=${var.project_id})
      2. Fix it, then publish the events from `${google_pubsub_subscription.dead_letter.name}` to `${google_pubsub_topic.transactions.name}` again.
    EOT
  }
}
