# ADR-0006: Governance policy scope, tagging standard, and FinOps

**Status:** Accepted (design direction only; no live changes authorized)
**Date:** 2026-12-22

## Context

Phase 1 established four `Deny` policies on **Initial non-production** (`lz-audit-location`,
`lz-audit-resource-tags`, `lz-audit-rg-tags`, `lz-audit-storage-public`), four
mandatory tags (`owner`, `environment`, `cost-centre`, `data-classification`),
and subscription-level monthly budget alerts in `management` and `state-backup`.

Moving beyond a single initial subscription to onboard multiple repositories
(see [#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34) and
proposed [ADR-0005](0005-self-service-workload-onboarding.md)) exposes four
gaps:

1. **Dedicated-subscription guardrail gap:** Current policies are assigned only
   at **Initial non-production** (`terraform/governance/policy.tf`). A dedicated subscription
   placed directly under `lz-landing-zones` does not inherit them.
2. **Incomplete attribution tags:** Four tags cannot reliably distinguish
   resources by repository or management tool during live Azure Resource Graph
   reconciliation or shared-subscription cost reviews.
3. **Rigid location exceptions:** `lz-audit-location` permits `global` only for
   `Microsoft.Insights/diagnosticSettings` and `Microsoft.Consumption/budgets`.
   Common web/email services (Static Web Apps, Front Door, Azure Communication
   Services Email) do not deploy exclusively in `australiaeast`.
4. **Portfolio FinOps:** Subscription-only budgets do not attribute spend
   between apps sharing a non-production subscription, and Azure budget alerts
   notify without stopping spend.

## Proposed decisions

### 1. Expand mandatory tags from 4 to 7 (Audit-first rollout)

Retain the four existing tags and add three cross-cloud keys (matching the
standard documented in archived `landing-zone-aws`):

| Tag | Required value pattern | Purpose |
| --- | --- | --- |
| `owner` | Team handle (avoid personal email addresses in public repos) | Incident & budget accountability |
| `environment` | `dev`, `staging`, `prod`, or `sandbox` for new workloads | Lifecycle & policy scoping |
| `cost-centre` | Non-sensitive code (e.g., `cc-<repo>`) | FinOps attribution & filtered budgets |
| `data-classification` | `public`, `internal`, `confidential`, `restricted` | Isolation & handling tier |
| `org` *(new)* | `erritum-poc-ai` | Cross-org billing & inventory consistency |
| `repo` *(new)* | GitHub repo slug (matches `registry/repos.yaml`) | Exact Resource Graph ↔ registry reconciliation |
| `managed-by` *(new)* | `terraform` (or approved exception) | Separates IaC from manual/break-glass resources |

Existing deployments retain their original environment value until the
[separate label migration](../legacy-name-migration.md#b-cost-centres-labels-and-budget)
is reviewed. See [ADR-0007](0007-azure-platform-naming.md) for naming and
compatibility requirements.

- **Rollout:** Per [ADR-0003](0003-policy-audit-then-deny-rollout.md), introduce
  the three new tag policies in `Audit` / `DoNotEnforce` mode first, update
  existing roots and verify compliance, then promote to `Deny` in a separate
  reviewed PR and owner-approved HCP apply.
- **No standing `modify` remediation identity yet:** Enforce explicit tags in
  Terraform rather than granting an Azure Policy managed identity write access
  to auto-inherit tags across resource groups.

### 2. Align management-group policy scope with subscription placement

Keep policies off `Tenant Root Group`, and align policy scope with the actual
hierarchy before onboarding dedicated subscriptions:

- **`lz-landing-zones` (all workload subscriptions):** Baseline `Deny` policies
  for allowed regions, required tags, and private-by-default Storage Accounts.
- **Child groups under `lz-landing-zones`:** Keep **Initial non-production** for the existing
  subscription; add `lz-nonprod` (if a shared non-prod subscription is approved) and
  `lz-prod` (dedicated production subscriptions) for environment-specific
  guardrails such as SKU limits or stricter retention.
- **`lz-platform`:** Platform subscriptions (such as `state-backup`) receive
  platform-reviewed policies rather than workload-specific restrictions.

Before moving any assignment up to `lz-landing-zones`, complete the read-only
preflight from [subscription-placement.md](../subscription-placement.md)
and roll out any new scope in `Audit` / `DoNotEnforce` first.

### 3. Narrow, explicit exceptions for `global` and non-`australiaeast` services

Never open broad multi-region permissions to unblock a single service. When an
approved workload requires a service whose ARM control plane is `global` or
outside `australiaeast`:

- **Preferred for recurring types:** Add the exact resource type to the
  allowlist in `lz-audit-location` (and require Australia data residency where
  the resource supports it), starting in `Audit` mode. Candidate types to
  evaluate only when needed by a workload:
  - `Microsoft.Web/staticSites` (Azure Static Web Apps control plane; uses a
    supported region such as `eastasia`, not `australiaeast` or `global`)
  - `Microsoft.Cdn/profiles` (Azure Front Door, `global`)
  - `Microsoft.Communication/emailServices` (ACS Email, `global` ARM location
    with Australia data location)
- **Preferred for one-offs:** Create a time-bounded Azure Policy exemption
  recording scope, owner, rationale, compensating control, and expiry date.

### 4. FinOps: layered budgets, cost attribution, and spend guardrails

Azure Consumption budgets **alert only — they do not stop spending**. Combine
monitoring with preventive cost design:

1. **Layered budgets:**
   - **Subscription-level budget** on every subscription (platform, shared
     non-prod, and every dedicated `prod` subscription), keeping the existing
     `50% / 80% / 100%` actual and `100%` forecasted alert thresholds.
   - **Workload-scoped or tag-filtered budgets** inside any shared non-prod
     subscription (filtered by `cost-centre` or `repo`, or scoped to
     `rg-<repo>-<env>-aue`) so one workload's spike cannot hide inside another's
     headroom.
   - **Private configuration:** Store budget amounts, currency, billing owner,
     and recipient emails only in HCP Terraform / private inventory — never in
     this public repository.
2. **Anomaly alerting:** Evaluate enabling Azure Cost Management scheduled
   anomaly alerts per subscription (private email recipients) once supported
   on the active billing offer, to catch sudden spikes before monthly
   thresholds fire.
3. **Preventive cost posture:**
   - Keep **Log Analytics daily caps** enabled (currently independent
     `0.5 GB/day` caps on workload `workload_log_analytics_workspace_id` and protected platform
     `platform_log_analytics_workspace_id`) and review retention beyond the included 31
     days.
     (Azure Activity Log ingestion is free.)
   - Default to **scale-to-zero / consumption SKUs** (Container Apps
     consumption, Flex Consumption Functions, Static Web Apps) for non-prod.
   - Keep always-on paid infrastructure (VMs, NAT Gateways, Azure Firewall,
     VPN/ExpressRoute) off unless approved with a written cost estimate.
   - Consider an **Audit-first SKU guardrail** in `lz-nonprod` (flagging
     high-cost VM families or Premium storage SKUs) once non-prod compute is
     deployed.
4. **Total-cost check on external SaaS:** Before migrating free-tier external
   services (for example, Neon Postgres Free or Resend Free) onto paid Azure
   equivalents (such as Azure Database for PostgreSQL Flexible Server), record
   the monthly cost delta and confirm whether Private Link, Entra RBAC, or SLA
   requirements justify the spend.
5. **Monthly review & offboarding hygiene:**
   - Review actual vs. forecasted spend, untagged resources, and active policy
     exemptions monthly.
   - During offboarding ([operations-runbook.md](../operations-runbook.md)),
     remove unused resources, disks, snapshots, and idle reservations after
     retention/immutability checks.

## Alternatives considered

| Decision area | Alternative | Why not selected as default |
| --- | --- | --- |
| Tags | Keep 4 baseline tags | Cannot join live Azure resources to `registry/repos.yaml` by `repo` or isolate IaC vs. manual resources (`managed-by`). |
| Tag inheritance | Policy `modify` effect | Requires a standing managed identity with write permissions across resource groups; explicit Terraform tags keep RBAC narrower. |
| Location exceptions | Allow multiple regions broadly | Weakens Australian data-residency guardrails unnecessarily. |
| Budgets | Subscription-level only | Masks per-app cost spikes inside a shared non-production subscription. |

## Consequences and next gates

- **No live changes authorized:** This ADR is proposed only; existing **Initial non-production**
  policies, budgets, and subscription placements remain unchanged.
- **Follow-up PRs after owner confirmation:**
  1. Add `org`, `repo`, and `managed-by` tags to Terraform roots and deploy
     matching `Audit` / `DoNotEnforce` policies before promoting to `Deny`.
  2. Add `lz-nonprod` / `lz-prod` child groups and move shared baseline policy
     assignments to `lz-landing-zones` after a read-only preflight.
  3. Add exact resource-type allowlists to `lz-audit-location` only when a
     reviewed workload requires them.
  4. Add reusable budget configuration (`cost-centre` / `repo` filters) to the
     shared non-prod subscription root when provisioned.
