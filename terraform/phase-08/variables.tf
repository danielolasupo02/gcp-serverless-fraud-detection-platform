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

variable "audit_retention_days" {
  type        = number
  description = "Days before an audit record can be permanently deleted. One day suits a lab. Zero removes the policy, for teardown only."
  default     = 1

  validation {
    condition     = var.audit_retention_days >= 0 && var.audit_retention_days <= 3650
    error_message = "audit_retention_days must be between 0 and 3650."
  }
}

variable "audit_force_destroy" {
  type        = bool
  description = "Lets terraform destroy delete a bucket that still holds records. Only teardown.sh sets this."
  default     = false
}

variable "alert_email" {
  type        = string
  description = "Where alerts go. Defaults to operator_email."
  default     = null
}

variable "alert_threshold" {
  type        = number
  description = "Alert when there are more anomalies than this in 5 minutes"
  default     = 10
}
