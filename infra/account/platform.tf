# The platform project: hosts the Databricks workspace and data (later
# slices). Env separation is catalog-level by design — no per-env projects.

variable "billing_account_id" {
  description = "Billing account attached to Terraform-created projects. Not committed (public repo): CI sets it from the BILLING_ACCOUNT_ID Actions variable, locally it comes from .env. Sensitive so plan comments on public PRs don't print it."
  type        = string
  sensitive   = true
}

resource "google_project" "platform" {
  project_id      = "flightdeck-platform"
  name            = "flightdeck-platform"
  org_id          = local.org_id
  billing_account = var.billing_account_id
}

resource "google_project_iam_member" "planner_platform" {
  project = google_project.platform.project_id
  role    = "roles/viewer"
  member  = google_service_account.planner.member
}
