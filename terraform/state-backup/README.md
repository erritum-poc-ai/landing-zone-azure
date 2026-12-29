# Encrypted HCP Terraform state backup (`state-backup`)

Implements the backup storage and the daily job's infrastructure from the
[state backup design](../../docs/state-backup-design.md) (tracking
[#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).

Backup storage (`main.tf`):

- A dedicated backup subscription, separate from the pilot subscription. The
  root refuses to plan if it shares a subscription with the protected platform
  Log Analytics workspace.
- Dedicated resource group `rg-lz-pilot-state-backup-aue` in `australiaeast`
  with all four required pilot tags (`data-classification = "restricted"` by
  default) and `prevent_destroy = true`.
- Restricted Storage Account (`StorageV2`, `Standard_LRS` default or
  `Standard_ZRS`) with:
  - Public blob access disabled (`allowBlobPublicAccess = false`)
  - Default-deny network ACLs (`bypass = "None"`, `defaultAction = "Deny"`)
    that allow only the job's subnet, through a service endpoint
  - Shared-key access disabled (Entra ID RBAC only)
  - HTTPS-only and TLS 1.2+
  - Version-level immutability with a default 90-day, **locked** time-based
    retention policy, applied to each new blob version. Locking is irreversible;
    owner approved locking after the 2026-12-22 restore drill passed.
  - `prevent_destroy = true`
- Blob service protection: versioning enabled, 30-day blob soft delete, and
  30-day container soft delete (configurable 7–365 days).
- Private container `tfstate-backups` (`publicAccess = "None"`, version-level
  immutability enabled, `prevent_destroy = true`).
- Blob diagnostic setting (`diag-state-backup-to-central-law`) routing
  `StorageRead`, `StorageWrite`, `StorageDelete` logs and `Transaction` metrics
  to the protected platform Log Analytics workspace
  (`log-lz-pilot-platform-aue`).
- Activity Log diagnostic setting (`diag-activity-to-central-law`) for the
  backup subscription, routing to the same workspace.
- Monthly budget (`budget-lz-backup-monthly`, default 10) with alerts at 50%,
  80% and 100% of actual spend and 100% of forecast. Alerts do not stop spend.

Backup job (`job.tf`):

- Virtual network `vnet-lz-backup-aue` with one `/27` subnet delegated to Flex
  Consumption, a network security group, and Storage and Key Vault service
  endpoints.
- User-assigned identity `id-lz-state-backup-job`.
- Key Vault for the HCP team token: RBAC, purge protection, 90-day soft delete,
  default deny with the job subnet only, audit logs to protected platform Log
  Analytics.
  Terraform never holds the token.
- Separate keyless storage for the Functions platform (code package and timer
  locks only), with the same network rule.
- Flex Consumption plan and Python 3.13 function app (512 MB, at most one
  instance, identity-only deployment, basic publishing credentials off,
  `FunctionAppLogs` to protected platform Log Analytics).
- Email alert when no successful run was recorded under `runs/` in 26 hours. It
  also fires before the first run, which proves that the email arrives.

The job code is deployed separately from `jobs/state-backup/`.

## Prerequisites for a live plan

- The owner creates the backup subscription. Register `Microsoft.Storage`,
  `Microsoft.Insights`, `Microsoft.Network`, `Microsoft.ManagedIdentity`,
  `Microsoft.KeyVault`, `Microsoft.Web` and `Microsoft.App` on it (the provider
  skips registration).
- Separate owner approval to create the `azure-pilot / state-backup` HCP
  workspace (`auto-apply: false`, `speculative-enabled: false`,
  `terraform/state-backup/**` trigger) and least-privilege Entra OIDC identities.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `storage_account_name`,
  `log_analytics_workspace_id`, `budget_start_date` and `budget_alert_emails`
  in HCP Terraform only (never in Git). Set `log_analytics_workspace_id` from
  the management root's `platform_log_analytics_workspace_id` output; the root
  rejects the workload compatibility output.
  `subscription_id` is the backup subscription; the workspace ID stays in the
  pilot subscription.
- The plan and apply identities get `Reader` on the backup subscription only.
  The apply identity also gets a custom role limited to these writes:
  - `Microsoft.Resources/subscriptions/resourceGroups/write`
  - `Microsoft.Storage/storageAccounts/write`, `.../blobServices/write`,
    `.../blobServices/containers/write`
  - `Microsoft.Network/virtualNetworks/write`, `.../subnets/write`,
    `.../subnets/join/action`, `.../subnets/joinViaServiceEndpoint/action`
  - `Microsoft.Network/networkSecurityGroups/write`, `.../join/action`
  - `Microsoft.ManagedIdentity/userAssignedIdentities/write`,
    `.../assign/action`
  - `Microsoft.KeyVault/vaults/write`
  - `Microsoft.Web/serverfarms/write`, `.../join/action`,
    `Microsoft.Web/sites/write`,
    `.../basicPublishingCredentialsPolicies/write`
  - `Microsoft.Insights/diagnosticSettings/write`, `actionGroups/write`,
    `scheduledQueryRules/write`
  - `Microsoft.Consumption/budgets/write`
- Creating a diagnostic setting or the alert against
  `log-lz-pilot-platform-aue` needs a
  temporary grant on it (`workspaces/read` and `sharedKeys/action`), removed
  straight after verification.

## Access granted after the apply

These are assigned by the owner's session, not by Terraform, so the apply
identity never needs permission to grant access.

| Identity | Access | Scope |
| --- | --- | --- |
| Job | `Storage Blob Data Owner` | Function host storage account |
| Job | Custom role with only the `blobs/add/action` data action | `tfstate-backups` container |
| Job | `Key Vault Secrets User` | Token vault |
| Job | Custom role that reads role assignments and definitions | Pilot and backup subscriptions |
| Job | Microsoft Graph `Application.Read.All` (owner consent) | Tenant |
| Alert rule | `Log Analytics Reader` | `log-lz-pilot-platform-aue` |

## Accepted limits

- Outbound traffic from the job subnet is not restricted. It must reach HCP
  Terraform and Microsoft APIs by name, which a security group cannot filter.
- The function app's deployment endpoint is reachable from the internet but
  accepts only Entra sign-in. The app has no HTTP functions.
- Microsoft's Flex Consumption docs say the subnet should not already have
  service endpoints. Azure accepted them set together, as here.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/state-backup fmt -check -recursive
terraform -chdir=terraform/state-backup init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/state-backup validate
terraform -chdir=terraform/state-backup test
tflint --chdir=terraform/state-backup
```
