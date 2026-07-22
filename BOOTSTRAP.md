# Flightdeck bootstrap (layer 1 — manual, one-time)

Everything in this document is done **once, by a human**. After this document has
been executed, Terraform owns everything: the Phase 1 exit test rebuilds the entire
platform from this document plus `terraform apply`, so every step below is written
to be executed as-is, not paraphrased.

## The three-layer boundary

1. **Manual bootstrap (this document):** billing account, `flightdeck-seed` GCP
   project, Databricks account via GCP Marketplace, first admin, Terraform runner
   service account, Terraform state bucket.
2. **Terraform owns everything else.** If `terraform destroy` + `terraform apply`
   can't recreate it, it doesn't exist. Resources created here that Terraform can
   manage (the seed project, the runner SA, the state bucket and its IAM) are
   imported and managed as code once the Terraform spine is live (issue #5).
3. **Never-Terraform list** — see the [final section](#never-terraform-list-layer-3).

## Prerequisites

- A Google identity that will be the **break-glass admin** (referenced as
  `$ADMIN_EMAIL` throughout). It must be (or become, in step 1) a **Billing
  Account Administrator** on the billing account — required for the Marketplace
  subscription.
- `gcloud` CLI installed and able to log in interactively.
- A browser, for the Console-only steps (billing, Marketplace). Console steps are
  written as click-paths; everything else is a command.

## 0. Shell setup

Every command below assumes these variables in the current shell:

```sh
export ADMIN_EMAIL="admin@example.com"       # the break-glass admin identity (not committed anywhere; also in .env)
export SEED_PROJECT_ID="flightdeck-seed"     # if taken, suffix it (e.g. flightdeck-seed-01) and record the real ID in the execution record
export REGION="us-central1"                  # decided by the region-parity spike; do not change
export STATE_BUCKET="${SEED_PROJECT_ID}-tfstate"
export TF_SA="terraform-runner@${SEED_PROJECT_ID}.iam.gserviceaccount.com"
```

Authenticate as the break-glass admin:

```sh
gcloud auth login "$ADMIN_EMAIL"
gcloud config set account "$ADMIN_EMAIL"
```

## 1. Billing account

Console-only. Skip creation if a billing account you control already exists —
reuse it and record its ID.

1. Open <https://console.cloud.google.com/billing> as `$ADMIN_EMAIL`.
2. **Create account** → name it `flightdeck-billing` → country/currency → attach a
   payment method → **Submit**.
3. Confirm `$ADMIN_EMAIL` has the **Billing Account Administrator** role on it
   (Billing → Account management → Permissions).

Capture the billing account ID for the rest of the run:

```sh
gcloud billing accounts list
export BILLING_ACCOUNT_ID="XXXXXX-XXXXXX-XXXXXX"   # from the output above
```

**Verify:** `gcloud billing accounts describe "$BILLING_ACCOUNT_ID"` shows
`open: true`.

## 2. Seed project

```sh
# If the identity belongs to a GCP organization, create the project under it;
# otherwise create it with no parent.
gcloud organizations list   # note the org ID, if any

# With an organization:
gcloud projects create "$SEED_PROJECT_ID" --organization=ORG_ID
# Without one:
gcloud projects create "$SEED_PROJECT_ID"

gcloud billing projects link "$SEED_PROJECT_ID" --billing-account="$BILLING_ACCOUNT_ID"
gcloud config set project "$SEED_PROJECT_ID"
```

**Verify:**

```sh
gcloud projects describe "$SEED_PROJECT_ID" --format="value(lifecycleState)"   # ACTIVE
gcloud billing projects describe "$SEED_PROJECT_ID" --format="value(billingEnabled)"  # True
```

## 3. Enable APIs on the seed project

Everything the Terraform spine (issue #5) needs to authenticate (WIF), manage IAM,
create projects, and read/write state:

```sh
gcloud services enable \
  cloudresourcemanager.googleapis.com \
  cloudbilling.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  sts.googleapis.com \
  serviceusage.googleapis.com \
  storage.googleapis.com \
  --project="$SEED_PROJECT_ID"
```

**Verify:** `gcloud services list --enabled --project="$SEED_PROJECT_ID"` lists all
seven.

## 4. Databricks account via GCP Marketplace

Console-only. This creates the **pay-as-you-go, Premium tier** Databricks account
(Premium is the only tier offered on GCP — Standard was sunset in October 2025).

1. Open <https://console.cloud.google.com/marketplace> as `$ADMIN_EMAIL`, with
   project `$SEED_PROJECT_ID` selected in the project picker.
2. Search **Databricks** → open the listing published by **Databricks, Inc.**
   (the pay-as-you-go SaaS listing, not a VM image).
3. **While on the listing, verify pricing** — record in the
   [execution record](#execution-record) the per-DBU rates shown for each compute
   type. Expected ballpark (2026): roughly $0.07–0.10/DBU (model serving) up to
   ~$0.70/DBU (serverless SQL), with jobs compute near the bottom and all-purpose
   in the middle. If the listed rates differ materially, note them — this is
   build-notes material.
4. **Subscribe** → select billing account `$BILLING_ACCOUNT_ID` → accept the terms
   → confirm. There is no upfront charge; billing is usage-based via GCP.
5. On the post-subscribe page, click **Manage on provider** (or **Sign up with
   Databricks**). You are redirected to the Databricks account console at
   <https://accounts.gcp.databricks.com>.
6. Sign in with Google as `$ADMIN_EMAIL` and complete account creation.

**Verify:** in GCP Console → Marketplace → **Your orders** the Databricks
subscription shows as active, and <https://accounts.gcp.databricks.com> logs in.

## 5. First admin and account ID

1. In <https://accounts.gcp.databricks.com>, confirm `$ADMIN_EMAIL` appears under
   **User management** with the **Account admin** role (the Marketplace subscriber
   becomes the first account admin automatically).
2. Copy the **Account ID** from the profile menu (top-right) and record it in the
   execution record. Terraform's `databricks` provider needs it.

Do not create additional human admins here — all further identities (groups,
service principals) are Terraform-managed (issues #6–#7). `$ADMIN_EMAIL` is the
break-glass admin and stays outside Terraform.

## 6. Terraform runner service account

The single identity Terraform acts as. **No keys are ever created for it** —
CI authenticates via Workload Identity Federation and humans via impersonation
(both wired up in issue #5).

```sh
gcloud iam service-accounts create terraform-runner \
  --project="$SEED_PROJECT_ID" \
  --display-name="Terraform runner (account + workspace roots)"
```

Grant it what the `account` state root needs:

```sh
# Manage the seed project's resources and IAM (bucket IAM handover, WIF pool, read-only SA)
gcloud projects add-iam-policy-binding "$SEED_PROJECT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/editor"
gcloud projects add-iam-policy-binding "$SEED_PROJECT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/resourcemanager.projectIamAdmin"
gcloud projects add-iam-policy-binding "$SEED_PROJECT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/storage.admin"

# Create the flightdeck-platform project (issue #5) and attach billing to it
gcloud billing accounts add-iam-policy-binding "$BILLING_ACCOUNT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/billing.user"

# If the seed project lives under an organization (step 2), project creation
# happens at the org level:
gcloud organizations add-iam-policy-binding ORG_ID \
  --member="serviceAccount:$TF_SA" --role="roles/resourcemanager.projectCreator"

# Stand up and manage the Terraform spine (issue #5): the WIF pool/provider,
# the read-only planner SA, and SA-level IAM policies
gcloud projects add-iam-policy-binding "$SEED_PROJECT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/iam.workloadIdentityPoolAdmin"
gcloud projects add-iam-policy-binding "$SEED_PROJECT_ID" \
  --member="serviceAccount:$TF_SA" --role="roles/iam.serviceAccountAdmin"

# Let the break-glass admin impersonate the runner until WIF exists (removed by Terraform later)
gcloud iam service-accounts add-iam-policy-binding "$TF_SA" \
  --project="$SEED_PROJECT_ID" \
  --member="user:$ADMIN_EMAIL" --role="roles/iam.serviceAccountTokenCreator"
```

**Verify:**

```sh
gcloud iam service-accounts describe "$TF_SA" --project="$SEED_PROJECT_ID"
gcloud iam service-accounts keys list --iam-account="$TF_SA" --project="$SEED_PROJECT_ID"
# keys list must show ONLY the Google-managed system key — no user-managed keys, ever
```

## 7. Terraform state bucket

Versioned, locked, private. The GCS backend does state locking natively (no lock
table or extra config), and object versioning is the corruption/rollback story.

```sh
gcloud storage buckets create "gs://$STATE_BUCKET" \
  --project="$SEED_PROJECT_ID" \
  --location="$REGION" \
  --uniform-bucket-level-access \
  --public-access-prevention

gcloud storage buckets update "gs://$STATE_BUCKET" --versioning
```

Restrict IAM: the runner SA is the only principal granted directly on the bucket.
(The break-glass admin retains access through project ownership — that is the
break-glass path, not a working path. The CI identity arrives in issue #5 via WIF
impersonation of the runner SA, so no extra bucket grant is needed for it.)

```sh
gcloud storage buckets add-iam-policy-binding "gs://$STATE_BUCKET" \
  --member="serviceAccount:$TF_SA" --role="roles/storage.objectAdmin"
```

The bucket hosts **two state roots** (issue #5 configures the backends):

- `gs://$STATE_BUCKET/account/` — GCP projects, metastore, workspace
- `gs://$STATE_BUCKET/workspace/` — catalogs, grants, service principals, policies

**Verify:**

```sh
gcloud storage buckets describe "gs://$STATE_BUCKET" \
  --format="yaml(versioning_enabled,uniform_bucket_level_access,public_access_prevention)"
# versioning_enabled: true, uniform_bucket_level_access: true, public_access_prevention: enforced
```

## 8. Layer-1 done checklist

All must hold before starting issue #5:

- [ ] `gcloud billing accounts describe "$BILLING_ACCOUNT_ID"` → `open: true`
- [ ] Seed project ACTIVE with billing enabled (step 2 verify)
- [ ] Seven APIs enabled (step 3 verify)
- [ ] Databricks Marketplace subscription active; account console logs in
- [ ] `$ADMIN_EMAIL` is Databricks account admin; account ID recorded below
- [ ] Runner SA exists with zero user-managed keys
- [ ] State bucket versioned, uniform-access, public-access-prevented, runner SA
      granted `objectAdmin`
- [ ] Execution record below filled in

## 9. Databricks account: register the Terraform identities

**Timing exception:** this step runs *after* the Terraform spine is live (issue
#5 — it creates the planner SA), and **before merging issue #6** (workspace +
metastore). It is manual for a chicken-and-egg reason: Terraform cannot register
its own identity in the Databricks account it is about to manage.

1. Open <https://accounts.gcp.databricks.com> as `$ADMIN_EMAIL` → **User
   management** → **Users** tab → **Add user** → enter the runner SA's email
   (`terraform-runner@$SEED_PROJECT_ID.iam.gserviceaccount.com`). On GCP,
   Databricks trusts Google identities directly, so a service account is
   registered like a user. **Not the Service principals tab** — an entry
   created there is a Databricks-managed principal with its own application
   ID and no link to the Google SA; Terraform then fails with a misleading
   `Invalid Request` (403) on every account API call.
2. Open the new user → **Roles** → enable **Account admin**.
3. Repeat 1–2 for the planner
   (`terraform-planner@$SEED_PROJECT_ID.iam.gserviceaccount.com`). Databricks
   has no read-only account role, so the planner must also be account admin for
   PR plans to refresh Databricks state — the planner is read-only on GCP but
   not in the Databricks control plane. Documented wart, accepted; build-notes
   material for the governance article.
4. Make the account ID (step 5) available to Terraform — it is deliberately not
   committed (public repo):

   ```sh
   gh secret set DATABRICKS_ACCOUNT_ID --repo bijilsubhash/flightdeck
   # locally: uncomment and fill DATABRICKS_ACCOUNT_ID in .env
   ```

**Verify:** both SA emails appear in the account console with the account admin
role, and `gh secret list --repo bijilsubhash/flightdeck` shows
`DATABRICKS_ACCOUNT_ID`.

## Handover to Terraform (layer 2)

Once the Terraform spine is live (issue #5), the following bootstrap-created
resources are `terraform import`ed and managed as code — manual edits to them stop
here: the seed project (and its API enablements), the runner SA and all its IAM
grants, the state bucket and its IAM. The spine already manages the SA-level
impersonation policies; the remaining imports are tracked in issue #18. From
that point, "if destroy+apply can't recreate it, it doesn't exist" applies to
everything outside the never-Terraform list.

## Never-Terraform list (layer 3)

These are permanently manual. Terraform must never manage, import, or depend on
mutating them:

1. **The billing account** — destroying it is destroying the wallet; it predates
   and outlives every project.
2. **The Databricks Marketplace subscription** — the commercial agreement between
   the billing account and Databricks. Workspaces (Terraform-managed) live under
   the account it creates, but the subscription itself is ClickOps-only.
3. **The break-glass admin** (`$ADMIN_EMAIL` as GCP project owner and
   Databricks account admin) — the identity used to recover when Terraform, WIF,
   or CI is broken. If Terraform managed it, a bad apply could lock every door
   at once.

## Execution record

Filled in when this document is executed. Build-notes material.

| Item | Value | Date |
| --- | --- | --- |
| Billing account ID | _pending_ | |
| Seed project ID (actual) | _pending_ | |
| Databricks account ID | _pending_ | |
| Marketplace tier confirmed | _pending_ (expect: Premium, pay-as-you-go, only tier offered) | |
| Observed DBU rates (per compute type) | _pending_ | |
| Deviations from this doc | _pending_ | |
