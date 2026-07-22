# flightdeck

A flight-ops data platform built on Databricks (GCP): airline on-time performance and live aircraft positions, from raw ingest through a governed semantic layer.

This repo holds the platform code — infrastructure, pipelines, and (eventually) apps. PRDs, design docs, spikes, and the roadmap live in the companion thinking repo: [databricks-explore](https://github.com/bijilsubhash/databricks-explore).

## Bootstrap

The one-time manual layer (billing, seed GCP project, Databricks account, Terraform runner SA, state bucket) is documented as executable instructions in [BOOTSTRAP.md](./BOOTSTRAP.md). Everything after that layer is Terraform-managed.

## Infrastructure

Terraform lives in [infra/](./infra/README.md). Apply is CI-only: PRs get a plan comment as the review artifact, and merging to `main` applies via GitHub Actions through Workload Identity Federation — no service-account keys anywhere. Local `terraform plan` runs read-only via an impersonated planner SA.

## Development setup

Requires [uv](https://docs.astral.sh/uv/).

```sh
uv sync                      # create the venv and install dev tools
uv run pre-commit install    # wire up the git hooks
```

## Checks

Lint and format via [ruff](https://docs.astral.sh/ruff/), typecheck via [ty](https://docs.astral.sh/ty/). Pre-commit runs them on every commit; CI runs the same commands on every PR:

```sh
uv run ruff check .
uv run ruff format --check .
uv run ty check
```

## Agent docs

Working conventions for coding agents are in `CLAUDE.md` and `docs/agents/`.
