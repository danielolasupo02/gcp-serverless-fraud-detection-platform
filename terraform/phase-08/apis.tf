# setup_env.sh enables these first (Terraform needs serviceusage on before it can manage
# anything). Declaring them here means a disabled API shows up as drift.

locals {
  required_apis = toset([
    "serviceusage.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "pubsub.googleapis.com",
    "logging.googleapis.com",          # Phase 04
    "storage.googleapis.com",          # Phase 05
    "cloudfunctions.googleapis.com",   # Phase 06
    "run.googleapis.com",              # Phase 06
    "eventarc.googleapis.com",         # Phase 06
    "cloudbuild.googleapis.com",       # Phase 06
    "artifactregistry.googleapis.com", # Phase 06
    "monitoring.googleapis.com",       # Phase 08
  ])
}

resource "google_project_service" "required" {
  for_each = local.required_apis

  project = var.project_id
  service = each.value

  # A destroy must never switch off APIs that something else in the project may use.
  disable_on_destroy = false
}
