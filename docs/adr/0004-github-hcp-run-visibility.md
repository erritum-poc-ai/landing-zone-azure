# ADR-0004: GitHub and HCP Terraform run visibility

**Status:** Proposed  
**Date:** 2026-12-21

## Context

GitHub Actions currently runs offline checks (`fmt`, `validate`, mocked `test`)
while HCP Terraform runs remote plans and applies. Without an explicit link
between GitHub and HCP Terraform, reviewers and operators have to manually
correlate merged commits with HCP run IDs and apply outcomes.

Because this repository is **public**, any visibility mechanism must prevent
leaking subscription or tenant IDs, raw Terraform plan output, state contents,
signed URLs, or cloud/HCP credentials into public PR comments, public commit
checks, or public GitHub Actions logs.

## Decision

Link GitHub commits and HCP Terraform runs in two layers while keeping all
sensitive run data behind authenticated boundaries:

1. **Primary linkage (public commit status, authenticated details):** Connect
   each Phase 1 HCP Terraform workspace (`governance`, `management`,
   `workload-smoke`) to the repository using the HCP Terraform GitHub App
   scoped to the `main` branch, with `auto-apply: false` and speculative PR
   plans disabled for untrusted/fork PRs. HCP Terraform publishes native GitHub
   commit status checks (`pending` / `success` / `error`) directly onto the
   merged commit SHA, linking to the authenticated HCP Terraform run URL.
2. **Audit & summary linkage (private visibility):** Route HCP Terraform run
   lifecycle notifications (`planned`, `needs_attention`, `applied`, `errored`)
   to a private operational destination (such as a private operations log
   repository or private notification channel) recording only commit SHA,
   workspace name, run ID, status, and resource change counts (`+add / ~change
   / -destroy`).
3. **Strict public-repo boundary:** Do not post raw `terraform plan` or
   `terraform apply` output to public PR comments or public GitHub Actions logs,
   and do not store Azure credentials or HCP apply-capable tokens in this
   repository's GitHub Actions secrets.

## Alternatives considered

- **Deferred: GitHub Actions calling the HCP Terraform API on `push` to `main`:** A
  workflow triggered only on `main` could use a plan-only HCP API token to
  queue saved plans and publish a GitHub Deployment or job summary with
  sanitized resource counts. This remains a viable optional extension if GitHub
  Environments / Deployments tracking is desired later, provided the token is
  plan-only, never exposed to PRs, and logs never print raw plan JSON.
- **Running `terraform plan` / `apply` directly in GitHub Actions:** Rejected
  under [ADR-0001](0001-hcp-terraform-and-oidc-execution.md) to keep one
  execution runner (HCP Terraform) and avoid a second Azure OIDC trust path.

## Consequences

- **Positive:** Every merged commit on `main` shows live HCP Terraform plan and
  apply status directly in GitHub with one-click navigation to the authenticated
  HCP run, while keeping zero cloud or HCP tokens in the public repo.
- **Negative:** External/unauthenticated viewers cannot see plan details (by
  design), and pre-merge PRs show offline CI checks only unless trusted-branch
  speculative plans are later enabled under explicit security review.
- **Reversibility:** Native HCP VCS status checks and private webhooks can be
  enabled or disconnected per workspace without changing Terraform state or
  Azure OIDC bindings.
