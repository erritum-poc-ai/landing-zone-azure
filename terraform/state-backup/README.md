# Encrypted HCP Terraform state backup (`state-backup`)

See [platform administration backup rollout and verification](../../docs/platform-backups.md).

New deployments default to `azure-platform` for the HCP project, workspace
inventory keys and cost centre, and `app-azure-platform-` for Entra exports.

Before planning an existing deployment, explicitly set `hcp_projects`,
`expected_workspaces`, `platform_workspaces`, `cost_centre_tag` and
`export_app_name_prefixes` to their current values in HCP Terraform.
Keep `workspace_bindings` keyed by the deployed project and workspace names.
Verify that the plan preserves backup paths, alert scope and Entra export
coverage until the [migration checks](../../docs/adr/0007-azure-platform-naming.md) pass.

## Container Apps migration for the existing deployment

Use the owner-operated release in [the backup job directory](../../jobs/state-backup/CONTAINER.md).
Set `retain_rollback_package = true` in the migrated workspace. For the deployment's
existing operator-created aggregate alert, set `adopt_platform_backup_alert = true`
after checking the rule, identity, and workspace scope. Keep the
legacy Function stopped after cutover with its original package and settings.
The Function deployment and timer instructions below describe the legacy
path. Never run both schedulers together. The VNet now includes a separate
Container Apps subnet with Key Vault and Storage service endpoints. Only
the original subnet can access Function host and ZIP storage.


