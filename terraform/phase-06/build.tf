# Phase 06: the function's source code and the identity that builds it.

locals {
  function_dir = "${path.module}/../../function"
  schema_file  = "transaction-event.schema.json"
}

# The function's own files plus the JSON Schema, which lives outside function/. Nothing from
# tests/ is included.
data "archive_file" "function" {
  type        = "zip"
  output_path = "${path.module}/.build/function.zip"

  dynamic "source" {
    for_each = setunion(fileset(local.function_dir, "*.py"), ["requirements.txt"])
    content {
      filename = source.value
      content  = file("${local.function_dir}/${source.value}")
    }
  }

  source {
    filename = local.schema_file
    content  = file("${path.module}/../../schemas/${local.schema_file}")
  }
}

resource "google_storage_bucket" "source" {
  name                        = "${var.project_id}-function-source"
  project                     = var.project_id
  location                    = var.region
  labels                      = var.labels
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true

  depends_on = [google_project_service.required]
}

# The hash in the name makes every code change a new deployment.
resource "google_storage_bucket_object" "source" {
  name   = "detect-anomalies-${data.archive_file.function.output_md5}.zip"
  bucket = google_storage_bucket.source.name
  source = data.archive_file.function.output_path
}

# By default builds run as the Compute Engine default account, which can hold broad access.
resource "google_service_account" "builder" {
  project      = var.project_id
  account_id   = "function-builder"
  display_name = "Builds the detection function"

  depends_on = [google_project_service.required]
}

resource "google_project_iam_member" "builder" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/artifactregistry.writer",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.builder.email}"
}

resource "google_project_iam_member" "builder_source" {
  project = var.project_id
  role    = "roles/storage.objectViewer"
  member  = "serviceAccount:${google_service_account.builder.email}"

  condition {
    title       = "not-the-audit-bucket"
    description = "Builds read source code, never audit records"
    expression  = "!resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.audit.name}\")"
  }
}

# New grants take a minute or two to work, and a build that starts too early fails.
resource "time_sleep" "builder_roles" {
  create_duration = "90s"

  depends_on = [google_project_iam_member.builder, google_project_iam_member.builder_source]
}
