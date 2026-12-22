# Encrypted HCP Terraform state backup (`state-backup`)

Implements Step 2 of the [state backup design](../../docs/state-backup-design.md)
(tracking [#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)):

- A dedicated backup subscription, separate from the pilot subscription. The
  root refuses to plan if it shares a subscription with the central Log
  Analytics workspace.
- Dedicated resource group `rg-lz-pilot-state-backup-aue` in `australiaeast`
  with all four required pilot tags (`data-classification = "restricted"` by
  default) and `prevent_destroy = true`.
- Private-only Storage Account (`StorageV2`, `Standard_LRS` default or
  `Standard_ZRS`) with:
  - Public blob access disabled (`allowBlobPublicAccess = false`)
  - Public network access disabled (`publicNetworkAccess = "Disabled"`)
  - Default-deny network ACLs (`bypass = "None"`, `defaultAction = "Deny"`)
  - Shared-key access disabled (Entra ID RBAC only)
  - HTTPS-only and TLS 1.2+
  - Version-level immutability with a default 90-day, **unlocked** time-based
    retention policy, applied to each new blob version. An administrator can
    still shorten or remove it until it is locked; locking is irreversible and
    needs separate approval after a successful restore test.
  - `prevent_destroy = true`
- Blob service protection: versioning enabled, 30-day blob soft delete, and
  30-day container soft delete (configurable 7–365 days).
- Private container `tfstate-backups` (`publicAccess = "None"`, version-level
  immutability enabled, `prevent_destroy = true`).
- Blob diagnostic setting (`diag-state-backup-to-central-law`) routing
  `StorageRead`, `StorageWrite`, `StorageDelete` logs and `Transaction` metrics
  to the central Log Analytics workspace (`log-lz-pilot-aue`).
- Activity Log diagnostic setting (`diag-activity-to-central-law`) for the
  backup subscription, routing to the same workspace.
- Monthly budget (`budget-lz-backup-monthly`, default 10) with alerts at 50%,
  80% and 100% of actual spend and 100% of forecast. Alerts do not stop spend.

## Prerequisites for a live plan

- The owner creates the backup subscription. Register `Microsoft.Storage` and
  `Microsoft.Insights` on it (the provider skips registration).
- Separate owner approval to create the `azure-pilot / state-backup` HCP
  workspace (`auto-apply: false`, `speculative-enabled: false`,
  `terraform/state-backup/**` trigger) and least-privilege Entra OIDC identities.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `storage_account_name`,
  `log_analytics_workspace_id`, `budget_start_date` and `budget_alert_emails`
  in HCP Terraform only (never in Git).
  `subscription_id` is the backup subscription; the workspace ID stays in the
  pilot subscription.
- The plan and apply identities get `Reader` on the backup subscription only.
  The apply identity also gets a custom role limited to the resource writes
  above.
- Note: creating either diagnostic setting requires temporary
  `Microsoft.OperationalInsights/workspaces/sharedKeys/action` on
  `log-lz-pilot-aue` (removed immediately after verification, matching the
  `workload-smoke` pattern).

## Next step after storage deployment (issue #7, Step 3)

Deploy a private scheduled backup worker (no public GitHub Actions logs or
artifacts) using:
- A dedicated read-only HCP Team API token (`can-read-state-versions: true`,
  no apply/write permissions) stored in Azure Key Vault.
- An Entra Managed Identity or OIDC identity granted **Storage Blob Data
  Contributor** scoped strictly to `tfstate-backups`, relying on version-level
  immutability to block deletes/overwrites of protected snapshots.
- Non-destructive dry-run restore verification: download one snapshot into an
  ephemeral private environment, check SHA-256 digest and Terraform state
  `serial`/`lineage` metadata, and delete the local copy immediately.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/state-backup fmt -check -recursive
terraform -chdir=terraform/state-backup init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/state-backup validate
terraform -chdir=terraform/state-backup test
tflint --chdir=terraform/state-backup
```
