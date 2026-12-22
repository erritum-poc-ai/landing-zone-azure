# ADR-0005: Self-service workload onboarding

**Status:** Proposed  
**Date:** 2026-12-22

## Context

Onboarding a new application repository to a cloud landing zone becomes slow and
fragile when every environment requires a new subscription, bespoke RBAC role
definitions, multiple sequential control-plane PRs, manual copying of Terraform
outputs into GitHub variables, or static HCP API tokens in application CI.

The archived `landing-zone-aws` pilot surfaced two specific lessons that this
Azure landing zone should design out from day one:

1. **Onboarding friction:** Requiring dedicated account vending, a bespoke IAM
   policy JSON round-trip, and separate manual allowlist edits for backups,
   notifications, and monitoring turned a single `dev` onboarding into ~10
   sequential steps across multiple workspaces.
2. **Credential boundary leak:** Placing an apply-capable HCP Terraform API
   token inside an application repository's PR plan workflow undermined later
   GitHub Environment approval gates.

## Decision

Adopt a **control-plane / workload-plane split** with **token-free,
archetype-based self-service onboarding**:

1. **Single control-plane intake in `landing-zone-azure`:**
   - Application teams submit one structured intake request (using
     `.github/ISSUE_TEMPLATE/onboard-workload.yml` for public repos, or the
     private operations journal for private repos) and run
     `scripts/onboard_workload.py` to generate a validated onboarding bundle
     plus the `registry/repos.yaml` update.
   - `landing-zone-azure` remains strictly owner-reviewed with manual HCP
     applies (`auto-apply: false`, per [ADR-0001](0001-hcp-terraform-and-oidc-execution.md)).
     Application repositories never self-grant subscriptions, RBAC, Azure Policy
     exemptions, or shared Cloudflare DNS/Access records.
2. **Subscription isolation by environment and sensitivity:**
   - **`public` and `internal` `dev` (and `sandbox`) workloads** use a **shared
     non-production landing-zone subscription** with one dedicated resource
     group per `<repo>-<env>`, RG-scoped RBAC, mandatory tags, and `cost-centre`
     attribution. This removes manual Azure subscription-creation bottlenecks
     from routine `dev` onboarding.
   - **`prod` environments and any `confidential`/`restricted` workload** always
     use a **dedicated Azure subscription** with isolated state and separate
     approval.
3. **Pre-approved workload archetypes (no bespoke RBAC round-trips):**
   - App teams select one archetype at intake: `spa-static`, `api-container`,
     `scheduled-job`, or `worker-with-db`.
   - Each archetype maps to a versioned, least-privilege RG-scoped RBAC profile
     and surfaces known policy watchouts (for example, `lz-audit-location` for
     global/non-`australiaeast` services and SQLite-WAL restrictions on network
     shares) up front at intake rather than failing mid-apply.
4. **Token-free Terraform execution for application repositories:**
   - Each onboarded `<repo>-<env>` HCP Terraform workspace uses **native GitHub
     VCS integration** (scoped to the app repo's `infra/` directory) and
     separate Entra ID OIDC identities (`run_phase:plan` and `run_phase:apply`).
   - Application teams receive scoped HCP team access to approve/apply *their
     own* `dev`/`staging` workspace without storing any HCP API token in GitHub
     Actions secrets. `prod` and all `landing-zone-azure` workspaces retain
     explicit approval gates (`auto-apply: false`).
5. **Keyless artifact deploys with dynamic discovery:**
   - Application CI deploys build artifacts using **GitHub Actions → Azure
     Entra OIDC** pinned to the exact repository, branch, and GitHub
     Environment, with deploy-only permissions on the app's resource group.
   - Runtime deployment targets are discovered from Azure tags, Key Vault, or
     App Configuration rather than manually copied from Terraform outputs into
     GitHub variables.
6. **External integrations declared once at intake:**
   - Workloads declare external dependencies (`cloudflare`, `resend`, `neon`,
     `external-api`, `github-app`) at intake so Key Vault secret slots,
     egress allowlists, and shared Cloudflare DNS/Access ownership are handled
     once instead of discovered during rollout.
7. **Automatic operational enrollment:**
   - Onboarding a workspace includes enrolling it in central Log Analytics
     diagnostics (`log-lz-pilot-aue`), budget alerts, and `state-backup`
     coverage from a single source rather than hand-maintained lists across
     multiple roots.

## Alternatives considered

- **Dedicated subscription for every `dev` repo:** Maximizes isolation but
  creates manual Azure subscription-creation bottlenecks and extra per-app
  management overhead at small portfolio scale. Reserved for `prod` and
  `confidential`/`restricted` workloads.
- **GitHub Actions driving HCP API runs with a Team token:** Improves
  same-pipeline traceback, but requires rotating bearer tokens and keeping an
  apply-capable credential out of PR jobs. Revisit only if a token-free HCP
  workflow federation path is verified end-to-end.
- **Putting application Terraform inside `landing-zone-azure`:** Couples app
  releases to platform reviews and turns platform owners into a bottleneck.

## Consequences

- **Positive:** Onboarding a standard `dev` app drops to one scaffolded
  control-plane PR + one app-repo PR with zero static cloud keys and zero HCP
  tokens in app CI. App teams iterate independently inside RG-scoped guardrails.
- **Negative:** Shared non-prod `dev` relies on RG-scoped RBAC, Azure Policy,
  and resource prefixes rather than a hard subscription boundary for quotas.
- **Reversibility:** Any workload can graduate from the shared non-prod
  subscription to a dedicated subscription by updating its private inventory
  binding, Entra OIDC role scope, and HCP workspace variables with no change to
  the onboarding contract.
