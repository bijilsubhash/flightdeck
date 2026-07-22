# Two identities, two capabilities:
#   terraform-runner  (bootstrap-created) — writes; impersonable only by CI on main
#   terraform-planner (created here)      — reads;  impersonable by CI PRs and humans

data "google_service_account" "runner" {
  account_id = "terraform-runner"
}

resource "google_service_account" "planner" {
  account_id   = "terraform-planner"
  display_name = "Terraform planner (read-only: local and PR plans)"
}

# Read-everything on the seed project. securityReviewer adds the *.getIamPolicy
# permissions that plan refresh needs and roles/viewer lacks.
resource "google_project_iam_member" "planner_seed" {
  for_each = toset([
    "roles/viewer",
    "roles/iam.securityReviewer",
    "roles/iam.workloadIdentityPoolViewer",
  ])

  project = local.seed_project_id
  role    = each.value
  member  = google_service_account.planner.member
}

# Read the Terraform state itself. objectViewer cannot take the state lock, so
# planner runs use `terraform plan -lock=false`.
resource "google_storage_bucket_iam_member" "planner_state" {
  bucket = local.state_bucket
  role   = "roles/storage.objectViewer"
  member = google_service_account.planner.member
}

# --- Who may impersonate whom (authoritative policies) ---

data "google_iam_policy" "planner" {
  binding {
    role    = "roles/iam.workloadIdentityUser"
    members = [local.ci_repo_principal]
  }

  # Humans plan locally by impersonating the planner. The planner grants
  # TokenCreator to itself because the Databricks provider authenticates by
  # minting Google ID tokens for the SA it already runs as (databricks.tf) —
  # self-impersonation, no new privilege.
  binding {
    role = "roles/iam.serviceAccountTokenCreator"
    members = [
      "user:${var.admin_email}",
      google_service_account.planner.member,
    ]
  }
}

resource "google_service_account_iam_policy" "planner" {
  service_account_id = google_service_account.planner.name
  policy_data        = data.google_iam_policy.planner.policy_data
}

# Authoritative: CI-on-main is the ONLY principal that can act as the runner.
# This deliberately removes the break-glass admin's bootstrap-era
# serviceAccountTokenCreator grant (BOOTSTRAP.md §6) — from here on, local
# apply is impossible and all writes flow through merge to main.
data "google_iam_policy" "runner" {
  binding {
    role    = "roles/iam.workloadIdentityUser"
    members = [local.ci_main_principal]
  }

  # Same self-impersonation grant as the planner: the Databricks provider
  # mints Google ID tokens for the runner during applies (databricks.tf).
  binding {
    role    = "roles/iam.serviceAccountTokenCreator"
    members = [data.google_service_account.runner.member]
  }
}

resource "google_service_account_iam_policy" "runner" {
  service_account_id = data.google_service_account.runner.name
  policy_data        = data.google_iam_policy.runner.policy_data
}
