# Initial workload smoke test (`workload-smoke`)

This standalone example has no HCP workspace binding. Never point the retired workspace at it.
It defaults to the `sandbox` environment tag. Review the code, authentication
and permissions separately before enabling any deployment.

This root implements the Phase 1 `workload-smoke` verification workload defined
in the [foundation design](../../docs/foundation-design.md):

- Resource group `workload_resource_group_name` in `australiaeast` with all
  required baseline tags (`owner`, `environment`, `cost-centre`,
  `data-classification`).
- Private-only Storage Account (`StorageV2`, `Standard_LRS`, `australiaeast`)
  with public blob access disabled, public network access disabled, default-deny
  network ACLs, shared key access disabled (Entra-only), HTTPS-only, and TLS
  1.2+.
- Blob diagnostic setting (`diag-blob-to-central-law`) routing `StorageRead`,
  `StorageWrite`, `StorageDelete` logs and `Transaction` metrics to the capped
  workload Log Analytics workspace (`workload_log_analytics_workspace_id`), isolated from platform
  and backup capacity.

The smoke workload is **disabled by default** (`enable_workload_smoke = false`).
Opt in only for a specifically approved test. Resource addresses use `[0]`;
`moved` blocks preserve the prior unindexed addresses if state still contains
them. `prevent_destroy` is enabled so accidentally disabling an active test
cannot silently remove its resources. This protects resources only while their
resource blocks and lifecycle rules remain in the configuration.

After a test, retire it through a separate reviewed change that deliberately
removes the protection, followed by an exact owner-reviewed and confirmed
cleanup plan. Do not remove the resource blocks or protection as a shortcut.
Never apply a plan that proposes unexpected deletes or replacements.

## Prerequisites for a live plan

- Separately approve and register `Microsoft.Storage` on the initial subscription
  if needed.
- Confirm the three promoted **Initial non-production** Deny policies (`lz-audit-location`,
  `lz-audit-resource-tags`, `lz-audit-rg-tags`) have propagated (~15–30 minutes
  after apply).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-platform/workload-smoke` with least-privilege RBAC scoped to the initial
  subscription / `workload_resource_group_name`.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `storage_account_name`,
  and `log_analytics_workspace_id` in HCP Terraform only (never in Git). Keep
  `auto-apply: false` and `speculative-enabled: false`.
- Set `enable_workload_smoke = true` only for an approved test, and review the
  exact HCP plan before the owner confirms any apply. The default creates no
  smoke resources.

## Acceptance checks

1. **Compliant deployment:** Owner-approved apply succeeds (`+3 ~0 -0`) and
   `lz-audit-storage-public` evaluates the storage account as `Compliant`.
2. **Negative Deny checks:** Controlled validation or non-applied attempt for a
   disallowed region (`eastus`) or missing required tags is blocked by Azure
   Policy at **Initial non-production**.
3. **Observability:** Activity Log entries and blob diagnostics appear in
   their respective protected platform and workload workspaces.
4. **Storage Deny follow-up:** After `lz-audit-storage-public` is verified
   exercised and compliant, promote it to `deny` / `Default` in a separate PR
   in `terraform/governance`.
5. **Offboarding:** Record the `workload_resource_group_name` output before
   removing `workload-smoke` via a reviewed destroy plan. Confirm the named
   resource group is gone without affecting
   `governance` or `management`.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/workload-smoke-example fmt -check -recursive
terraform -chdir=terraform/workload-smoke-example init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/workload-smoke-example validate
terraform -chdir=terraform/workload-smoke-example test
tflint --chdir=terraform/workload-smoke-example
```
