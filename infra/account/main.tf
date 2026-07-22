locals {
  seed_project_id     = "flightdeck-seed"
  seed_project_number = "1080654492019"
  org_id              = "676875465713"
  region              = "us-central1" # decided by the region-parity spike
  state_bucket        = "flightdeck-seed-tfstate"
  github_repo         = "bijilsubhash/flightdeck"
}

# Kept out of the repo (public) and marked sensitive so it never appears in
# plan output posted to PRs. CI: ADMIN_EMAIL Actions secret; local: .env.
variable "admin_email" {
  description = "The break-glass admin identity (BOOTSTRAP.md) — never Terraform-managed itself."
  type        = string
  sensitive   = true
}

# Locally this runs as the planner SA via impersonation (see infra/README.md);
# in CI the google-github-actions/auth step supplies planner (PR plan) or
# runner (merge apply) credentials directly through WIF.
provider "google" {
  project = local.seed_project_id
  region  = local.region
}
