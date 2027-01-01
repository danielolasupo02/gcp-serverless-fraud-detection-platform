terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
  }

  # Local state, kept out of Git.
}

provider "google" {
  project = var.project_id
  region  = var.region
}
