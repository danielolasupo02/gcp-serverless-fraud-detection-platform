# Phase 05: audit bucket for anomalies.
# Versioning keeps the original when a file is replaced. The retention policy stops anyone,
# owners included, from permanently deleting a version before its time is up.

resource "google_storage_bucket" "audit" {
  name     = "${var.project_id}-anomaly-audit" # bucket names are unique across all of Google Cloud
  project  = var.project_id
  location = var.region
  labels   = var.labels

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = var.audit_force_destroy

  versioning {
    enabled = true
  }

  # Not locked. Locking cannot be undone and would block deleting this lab project.
  dynamic "retention_policy" {
    for_each = var.audit_retention_days > 0 ? [1] : []
    content {
      retention_period = var.audit_retention_days * 86400
      is_locked        = false
    }
  }

  depends_on = [google_project_service.required]
}

# Records who reads and writes objects, which Cloud Storage does not log by default.
resource "google_project_iam_audit_config" "storage" {
  project = var.project_id
  service = "storage.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }
}
