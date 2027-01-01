# Platform management: isolated observability and budget alerts

This root implements the Phase 1 `management` layer defined in the
[foundation design](../../docs/foundation-design.md):

- Resource group `management_resource_group_name` in `australiaeast` with required
  baseline tags (`owner`, `environment`, `cost-centre`, `data-classification`).
- Workload Log Analytics workspace `workload_log_analytics_workspace_id` (`PerGB2018`, 90-day
  retention, 0.5 GB daily safety cap) for existing platform-controlled smoke
  and baseline diagnostics, the platform-owned Stock Compare route, and other
  explicitly reviewed shared routes.
- Opt-in platform ownership of the existing
  `diag-stock-dev-logs-to-workload-law` setting on
  `cae-stock-compare-dev-aue`. It targets `workload_log_analytics_workspace_id`, uses dedicated
  tables, and enables only Container Apps console and system logs. The
  application workspace receives no Log Analytics workspace ID or shared-key
  permission.
- Protected platform Log Analytics workspace `platform_log_analytics_workspace_id` with
  the same retention and an independent 0.5 GB cap for platform and backup
  telemetry.
- Subscription Activity Log diagnostic setting routing Administrative, Security,
  ServiceHealth, Alert, Policy, Autoscale and ResourceHealth logs to
  `platform_log_analytics_workspace_id`.
- Optional dedicated production monitoring. Set `production_monitoring` as a
  sensitive HCL input in HCP with `subscription_id`, `monthly_amount` and
  `start_date` (first of the budget month). Confirm the subscription is
  dedicated to the intended workload before enabling. The two resources
  reuse the existing log destination, categories and budget email routes.
  Verify actual log arrival and the budget after the owner-approved apply.
  Removing this input would attempt to delete protected resources.
- Monthly Azure Consumption budget (`azapi_resource.monthly_budget`) with actual
  50%/80%/100% and forecasted 100% email notifications.
- Optional Stock Compare dev Key Vault audit routing. Set the sensitive HCP
  string `stock_compare_dev_vault_name` only after checking the vault in
  `rg-stock-compare-dev-aue`. Review the diagnostic setting, separate audit
  workspace `log-lz-stock-audit-aue` (90 days, independent 0.5 GB/day cap)
  and its alert. Application logs cannot consume audit capacity. Vault traffic
  can still exhaust its own quota. Review additional ingestion and alert costs.
  Verify delivery in AzureDiagnostics after normal vault activity. Removing
  this input would attempt to delete protected resources.
- Per-workload alert-only budgets via `var.workload_budgets` (defaults to
  `pucca-avatar-studio-dev` scoped to `rg-pucca-avatar-studio-dev-aue` with a
  `moved` block preserving state continuity). Target resource groups must exist
  first.
- Action group `ag-lz-management` and separate scheduled query alerts for the
  workload and platform workspaces, each warning at 0.4 GB (80% of its 0.5 GB
  daily cap) before capped ingestion can silently drop diagnostic logs.
- Use `workload_log_analytics_workspace_id` only for separately reviewed
  platform-controlled routes and `platform_log_analytics_workspace_id` for
  state backup. The retained `log_analytics_workspace_id` output is a
  compatibility alias for the workload workspace and must not be supplied to
  Stock Compare or state backup.

## Prerequisites for a live plan

