# Identity for the system that sends transactions. It can publish to this one topic and
# holds no role on the project.

resource "google_service_account" "publisher" {
  project      = var.project_id
  account_id   = "transaction-publisher"
  display_name = "Publishes transaction events"

  depends_on = [google_project_service.required]
}

resource "google_pubsub_topic_iam_member" "publisher" {
  project = var.project_id
  topic   = google_pubsub_topic.transactions.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.publisher.email}"
}