Implements the backup storage and the daily job's infrastructure from the
[state backup design](../../docs/state-backup-design.md) (tracking
[#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).

Backup storage (`main.tf`):

- A dedicated backup subscription, separate from the initial subscription. The
  root refuses to plan if it shares a subscription with the protected platform
  Log Analytics workspace.
- Dedicated resource group `backup_resource_group_name` in `australiaeast`
  with all four required baseline tags (`data-classification = "restricted"` by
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
  (`platform_log_analytics_workspace_id`).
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
  `FunctionAppLogs` to protected platform Log Analytics). Its 16:30 UTC timer
  handles explicitly named platform workspaces; its 17:00 UTC timer handles
  every other approved workspace.
- Aggregate email alert that requires complete `platform` and `workload`
  records under `runs/` within 26 hours.
- Separate workspace-freshness alert that compares successful `copied` result writes with the explicit `expected_workspaces` inventory.
  Failed and partial records cannot satisfy either alert.

The job code is deployed separately from `jobs/state-backup/`.

## Prerequisites for a live plan

- The owner creates the backup subscription. Register `Microsoft.Storage`,
  `Microsoft.Insights`, `Microsoft.Network`, `Microsoft.ManagedIdentity`,
  `Microsoft.KeyVault`, `Microsoft.Web` and `Microsoft.App` on it (the provider
  skips registration).
- Separate owner approval to create the `azure-platform / state-backup` HCP
  workspace (`auto-apply: false`, `speculative-enabled: false`,
  `terraform/state-backup/**` trigger) and least-privilege Entra OIDC identities.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `storage_account_name`,
  `log_analytics_workspace_id`, `budget_start_date` and `budget_alert_emails`
  in HCP Terraform only (never in Git). Set `log_analytics_workspace_id` from
  the management root's `platform_log_analytics_workspace_id` output; the root
  rejects the workload compatibility output.
  `subscription_id` is the backup subscription; the workspace ID stays in the
  initial subscription.
- Review `expected_workspaces` against HCP before every inventory change. Put
  only platform-owned names in `platform_workspaces`; all remaining and newly
  discovered names route to the later workload invocation.
- The plan and apply identities get `Reader` on the backup subscription only.
  The apply identity also gets a custom role limited to these writes:
  - `Microsoft.Resources/subscriptions/resourceGroups/write`
  - `Microsoft.Storage/storageAccounts/write`, `.../blobServices/write`,
    `.../blobServices/containers/write`
  - `Microsoft.Network/virtualNetworks/write`, `.../subnets/write`,
    `.../subnets/join/action`, `.../subnets/joinViaServiceEndpoint/action`
  - `Microsoft.Network/networkSecurityGroups/write`, `.../join/action`
  - `Microsoft.Insights/diagnosticSettings/write`, `actionGroups/write`,
    `scheduledQueryRules/write`
  - `Microsoft.Consumption/budgets/write`
- Before each apply require denied effective access for every operation
  in `scripts/permission_preflight.py --scenario routine-identity-isolation`.
  Stop on missing, inherited or unknown grants. Reject routine plans changing
  the Function, its package pointer, runtime identity, credentials or identity
  bindings. Neither plan nor routine apply may assign identities, modify
  Function configuration or publish packages. Keep administrative changes
  behind a separately approved, short-lived bootstrap operation. Require
  independent review of the immutable package, target and identity binding.
  Keep the release principal separate from identity administration.
- Never grant workspace keys to Terraform. For unavoidable linked-resource
  setup use a one-shot operator on the exact destination. Remove access,
  verify denial, rotate both keys without logging values and verify fresh
  diagnostic delivery before closing the change. Prefer private ingestion
  where supported after verifying connectivity for every source.

## Access granted after the apply

These are assigned by the owner's session, not by Terraform, so the apply
identity never needs permission to grant access.

| Identity | Access | Scope |
| --- | --- | --- |
| Job | Container-scoped lease and blob coordination permissions | Precreated host coordination containers only |
| Job | Storage Blob Data Reader | Separate package account, app-package container only |
| Dedicated release principal, never attached to the Function | Storage Blob Data Contributor | Separate package account, app-package container only |
| Job | Custom role with only the `blobs/add/action` data action | `tfstate-backups` container |
| Job | `Key Vault Secrets User` | Token vault |
| Job | Custom role that reads role assignments and definitions | Primary and backup subscriptions |
| Job | Microsoft Graph `Application.Read.All` (owner consent) | Tenant |
| Both alert rules | `Log Analytics Reader` | `platform_log_analytics_workspace_id` |

## Migration from the single daily invocation

### Retire the original workload alert

Blob diagnostics now go to the protected platform workspace. The original
`alert-lz-state-backup-missing` still queries the workload workspace, where
the absence of new events can produce a false alarm. Azure cannot change
that rule's scope in place.

1. For the existing deployment, keep `retain_legacy_backup_alert = true`. The
   retained rule defaults to disabled. A fresh deployment leaves both legacy
   flags false and creates no legacy rule.
2. Before approving retirement, verify both replacement identities have Log
   Analytics Reader on the platform workspace. Check the latest scheduled
   platform and workload completion records and a fresh `copied` result for
   each enrolled workspace within 26 hours. Verify both replacement queries
   evaluate successfully, the alerts are healthy and the action group delivers
   to the intended recipient. Record the evidence in the private journal.
   Stop if any check fails or is unknown.
3. Require a reviewed plan with just one in-place update to
   `azapi_resource.missing_backup_alert[0]`, changing `enabled` to false.
   Preserve its identity, scope, grants, action group and `prevent_destroy`.
   After approval and apply, confirm only the legacy rule is disabled and
   recheck the two active rules after the next scheduled cycle.
4. For a reviewed rollback, set `enable_legacy_backup_alert = true` while
   keeping retention on. Verify the existing rule is re-enabled in place.
   The old rule can still fire while its workspace receives no events.
   Remove the override to disable it again after verification. Permanent
   removal of the rule and grants requires separate review.

### Check scheduled coverage

Deploy the infrastructure and matching function package as one reviewed
change. The existing top-level `workspace-runs/`, `state-runs/`, `settings/`
and `runs/` prefixes remain, but new workspace results add a status directory
and state/complete records add a `-platform` or `-workload` suffix. Existing
immutable objects are retained.

The aggregate query intentionally ignores legacy unsuffixed complete records,
so it remains active until both new timers finish successfully. The workspace
query also remains active until every configured name has a fresh `copied` result. Grant each new alert identity access, verify the 16:30 UTC
platform result before the 17:00 UTC workload result, then confirm both alerts
resolve. Do not silence either alert or treat a partial state-run manifest as a
complete record during the transition.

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

## Required migration before deploying this revision

Set the private sensitive HCP map `workspace_bindings` using project/name
keys and independently verified `id` and `lineage` fields. Keep the inventory
within 100 workspaces. Each invocation allows 8 MiB of HCP listing data,
five pages and 200 entries per list. Workers stop starting with less than
120 seconds left in the seven-minute work window. Reserve remaining time for
results, settings and alerts. Reconcile inventory errors before the next run.

Stage the versioned package account and container, authorize a dedicated
publisher, upload the reviewed package and verify its digest before updating
the site. Keep the old package for rollback until cutover. Remove account-wide
host grants and verify inherited permissions. Check that the runtime can
acquire a host lease and read the package but cannot create, overwrite or
delete package blobs. Check that only the publisher can update packages.
Verify both timers, alerts and diagnostic delivery after deployment. Investigate
package writes by anyone except the publisher and coordination writes outside
the host containers. Do not grant package write to the runtime for deployment.
