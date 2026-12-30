# ADR-0001: HCP Terraform remote execution and Entra OIDC

**Status:** Accepted  
**Date:** 2026-12-21

## Context

The landing zone needs a repeatable Terraform execution path with strong
isolation between code review, speculative/saved planning, and live Azure
changes, without storing static cloud credentials in GitHub or HCP Terraform.

## Decision

1. Use **HCP Terraform** as the sole remote state and Terraform execution runner
   for Azure deployments, organized under the `azure-pilot` project with one
   workspace per architecture layer (`governance`, `management`,
   `workload-smoke`).
2. Keep `auto-apply` and automatic speculative PR plans disabled on all
   credentialed workspaces. Every live apply requires explicit owner approval of
   a reviewed, saved plan tied to a merged `main` commit.
3. Authenticate HCP Terraform to Azure using **Microsoft Entra workload identity
   federation (OIDC)** with separate single-tenant applications and service
   principals for `run_phase:plan` (read-only) and `run_phase:apply` (narrowly
   scoped write) per workspace.
4. Use **GitHub Actions** for [source and security checks](../security-testing.md)
   and scheduled finding triage, with no Azure or HCP credentials.

5. Application-controlled code never starts a credentialed plan on push.
   Require platform review of the immutable bundle and its dependencies
   before API upload. Keep plan identities free of secret retrieval.

## Consequences

- **Positive:** Eliminates long-lived client secrets, enforces least-privilege
  separation between plan and apply, and prevents untrusted PRs from accessing
  cloud identities.
- **Negative:** Requires one-time Entra app registration and federated
  credential setup per workspace and manual approval for every apply.
- **Reversibility:** Workspaces can later adopt VCS-triggered plans on `main`
  (still with `auto-apply: false`) and native GitHub commit status reporting
  without changing the OIDC trust model (see
  [ADR-0004](0004-github-hcp-run-visibility.md)).
