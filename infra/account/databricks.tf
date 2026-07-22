# Unity Catalog metastore + workspaces (issue #6). Account-level Databricks
# resources live here; workspace-internal resources (catalogs, grants, service
# principals) belong to the separate `workspace` state root (later slice).

# Kept out of the repo (public) and marked sensitive so it never appears in
# plan output posted to PRs. CI: DATABRICKS_ACCOUNT_ID Actions secret; local:
# .env. Recorded in BOOTSTRAP.md's execution record.
variable "databricks_account_id" {
  description = "Databricks account ID (BOOTSTRAP.md §5)."
  type        = string
  sensitive   = true

  # An unset Actions secret arrives as an empty string — fail the plan loudly
  # instead of planning against a blank account.
  validation {
    condition     = length(var.databricks_account_id) > 0
    error_message = "databricks_account_id is empty — set the DATABRICKS_ACCOUNT_ID Actions secret / .env entry (BOOTSTRAP.md §9)."
  }
}

# Plans authenticate as the planner, applies as the runner — mirroring the GCP
# split. CI sets this per job; locally .env points at the planner. Both SAs are
# registered as Databricks account admins (BOOTSTRAP.md §9): Databricks has no
# read-only account role, so the planner's read-only property holds on GCP but
# not in the Databricks control plane — a documented wart, not an oversight.
variable "databricks_google_service_account" {
  description = "Service account the Databricks provider authenticates as (planner for plans, runner for applies)."
  type        = string
}

# Authenticates with Google-issued tokens minted for the SA above — no
# Databricks tokens or secrets exist anywhere. The SA needs TokenCreator on
# itself for this (service-accounts.tf).
provider "databricks" {
  host                   = "https://accounts.gcp.databricks.com"
  account_id             = var.databricks_account_id
  google_service_account = var.databricks_google_service_account
}

# Databricks auto-enables both during workspace creation; declaring them keeps
# the teardown-rebuild story explicit. Left enabled on destroy: disablement
# ordering fights workspace deletion, and destroying the project removes them
# anyway.
resource "google_project_service" "platform" {
  for_each = toset([
    "compute.googleapis.com",
    "storage.googleapis.com",
  ])

  project            = google_project.platform.project_id
  service            = each.value
  disable_on_destroy = false
}

# One metastore per region; all workspaces in the region attach to it. No
# storage_root on purpose — catalogs bring their own storage (workspace root,
# later slice), so nothing lands in an account-wide default bucket.
resource "databricks_metastore" "this" {
  name   = "flightdeck-${local.region}"
  region = local.region

  # Phase 1 exit test is full teardown + rebuild; without this, destroy would
  # wedge on any catalog created inside.
  force_destroy = true

  # The provider first authenticates here during the bootstrap apply; the
  # runner's self-TokenCreator grant must exist by then.
  depends_on = [google_service_account_iam_policy.runner]
}

locals {
  # One entry per workspace — a second workspace is a new entry here, nothing
  # else. All workspaces share the region (and thus the metastore).
  workspaces = {
    primary = { name = "flightdeck" }
  }
}

# Databricks-managed VPC — deliberate (no network_id): the serverless-first
# cost strategy makes classic-compute networking mostly moot. Customer-managed
# VPC + PSC is governance-track stretch content, and Databricks has signalled
# managed-VPC deprecation for new classic deployments — both noted for the
# governance article.
resource "databricks_mws_workspaces" "this" {
  for_each = local.workspaces

  account_id     = var.databricks_account_id
  workspace_name = each.value.name
  location       = local.region

  cloud_resource_container {
    gcp {
      project_id = google_project.platform.project_id
    }
  }

  # Created after the metastore so Databricks' automatic-UC path never races
  # us into an auto-created default metastore for the region.
  depends_on = [
    databricks_metastore.this,
    google_project_service.platform,
  ]
}

resource "databricks_metastore_assignment" "this" {
  for_each = databricks_mws_workspaces.this

  metastore_id = databricks_metastore.this.id
  workspace_id = each.value.workspace_id
}

# The break-glass admin exists at account level since bootstrap (never
# Terraform-managed); this only looks up its principal ID. depends_on defers
# the read past the first apply's IAM grants — before they exist, the provider
# cannot authenticate at plan time.
data "databricks_user" "admin" {
  user_name = var.admin_email

  depends_on = [
    google_service_account_iam_policy.planner,
    google_service_account_iam_policy.runner,
  ]
}

# Workspace admin via identity federation, so the demo holds: merge, then log
# in at the workspace URL.
resource "databricks_mws_permission_assignment" "admin" {
  for_each = databricks_mws_workspaces.this

  workspace_id = each.value.workspace_id
  principal_id = data.databricks_user.admin.id
  permissions  = ["ADMIN"]

  # Identity federation requires the workspace to be UC-assigned first.
  depends_on = [databricks_metastore_assignment.this]
}

output "workspace_urls" {
  description = "Log-in URLs, one per workspace."
  value       = { for k, ws in databricks_mws_workspaces.this : k => ws.workspace_url }
}
