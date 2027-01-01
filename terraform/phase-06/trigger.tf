# Phase 06: the trigger. A push subscription sends each message to the function with a token
# for transaction-invoker. Messages that keep failing go to a dead-letter topic.

locals {
  pubsub_agent = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

resource "google_pubsub_topic" "dead_letter" {
  name    = "transactions-dead-letter"
  project = var.project_id
  labels  = var.labels

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.required]
}

# A topic keeps nothing without a subscription, so failed messages wait here for an engineer.
resource "google_pubsub_subscription" "dead_letter" {
  name                       = "transactions-dead-letter-review"
  project                    = var.project_id
  topic                      = google_pubsub_topic.dead_letter.id
  labels                     = var.labels
  message_retention_duration = "604800s"

  expiration_policy {
    ttl = "" # never expires
  }
}

resource "google_pubsub_subscription" "function" {
  name                       = "transactions-to-function"
  project                    = var.project_id
  topic                      = google_pubsub_topic.transactions.id
  labels                     = var.labels
  ack_deadline_seconds       = 90 # longer than the function's timeout
  message_retention_duration = "604800s"

  push_config {
    push_endpoint = "${local.function_url}/"

    oidc_token {
      service_account_email = google_service_account.invoker.email
      audience              = local.function_url
    }
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.dead_letter.id
    max_delivery_attempts = 10
  }

  expiration_policy {
    ttl = ""
  }

  depends_on = [google_cloud_run_v2_service_iam_member.invoker]
}

# Pub/Sub itself moves failed messages, so it needs these two roles.
resource "google_pubsub_topic_iam_member" "dead_letter_publisher" {
  project = var.project_id
  topic   = google_pubsub_topic.dead_letter.name
  role    = "roles/pubsub.publisher"
  member  = local.pubsub_agent
}

resource "google_pubsub_subscription_iam_member" "dead_letter_subscriber" {
  project      = var.project_id
  subscription = google_pubsub_subscription.function.name
  role         = "roles/pubsub.subscriber"
  member       = local.pubsub_agent
}
