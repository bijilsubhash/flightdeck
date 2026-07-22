# Infrastructure

Terraform for the Flightdeck platform. Apply is **CI-only**: the only way to
change infrastructure is to merge a PR to `main` (issue #5's spine — the
enterprise pattern, adopted from day one).

## State roots

State lives in the bootstrap bucket `gs://flightdeck-seed-tfstate`
(BOOTSTRAP.md §7), one prefix per root:

| Root | Prefix | Directory | Owns |
| --- | --- | --- | --- |
| `account` | `account/` | `infra/account/` | GCP projects, WIF, metastore, workspace |
| `workspace` | `workspace/` | _(later slice)_ | catalogs, grants, service principals, policies |

## How changes flow

1. Open a PR touching `infra/**`. CI runs `terraform plan` as the read-only
   **planner** SA (`terraform-planner@flightdeck-seed.iam.gserviceaccount.com`)
   and posts the plan as a PR comment — that comment is the review artifact.
2. Merge. CI runs `terraform apply` as the **runner** SA
   (`terraform-runner@flightdeck-seed.iam.gserviceaccount.com`).

Both jobs authenticate through Workload Identity Federation (pool `github` in
`flightdeck-seed`): GitHub's OIDC token is exchanged for SA credentials, scoped
by IAM so that any workflow in this repo may impersonate the planner, but
**only a push to `main` may impersonate the runner**. No service-account keys
exist anywhere, and no principal outside CI can act as the runner — local
apply is not a permissions gap, it's the design.

## Local plan

Requires Terraform ≥ 1.9 (homebrew-core stops at 1.5.7 — use
`brew install hashicorp/tap/terraform`) and gcloud ADC as the admin
(`gcloud auth application-default login`).

`.envrc`/`.env` (see `.env.example`) export
`GOOGLE_IMPERSONATE_SERVICE_ACCOUNT` and
`GOOGLE_BACKEND_IMPERSONATE_SERVICE_ACCOUNT` pointing at the planner SA, so a
bare plan is read-only by default:

```sh
cd infra/account
terraform init
terraform plan -lock=false   # planner can read state but cannot take the lock
```

## Break-glass

If CI, WIF, or Terraform itself is wedged, the break-glass admin
(`ADMIN_EMAIL` in `.env`, project owner) can re-grant itself
`roles/iam.serviceAccountTokenCreator` on the runner SA and apply locally —
that path exists for recovery only, and the grant must be removed again
afterwards (the next CI apply will do it: the SA IAM policies are
authoritative in `infra/account/service-accounts.tf`).
