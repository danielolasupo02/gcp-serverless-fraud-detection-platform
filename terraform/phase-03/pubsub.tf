# Phase 01: the transactions topic and the schema it enforces.
# Pub/Sub accepts Avro or Protocol Buffer schemas, not JSON Schema, so the Avro file holds
# the field names and types. tests/test_contract.py keeps it in step with the JSON Schema.

resource "google_pubsub_schema" "transaction_event" {
  name       = "transaction-event"
  project    = var.project_id
  type       = "AVRO"
  definition = trimspace(file("${path.module}/../../schemas/transaction-event.avsc"))

  depends_on = [google_project_service.required]
}

resource "google_pubsub_topic" "transactions" {
  name    = var.topic_name
  project = var.project_id
  labels  = var.labels

  # A message that does not match is refused at publish time and never stored.
  schema_settings {
    schema   = google_pubsub_schema.transaction_event.id
    encoding = "JSON"
  }

  # Lets a fixed detection function replay past transactions.
  message_retention_duration = "${var.retention_days * 86400}s"

  # Stored messages stay in one region.
  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }
}
