# Workload archetype role profiles & onboarding contract

Reference design for [issue #64](https://github.com/erritum-poc-ai/landing-zone-azure/issues/64).
This document defines reusable, least-privilege **phase-separated** Entra OIDC
role profiles, golden defaults, secrets boundaries, and policy-promotion gates.
It does **not** create Azure role assignments or authorize any Terraform apply.

## 1. Golden workload contract (every archetype)

Every workload root under `infra/<env>/` in an app repository must satisfy:

- **Tags (all 7):** `owner`, `environment`, `cost-centre`,
  `data-classification`, `org`, `repo`, `managed-by`. Avoid reserved prefixes
  (`azure`, `microsoft`, `windows`).
- **Region:** `australiaeast` by default. Documented exceptions only:
  - `global` for `Microsoft.Insights/diagnosticSettings`,
    `Microsoft.Insights/actionGroups`, and `Microsoft.Consumption/budgets`.
  - `eastasia` for `Microsoft.Web/staticSites` (until supported in `australiaeast`).
- **Protection & safety:** `auto_apply = false` (enforced by
  `terraform/hcp-admin/`), `prevent_destroy = true` on persistent resources,
  explicit private storage settings (`allowBlobPublicAccess = false`,
  `publicNetworkAccess = "Disabled"`), and diagnostic logs routed only to an
  an approved destination by platform-owned automation whenever the route
  crosses the workload boundary. An application-controlled identity never
  receives `sharedKeys/action` on a Log Analytics workspace.
- **Registry consistency:** For public repositories, match the exact HCP
  workspace name in `registry/repos.yaml` and run:
  ```console
  python scripts/check_registry_consistency.py --organization <org> --project <project> --token-file <private-token-file>
  ```
  Never add private repository names or live IDs to `registry/repos.yaml`.

## 2. Phase-separated Entra OIDC role profiles

Keep **plan** and **apply** identities separate for every HCP workspace
(no standing broad `Owner`/`Contributor`, no static apply tokens in GitHub
Actions). Grant all roles at the **narrowest workload resource group** scope
(or dedicated subscription for `prod`/isolated workloads).

| Archetype | `plan` identity (read-only + refresh) | `apply` identity (write on target RG only) | Known refresh/cross-scope gotchas |
| --- | --- | --- | --- |
| `static-web` (Azure Static Web Apps) | `Reader` on workload RG | Custom role: `Microsoft.Web/staticSites/*`, `Microsoft.Resources/deployments/read`, `tags/read`, `tags/write` | Use `eastasia` control-plane exception matching `lz-audit-location`; keep deployment tokens out of Git. |
| `api-container` (Container Apps + optional Key Vault) | `Reader` on workload RG + narrow custom role granting `Microsoft.App/containerApps/listSecrets/action` only | Custom role on the workload RG: `Microsoft.App/containerApps/*`, `managedEnvironments/*`, `tags/write` | **Plan refresh fails** with plain `Reader` without `listSecrets/action`. Use Container Apps `azure-monitor` mode without a workspace ID, and let platform-owned automation manage cross-scope diagnostic settings. Keep Key Vault data access on the app's Managed Identity only. |
| `worker` (Functions / scheduled job + Storage) | `Reader` on workload RG | Custom role: `Microsoft.Web/serverfarms/*`, `Microsoft.Web/sites/*`, `Microsoft.Storage/storageAccounts/*`, `Microsoft.ManagedIdentity/userAssignedIdentities/*`, `Microsoft.Insights/diagnosticSettings/*`, `actionGroups/*`, `scheduledQueryRules/*` | Scope leases to host coordination containers. Grant the runtime read-only access to versioned package storage and reserve writes for the separate publisher. Never run SQLite WAL on Azure Files (SMB corruption risk). |

## 3. Secrets & variable placement

| Data type | Where it lives |
| --- | --- |
| Archetype, region, tags, workspace settings, `auto_apply = false` | Git (`infra/<env>/`, `registry/repos.yaml` for public repos) and `hcp-admin` non-secret variables |
| Azure `tenant_id`, `subscription_id`, `owner_tag`, and archetype-approved resource IDs | Target workspace **sensitive** HCP Terraform variables (never Git); an `api-container` root does not receive a Log Analytics workspace ID |
| App runtime secrets & third-party API keys | Target Key Vault (read via Managed Identity) or runtime platform secret store |
| Temporary operator/setup tokens | Short-lived, deleted locally after use, revoked server-side |

## 4. `lz-landing-zones` policy promotion readiness

Read-only check on `2026-12-26` (subscription scope; management-group Policy
Insights read requires an explicit MG Reader grant):

- `Azure subscription 1`: **0 non-compliant** across `lz-audit-location`,
  `lz-land-location`, `lz-audit-resource-tags`, `lz-audit-ext-res-tags`,
  `lz-land-res-tags`, `lz-land-ext-res-tags`, `lz-audit-rg-tags`,
  `lz-audit-ext-rg-tags`, `lz-land-rg-tags`, and `lz-land-ext-rg-tags`.
- `sub-lz-backup`: **0 non-compliant** across all policies.

**Promotion gate (do not promote blindly):** `0` non-compliant on an existing
pilot subscription does not prove new `lz-nonprod`/`lz-prod` workloads are
exercised. Before flipping any `lz-land-*` assignment from `audit` to `deny`:

1. Exercise at least one real workload resource of each applicable type under
   `lz-nonprod` / `lz-prod` and wait 15–30 minutes for Policy Insights evaluation.
2. Promote in-place (keep Terraform resource keys and ARM assignment names
   unchanged to preserve compliance history).
3. Verify `Deny` safely via non-creating ARM deployment `validate`
   (`RequestDisallowedByPolicy`) before closing the promotion PR.

## 5. Pre-offboarding gate

Before opening any workload retirement PR, run the read-only preflight:

```console
python scripts/offboard_preflight.py --organization <org> --workspace <workspace> --token-file <private-token-file>
```

Never apply a blanket destroy on shared platform roots (`governance`,
`management`, `state-backup`, `hcp-admin`). Confirm immutability locks, backup
retention, cross-cloud dependencies, and OIDC/RBAC cleanup before marking
`onboarding_stage: retired` in `registry/repos.yaml`.
