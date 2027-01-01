variable "project_id" {
  type        = string
  description = "GCP project ID that hosts the pipeline"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "project_id must be 6-30 chars, lowercase letters, digits or hyphens, start with a letter."
  }
}

variable "region" {
  type        = string
  description = "Region for the function, the audit bucket and stored messages"
  default     = "us-central1"
}

variable "topic_name" {
  type        = string
  description = "Pub/Sub topic name, set by the brief"
  default     = "transactions-topic"
}

variable "retention_days" {
  type        = number
  description = "How long the topic keeps published messages for replay"
  default     = 7

  validation {
    condition     = var.retention_days >= 1 && var.retention_days <= 31
    error_message = "retention_days must be between 1 and 31."
  }
}

variable "labels" {
  type        = map(string)
  description = "Labels applied to resources that support them"
  default = {
    workload    = "txn-anomaly-alerting"
    environment = "lab"
    managed_by  = "terraform"
  }
}

variable "operator_email" {
  type        = string
  description = "Google account that runs the verification scripts"

  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+$", var.operator_email))
    error_message = "operator_email must be an email address."
  }
}
