output "project_id" {
  value = var.project_id
}

output "topic_name" {
  value = google_pubsub_topic.transactions.name
}

output "topic_id" {
  description = "Used in phase 06 as the function trigger"
  value       = google_pubsub_topic.transactions.id
}

output "schema_id" {
  value = google_pubsub_schema.transaction_event.id
}

output "publisher_service_account" {
  value = google_service_account.publisher.email
}

output "invoker_service_account" {
  description = "Used in phase 06 as the trigger identity and as ALLOWED_CALLER"
  value       = google_service_account.invoker.email
}

output "audit_bucket" {
  description = "Used in phase 06 as AUDIT_BUCKET"
  value       = google_storage_bucket.audit.name
}

output "detector_service_account" {
  description = "Used in phase 06 as the function's identity"
  value       = google_service_account.detector.email
}

output "function_url" {
  value = local.function_url
}
