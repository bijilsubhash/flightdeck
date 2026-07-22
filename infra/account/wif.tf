# Workload Identity Federation: GitHub Actions exchanges its OIDC token for
# service-account credentials. No long-lived keys exist anywhere.

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"
  description               = "Identities for GitHub Actions workflows in ${local.github_repo}"
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"
  description                        = "Trusts GitHub's OIDC issuer, restricted to ${local.github_repo}"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }

  # The repo is public: without this condition any GitHub repo's token would
  # pass the pool boundary and only the SA bindings would stand in the way.
  attribute_condition = "assertion.repository == \"${local.github_repo}\""

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

locals {
  # Any workflow ref in the repo (pull_request plans and pushes alike).
  ci_repo_principal = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${local.github_repo}"

  # Exactly a push to main — the only identity allowed to impersonate the runner.
  ci_main_principal = "principal://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/subject/repo:${local.github_repo}:ref:refs/heads/main"
}
