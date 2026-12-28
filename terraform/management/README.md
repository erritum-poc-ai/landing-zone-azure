# Pilot management: central observability and budget alert

This root implements the Phase 1 `management` layer defined in the
[pilot design](../../docs/pilot-foundation-design.md):

- Resource group `rg-lz-pilot-management-aue` in `australiaeast` with required
  pilot tags (`owner`, `environment`, `cost-centre`, `data-classification`).
- Central Log Analytics workspace `log-lz-pilot-aue` (`PerGB2018`, 90-day
  retention, 0.5 GB daily safety cap).
- Subscription Activity Log diagnostic setting routing Administrative, Security,
  ServiceHealth, Alert, Policy, Autoscale and ResourceHealth logs to `log-lz-pilot-aue`.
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
  `rg-stock-compare-dev-aue`. Review the plan for a single diagnostic setting.
  AuditEvent logs use the existing workspace and may incur ingestion charges.
  Verify delivery in AzureDiagnostics after normal vault activity. Removing
  this input would attempt to delete the protected diagnostic setting.
- Per-workload alert-only budgets via `var.workload_budgets` (defaults to
  `pucca-avatar-studio-dev` scoped to `rg-pucca-avatar-studio-dev-aue` with a
  `moved` block preserving state continuity). Target resource groups must exist
  first.
- Action group `ag-lz-management` and scheduled query alert
  `alert-lz-law-daily-cap` warning at 0.4 GB (80% of the 0.5 GB daily cap)
  before capped ingestion can silently drop diagnostic logs.

## Prerequisites for a live plan

- Register `Microsoft.OperationalInsights` and `Microsoft.Insights` on the pilot
  subscription (`Microsoft.Consumption` and `Microsoft.Resources` are already
  registered).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-pilot/management` with least-privilege RBAC (for the new daily-cap
  alert, the apply identity needs `Microsoft.Insights/actionGroups/write` and
  `Microsoft.Insights/scheduledQueryRules/write` on `rg-lz-pilot-management-aue`,
  and after apply assign `Log Analytics Reader` on `log-lz-pilot-aue` to the
  alert rule's system-assigned identity).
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