- Register `Microsoft.OperationalInsights` and `Microsoft.Insights` on the initial
  subscription (`Microsoft.Consumption` and `Microsoft.Resources` are already
  registered).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-platform/management` with least-privilege RBAC (for the new daily-cap
  alerts, the apply identity needs `Microsoft.Insights/actionGroups/write` and
  `Microsoft.Insights/scheduledQueryRules/write` on `management_resource_group_name`,
  and after apply assign each alert rule's system-assigned identity `Log Analytics
  Reader` on its corresponding workspace). For the Stock Compare setting, only
  this platform apply identity receives the reviewed diagnostic-setting write
  at the managed environment and linked-workspace permission at
  `workload_log_analytics_workspace_id`.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `budget_amount`,
  `budget_start_date`, and `budget_alert_emails` in HCP Terraform only (never in
  Git). Keep `auto-apply: false` and `speculative-enabled: false`.

## Phase 3A budget overlap

Leave `parallel_monthly_budget` unset to retain a single subscription budget.
For a speculative preview, supply this HCL object as a run variable. Replace
the example date with the first day of the intended creation month.

```hcl
parallel_monthly_budget = {
  name       = "budget-lz-platform-monthly"
  start_date = "2027-01-01"
}
```

Check Azure for an existing budget with the target name before any apply.
Require exactly one create at `azapi_resource.parallel_monthly_budget[0]`.
Compare the subscription, amount, recipients and all four notifications with
the existing budget. Stop if any existing resource would change. Budget alerts
do not cap spending. During overlap both budgets can send the same alerts.

A speculative run cannot be applied. For a separately authorized rollout,
persist the approved object in the management workspace before generating
the final plan. Keep the date fixed after creation. Removing the object
would plan deletion of the parallel budget. Keep the original budget and
its notification consumers in place until the owner confirms delivery and
reviews a separate retirement plan. If the replacement fails verification,
retain the original and review removal of only the parallel budget.

## Phase 3B monitoring preview

Leave `stage_parallel_monitoring` false for normal operation. Preview with
`stage_parallel_monitoring = true` as a speculative run input. With Stock
Compare vault diagnostics configured, expect eight creates in Australia
East and no changes to existing resources or outputs.

| Resource | Purpose |
| --- | --- |
| `rg-lz-observability-aue` | Separate group for the new monitoring resources |
| `log-lz-workload-aue`, `log-lz-protected-aue`, `log-lz-vault-audit-aue` | Separate workload, platform and vault audit capacity with the current retention and daily caps |
| `ag-lz-observability` | Global action group using the current email recipients |
| Three disabled scheduled query rules | Separate identities and cap alerts scoped to the new workspaces |

Before authorizing creation, verify name availability, regional policy,
subscription quotas, inherited permissions, expected Azure Monitor charges
and email receiver notifications. Confirm a current backup and an approved
rollback window. Check the exact plan against the existing destinations.
No source should send data to the new workspaces in this step.

After a separately approved apply, keep the staging input enabled. The group
and workspaces have deletion protection. Grant each new rule identity Log
Analytics Reader only on its own workspace through a separate access review.
Verify workload identities cannot read protected data. Test notifications
and query permissions before enabling rules and moving any production
traffic. Until then, leave the new rules disabled. If verification fails,
keep all existing routes and alert coverage active. Review cleanup separately.

Follow the [migration checklist](../../docs/legacy-name-migration.md) for
routing, retention, external consumers and rollback.

## Stock Compare log-isolation migration

The application root uses Container Apps `azure-monitor` mode and has no
`log_analytics_workspace_id`. Before either workload identity runs, use the
`stock-compare-log-isolation` permission preflight to establish denied effective
`sharedKeys/action` for both plan and apply principals across shared, platform,
backup and audit workspaces. The negative gate deliberately does not require
denial of metadata `workspaces/read`.

An operator has already created the exact setting. Set the private management
input `enable_stock_compare_dev_diagnostics = true`, then import it before any
apply:

```console
terraform -chdir=terraform/management import \
  'azapi_resource.stock_compare_dev_environment_logs[0]' \
  '/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.App/managedEnvironments/cae-stock-compare-dev-aue/providers/Microsoft.Insights/diagnosticSettings/diag-stock-dev-logs-to-workload-law'
```

Stop if import fails or the next plan proposes creation or replacement. The
reviewed plan must preserve the exact source and name, target
`azapi_resource.log_analytics.id`, set `logAnalyticsDestinationType` to
`Dedicated`, and enable only `ContainerAppConsoleLogs` and
`ContainerAppSystemLogs`. Keep the other five service categories explicitly
disabled. Verify delivery in both resource-specific tables after deployment.

After removing every historical Stock Compare key-retrieval assignment, rotate
both primary and secondary keys of the workspace identified by `workload_log_analytics_workspace_id` without listing them.
Record the preflight, import and rotation privately; verify both previous keys
are rejected and that the separately owned workload-smoke, baseline and Stock
Compare diagnostic routes still deliver.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/management fmt -check -recursive
terraform -chdir=terraform/management init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/management validate
terraform -chdir=terraform/management test
tflint --chdir=terraform/management
python -m unittest tests.permissions.test_permission_preflight
```

The management test asserts opt-in behavior and the exact diagnostic source,
destination, destination type and categories. The permission test asserts all
eight workload principal/scope key-retrieval denials and excludes metadata read
from that negative gate. These tests do not prove live import, RBAC, key rotation
or log delivery.

## Routine management role

Deny shared key retrieval for every automatic identity. Require independent
owner approval and limited-duration operator access for any linked-resource
operation that needs a key. Remove access first, check inherited roles, rotate
both keys without displaying values and confirm delivery at the intended
workspace. Record the two successful rotation events privately. Never retain
an old key for testing.
