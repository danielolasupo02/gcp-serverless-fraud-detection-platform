# Phase 06: the function. There is no allUsers grant, so Cloud Run refuses every request
# without a valid token before any of our code runs.

data "google_project" "this" {
  project_id = var.project_id

  depends_on = [google_project_service.required]
}

locals {
  function_name = "detect-anomalies"
  # Known before the function exists, so it can be both the function's setting and the
  # audience that Pub/Sub puts in its token.
  function_url = "https://${local.function_name}-${data.google_project.this.number}.${var.region}.run.app"
}

resource "google_cloudfunctions2_function" "detector" {
  name        = local.function_name
  project     = var.project_id
  location    = var.region
  description = "Flags high-value and high-velocity transactions"
  labels      = var.labels

  build_config {
    runtime         = "python311"
    entry_point     = "detect_anomalies"
    service_account = google_service_account.builder.id

    source {
      storage_source {
        bucket = google_storage_bucket.source.name
        object = google_storage_bucket_object.source.name
      }
    }
  }

  service_config {
    service_account_email = google_service_account.detector.email
    ingress_settings      = "ALLOW_ALL"
    timeout_seconds       = 60
    available_memory      = "512Mi"
    available_cpu         = "1"

    # The velocity rule counts in memory, so two instances would each see half the burst.
    min_instance_count               = 0
    max_instance_count               = 1
    max_instance_request_concurrency = 10

    environment_variables = {
      AUDIT_BUCKET      = google_storage_bucket.audit.name
      ALLOWED_CALLER    = google_service_account.invoker.email
      EXPECTED_AUDIENCE = local.function_url
      # Safe only because this function requires authentication. See function/auth.py.
      TRUST_PLATFORM_SIGNATURE = "true"
      # Set by the platform on new functions. Declared so it does not show up as drift.
      LOG_EXECUTION_ID = "true"
    }
  }

  depends_on = [time_sleep.builder_roles, google_storage_bucket_iam_member.detector]
}

resource "google_cloud_run_v2_service_iam_member" "invoker" {
  project  = var.project_id
  location = var.region
  name     = google_cloudfunctions2_function.detector.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.invoker.email}"
}
