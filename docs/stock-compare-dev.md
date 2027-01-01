# Deployment plan: `stock-compare` (`dev`) on Azure landing zone

**Status:** Deployed to `dev` on 2026-12-23. The sections after *Manual platform
steps* record the original plan; where they differ, the deployed design is in the
app repository's `infra/dev/`. In particular, the web app sits behind Microsoft
sign-in and the API has no public ingress. The log-isolation migration below is
required before another environment build or rebuild. A platform operator has
created `diag-stock-dev-logs-to-workload-law`; the management root must import
it before taking ownership.
Tracking [#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34).

## Manual platform steps

A platform owner does these outside the workload's Terraform, so that its apply
identity needs no role-assignment or directory rights. Record each change in the
private operations journal.

1. **Apply identity:** a custom role on `rg-stock-compare-dev-aue` covering
   Container Apps and environments, user-assigned identities and Key Vault vault
   management. No `Contributor`, role assignment or secret data access.
2. **Plan identity:** `Reader` only. Deny secret listing. If provider refresh needs secret access, isolate it in an owner-run platform root. Never elevate the application plan identity.
3. **Application logs:** keep the application root in Container Apps
   `azure-monitor` mode with no `log_analytics_workspace_id`. The platform-owned
   `terraform/management` root manages the diagnostic setting on
   `cae-stock-compare-dev-aue` and sends only console and system logs to
   `workload_log_analytics_workspace_id`. Both workload identities must be denied
   `sharedKeys/action` on every shared, platform, backup and audit workspace.
4. **Key Vault:** assign `Key Vault Secrets User` on the vault to the app's
   managed identity. Grant a person `Key Vault Secrets Officer` only while
   writing a secret.
5. **Sign-in app:** single tenant, no client secret, ID-token issuance on,
   redirect URI `/.auth/login/aad/callback` on the web host, assignment required,
   named users assigned, consent for `openid profile email`. Enable
   authentication on the web app before it can reach the API.

## Known gaps, accepted for this owner-only dev trial

- API outbound traffic is not restricted to the two data providers; doing so
  needs a virtual network and a paid egress filter.
- The Tiingo request budget is counted in memory, so a restart resets it. The
  provider still enforces its own limits.

## Accepted deployment decisions (2026-12-22)

1. **Tagging:** Adopt the 7-tag standard from [ADR-0006](adr/0006-governance-policy-and-finops.md)
   (`owner`, `environment`, `cost-centre`, `data-classification`, plus `org`,
   `repo`, `managed-by`), rolled out in `Audit` / `DoNotEnforce` before `Deny`.
2. **Subscription & RG:** Reuse the existing non-production
   subscription with a dedicated resource group `rg-stock-compare-dev-aue`
   (shared non-prod model). Dedicated subscriptions remain mandatory for `prod`
   and `confidential`/`restricted` workloads.
3. **Policy scope:** Keep the initial policies in place for this workload.
   Elevate shared baseline policies to `lz-landing-zones` before placing any
   dedicated subscription directly under `lz-landing-zones`.
4. **Region & compute:** Host both the stateless Hono API and web build on
   **Azure Container Apps** (consumption, scale-to-zero) in **`australiaeast`**
   so the deployment stays 100% inside `australiaeast` with zero `lz-audit-location`
   exemptions. Revisit Azure Static Web Apps only if a separate exception is
   approved later.
5. **Approval & execution:** Preserve [ADR-0001](adr/0001-hcp-terraform-and-oidc-execution.md)
   with API-only plans of a platform-approved immutable `infra/dev/` bundle,
   separate Entra ID OIDC `plan`/`apply` identities,
   `auto-apply: false`, and manual owner approval of every exact plan. Zero HCP
   API tokens in app GitHub Actions secrets.
6. **Edge & DNS:** Use the default Azure Container Apps HTTPS FQDN for the
   trial (no live Cloudflare cutover needed). Add custom DNS via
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
| Logs | Platform-owned diagnostics → workload `workload_log_analytics_workspace_id` | `ContainerAppConsoleLogs` and `ContainerAppSystemLogs` use dedicated tables; redact tokens/headers; the 0.5 GB/day cap remains shared with approved workload routes, while platform and backup telemetry use another workspace |
| Cost alert | Monthly budget filtered on `cost-centre = cc-stock-compare` | `50% / 80% / 100%` actual + `100%` forecasted email alerts (alerts do not stop spend) |
| External egress | Outbound HTTPS (443) only | `api.tiingo.com` (Starter ToS: in-memory only, no persistence) & `data-api.ecb.europa.eu` |

## Federation subjects (placeholders — configure privately in HCP)

- **Plan (`Reader` on `rg-stock-compare-dev-aue`):**
  `organization:<HCP_ORG>:project:<HCP_PROJECT>:workspace:stock-compare-dev:run_phase:plan`
- **Apply (RG-scoped write role for Container Apps, Key Vault and Managed Identity):**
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
   `Microsoft.ManagedIdentity`, `Microsoft.Insights`). Confirm the application
   root uses `azure-monitor` and has no Log Analytics workspace input.
