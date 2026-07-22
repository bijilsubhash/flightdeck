terraform {
  # CI pins the exact release (.github/workflows/terraform.yml); locals must be
  # at least as new as CI, or they cannot read the state CI writes.
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.0"
    }
  }

  # The bootstrap state bucket hosts two state roots as prefixes:
  #   account/   — this root: GCP projects, WIF, metastore, workspace
  #   workspace/ — catalogs, grants, service principals, policies (later slice)
  backend "gcs" {
    bucket = "flightdeck-seed-tfstate"
    prefix = "account"
  }
}
