# Pilot management: isolated observability and budget alerts

This root implements the Phase 1 `management` layer defined in the
[pilot design](../../docs/pilot-foundation-design.md):

- Resource group `rg-lz-pilot-management-aue` in `australiaeast` with required
  pilot tags (`owner`, `environment`, `cost-centre`, `data-classification`).
- Workload Log Analytics workspace `log-lz-pilot-aue` (`PerGB2018`, 90-day
  retention, 0.5 GB daily safety cap) for workload-controlled diagnostics.
- Protected platform Log Analytics workspace `log-lz-pilot-platform-aue` with
  the same retention and an independent 0.5 GB cap for platform and backup
  telemetry.
- Subscription Activity Log diagnostic setting routing Administrative, Security,
  ServiceHealth, Alert, Policy, Autoscale and ResourceHealth logs to
  `log-lz-pilot-platform-aue`.
- Optional dedicated production monitoring. Set `production_monitoring` as a
  sensitive HCL input in HCP with `subscription_id`, `monthly_amount` and
  `start_date` (first of the budget month). Confirm the subscription is
  dedicated to the intended workload before enabling. The two resources
  reuse the existing log destination, categories and budget email routes.
  Verify actual log arrival and the budget after the owner-approved apply.
  Removing this input would attempt to delete protected resources.
- Monthly Azure Consumption budget (`budget-lz-pilot-monthly`) with actual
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
- Use `workload_log_analytics_workspace_id` for workload diagnostics and
  `platform_log_analytics_workspace_id` for state backup. The retained
  `log_analytics_workspace_id` output is a compatibility alias for the workload
  workspace and must not be supplied to state backup.

## Prerequisites for a live plan

- Register `Microsoft.OperationalInsights` and `Microsoft.Insights` on the pilot
  subscription (`Microsoft.Consumption` and `Microsoft.Resources` are already
  registered).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-pilot/management` with least-privilege RBAC (for the new daily-cap
  alerts, the apply identity needs `Microsoft.Insights/actionGroups/write` and
  `Microsoft.Insights/scheduledQueryRules/write` on `rg-lz-pilot-management-aue`,
  and after apply assign each alert rule's system-assigned identity `Log Analytics
  Reader` on its corresponding workspace).
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `budget_amount`,
  `budget_start_date`, and `budget_alert_emails` in HCP Terraform only (never in
  Git). Keep `auto-apply: false` and `speculative-enabled: false`.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/management fmt -check -recursive
terraform -chdir=terraform/management init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/management validate
terraform -chdir=terraform/management test
tflint --chdir=terraform/management
```