3. Create `rg-stock-compare-dev-aue`, Entra OIDC `plan`/`apply` identities, and
   the `stock-compare-dev` HCP workspace (`auto-apply: false`, enrolled in
   `state-backup`).
4. Remove every direct or inherited Stock Compare grant that permits
   `sharedKeys/action`. Run the `stock-compare-log-isolation` preflight from
   [permission-regressions.md](permission-regressions.md) with fresh effective
   permission evidence for both plan and apply identities across the shared,
   platform, backup and audit workspaces. All eight checks must be denied;
   metadata `workspaces/read` access is not part of this negative gate.
5. Set the private management input
   `enable_stock_compare_dev_diagnostics = true`, then import the existing
   setting into the management state before any apply:

   ```console
   terraform -chdir=terraform/management import \
     'azapi_resource.stock_compare_dev_environment_logs[0]' \
     '/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.App/managedEnvironments/cae-stock-compare-dev-aue/providers/Microsoft.Insights/diagnosticSettings/diag-stock-dev-logs-to-workload-law'
   ```

   Stop if import fails or the next plan proposes creation or replacement.
6. Review the management plan for the exact existing setting, destination
   `workload_log_analytics_workspace_id`, `logAnalyticsDestinationType = Dedicated`, and only
   `ContainerAppConsoleLogs` plus `ContainerAppSystemLogs`; approve that
   platform plan separately.
7. After all historical workload grants are removed, regenerate both primary
   and secondary keys of the workspace identified by `workload_log_analytics_workspace_id` without listing them. Verify both
   previous keys are rejected and that platform-owned smoke, baseline and Stock
   Compare diagnostics still arrive. Record the evidence privately.
8. Scaffold `stock-compare`'s `.landing-zone.json` and `infra/dev/` via
   `scripts/onboard_workload.py`, keep VCS disconnected, and approve the configuration before queuing
   the first saved plan.
9. Verify health, the two approved dedicated-table log categories, budget
   filtering, Key Vault access, and absence of Stock Compare application logs in
   platform, backup and audit workspaces. Only then promote `dev` from `planned`
   to `validated`/`live` in `registry/repos.yaml`.

## Regression checks

- `terraform -chdir=terraform/management test` asserts that Stock Compare
  diagnostics are disabled by default and, when enabled, use the exact source,
  destination, destination type and two approved categories.
- `python -m unittest tests.permissions.test_permission_preflight` asserts that
  both workload identities need negative `sharedKeys/action` evidence on all
  four workspace classes and that metadata read is not required to be denied.

These offline checks validate configuration shape only; they do not establish
live Azure RBAC, state import, key rotation or log delivery.
