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

# Phase 03: identity that Pub/Sub uses to deliver events to the function. Phase 06 grants it
# roles/run.invoker on the function, and the function itself accepts no other caller.

resource "google_service_account" "invoker" {
  project      = var.project_id
  account_id   = "transaction-invoker"
  display_name = "Delivers transaction events to the function"

  depends_on = [google_project_service.required]
}

# Lets the operator request short-lived tokens as these two accounts, so the tests use real
# Google-signed JWTs and no key file. It does not allow acting as them on Google Cloud APIs.
resource "google_service_account_iam_member" "operator_tokens" {
  for_each = {
    invoker   = google_service_account.invoker.name
    publisher = google_service_account.publisher.name
  }

  service_account_id = each.value
  role               = "roles/iam.serviceAccountOpenIdTokenCreator"
  member             = "user:${var.operator_email}"
}

# Phase 05: identity the function runs as. It can add files to the audit bucket, and cannot
# read, replace or delete them.

resource "google_service_account" "detector" {
  project      = var.project_id
  account_id   = "anomaly-detector"
  display_name = "Runs the anomaly detection function"

  depends_on = [google_project_service.required]
}

resource "google_storage_bucket_iam_member" "detector" {
  bucket = google_storage_bucket.audit.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.detector.email}"
}

# Lets the operator test the bucket as the function's identity, without a key file.
resource "google_service_account_iam_member" "operator_as_detector" {
  service_account_id = google_service_account.detector.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "user:${var.operator_email}"
}
