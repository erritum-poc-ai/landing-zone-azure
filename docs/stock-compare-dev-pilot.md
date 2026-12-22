# Pilot plan: `stock-compare` (`dev`) on Azure landing zone

**Status:** Planned (no live Azure, Entra, HCP, or Cloudflare changes authorized).
Tracking [#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34).

## Accepted pilot decisions (2026-12-22)

1. **Tagging:** Adopt the 7-tag standard from [ADR-0006](adr/0006-governance-policy-and-finops.md)
   (`owner`, `environment`, `cost-centre`, `data-classification`, plus `org`,
   `repo`, `managed-by`), rolled out in `Audit` / `DoNotEnforce` before `Deny`.
2. **Subscription & RG:** Reuse the existing `lz-pilot` non-production
   subscription with a dedicated resource group `rg-stock-compare-dev-aue`
   (shared non-prod model). Dedicated subscriptions remain mandatory for `prod`
   and `confidential`/`restricted` workloads.
3. **Policy scope:** Keep existing `lz-pilot` policies in place for this pilot.
   Elevate shared baseline policies to `lz-landing-zones` before placing any
   dedicated subscription directly under `lz-landing-zones`.
4. **Region & compute:** Host both the stateless Hono API and web build on
   **Azure Container Apps** (consumption, scale-to-zero) in **`australiaeast`**
   so the pilot stays 100% inside `australiaeast` with zero `lz-audit-location`
   exemptions. Revisit Azure Static Web Apps only if a separate exception is
   approved later.
5. **Approval & execution:** Preserve [ADR-0001](adr/0001-hcp-terraform-and-oidc-execution.md)
   — HCP Terraform native GitHub VCS integration (scoped to `infra/dev/` in
   `stock-compare`), separate Entra ID OIDC `plan`/`apply` identities,
   `auto-apply: false`, and manual owner approval of every exact plan. Zero HCP
   API tokens in app GitHub Actions secrets.
6. **Edge & DNS:** Use the default Azure Container Apps HTTPS FQDN for the
   pilot (no live Cloudflare cutover needed). Add custom DNS via
   `terraform/cloudflare-apps/` only in a later approved step.
7. **Private inventory:** Record real subscription/tenant IDs, workspace IDs,
   and operational history in the private operations journal until portfolio
   scale justifies a separate private inventory repository.

## Proposed Azure resources (`rg-stock-compare-dev-aue`)

| Component | Azure service | Security & FinOps posture |
| --- | --- | --- |
| API & web | Azure Container Apps (consumption) | Scale-to-zero (`minReplicas = 0`), HTTPS-only ingress, `australiaeast` |
| Secrets | Azure Key Vault (RBAC) | Stores `TIINGO_API_TOKEN` only; purge protection & soft delete enabled; read via Managed Identity |
| Identity | User-assigned Managed Identity | `Key Vault Secrets User` scoped to the `TIINGO_API_TOKEN` secret only |
| Logs | Diagnostics → `log-lz-pilot-aue` | Keep existing `0.5 GB/day` daily cap; redact tokens/headers |
| Cost alert | Monthly budget filtered on `cost-centre = cc-stock-compare` | `50% / 80% / 100%` actual + `100%` forecasted email alerts (alerts do not stop spend) |
| External egress | Outbound HTTPS (443) only | `api.tiingo.com` (Starter ToS: in-memory only, no persistence) & `data-api.ecb.europa.eu` |

## Federation subjects (placeholders — configure privately in HCP)

- **Plan (`Reader` on `rg-stock-compare-dev-aue`):**
  `organization:<HCP_ORG>:project:<HCP_PROJECT>:workspace:stock-compare-dev:run_phase:plan`
- **Apply (RG-scoped write role for Container Apps, Key Vault, Managed Identity, diagnostics):**
  `organization:<HCP_ORG>:project:<HCP_PROJECT>:workspace:stock-compare-dev:run_phase:apply`
- **Artifact deploy (if later enabled via GitHub Actions OIDC):**
  Verify GitHub Environment `dev` deployment-branch restrictions and approvals
  before creating the federated credential — an environment subject alone does
  not encode a branch.

## Private inputs required before live bootstrap

Supply these **only** in HCP Terraform, Azure Key Vault, or the private
operations journal (never in chat or this public repository):

- Target Azure `subscription_id` and Entra `tenant_id`
- Monthly budget alert amount, currency, and alert email address(es)
- `TIINGO_API_TOKEN` (stored directly in Azure Key Vault if enabling live
  Tiingo calls; omit if starting with synthetic/health checks only)

## Execution sequence (each live step separately approved)

1. Pre-record the bootstrap plan in the private operations journal.
2. Verify resource provider registrations (`Microsoft.App`,
   `Microsoft.OperationalInsights`, `Microsoft.KeyVault`,
   `Microsoft.ManagedIdentity`, `Microsoft.Insights`) and check effective
   access on the central Log Analytics workspace before creating diagnostic
   settings (see [permission-regressions.md](permission-regressions.md)).
3. Create `rg-stock-compare-dev-aue`, Entra OIDC `plan`/`apply` identities, and
   the `stock-compare-dev` HCP workspace (`auto-apply: false`, enrolled in
   `state-backup`).
4. Scaffold `stock-compare`'s `.landing-zone.json` and `infra/dev/` via
   `scripts/onboard_workload.py`, connect HCP native VCS, and review/approve
   the first saved plan.
5. Verify health endpoint, diagnostics in `log-lz-pilot-aue`, budget filter,
   and Key Vault access; only then promote `stock-compare` `dev` from `planned`
   to `validated`/`live` in `registry/repos.yaml`.
