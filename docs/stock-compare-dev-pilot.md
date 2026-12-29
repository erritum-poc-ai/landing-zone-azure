# Pilot plan: `stock-compare` (`dev`) on Azure landing zone

**Status:** Deployed to `dev` on 2026-12-23. The sections after *Manual platform
steps* record the original plan; where they differ, the deployed design is in the
app repository's `infra/dev/`. In particular, the web app sits behind Microsoft
sign-in and the API has no public ingress.
Tracking [#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34).

## Manual platform steps

A platform owner does these outside the workload's Terraform, so that its apply
identity needs no role-assignment or directory rights. Record each change in the
private operations journal.

1. **Apply identity:** a custom role on `rg-stock-compare-dev-aue` covering
   Container Apps and environments, user-assigned identities and Key Vault vault
   management. No `Contributor`, role assignment or secret data access.
2. **Plan identity:** `Reader` on the group, plus a custom role with only
   `Microsoft.App/containerApps/listSecrets/action` (needed to refresh state).
3. **First environment build or rebuild only:** temporarily grant the apply
   identity `workspaces/read` and `sharedKeys/action` on the workload-only
   `log-lz-pilot-aue`, then remove it. Do not grant access to
   `log-lz-pilot-platform-aue`.
4. **Key Vault:** assign `Key Vault Secrets User` on the vault to the app's
   managed identity. Grant a person `Key Vault Secrets Officer` only while
   writing a secret.
5. **Sign-in app:** single tenant, no client secret, ID-token issuance on,
   redirect URI `/.auth/login/aad/callback` on the web host, assignment required,
   named users assigned, consent for `openid profile email`. Enable
   authentication on the web app before it can reach the API.

## Known gaps, accepted for this owner-only dev pilot

- API outbound traffic is not restricted to the two data providers; doing so
  needs a virtual network and a paid egress filter.
- The Tiingo request budget is counted in memory, so a restart resets it. The
  provider still enforces its own limits.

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
| Logs | Diagnostics → workload-only `log-lz-pilot-aue` | Keep the isolated `0.5 GB/day` daily cap; redact tokens/headers; platform and backup telemetry use `log-lz-pilot-platform-aue` |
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
   access on the workload-only Log Analytics workspace before creating diagnostic
   settings (see [permission-regressions.md](permission-regressions.md)).
3. Create `rg-stock-compare-dev-aue`, Entra OIDC `plan`/`apply` identities, and
   the `stock-compare-dev` HCP workspace (`auto-apply: false`, enrolled in
   `state-backup`).
4. Scaffold `stock-compare`'s `.landing-zone.json` and `infra/dev/` via
   `scripts/onboard_workload.py`, connect HCP native VCS, and review/approve
   the first saved plan.
5. Verify health endpoint, diagnostics in `log-lz-pilot-aue`, budget filter,
   Key Vault access, and absence of workload diagnostics in
   `log-lz-pilot-platform-aue`; only then promote `stock-compare` `dev` from
   `planned` to `validated`/`live` in `registry/repos.yaml`.
