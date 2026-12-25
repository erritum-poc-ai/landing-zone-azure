# Pilot management: central observability and budget alert

This root implements the Phase 1 `management` layer defined in the
[pilot design](../../docs/pilot-foundation-design.md):

- Resource group `rg-lz-pilot-management-aue` in `australiaeast` with required
  pilot tags (`owner`, `environment`, `cost-centre`, `data-classification`).
- Central Log Analytics workspace `log-lz-pilot-aue` (`PerGB2018`, 90-day
  retention, 0.5 GB daily safety cap).
- Subscription Activity Log diagnostic setting routing Administrative, Security,
  ServiceHealth, Alert, Policy, and Autoscale logs to `log-lz-pilot-aue`.
- Monthly Azure Consumption budget (`budget-lz-pilot-monthly`) with actual
  50%/80%/100% and forecasted 100% email notifications.
- A second budget (`budget-pucca-avatar-studio-dev-monthly`, alert only) scoped
  to `rg-pucca-avatar-studio-dev-aue`, with the same thresholds and recipients.
  The resource group must exist first.

## Prerequisites for a live plan

- Register `Microsoft.OperationalInsights` and `Microsoft.Insights` on the pilot
  subscription (`Microsoft.Consumption` and `Microsoft.Resources` are already
  registered).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-pilot/management` with least-privilege RBAC.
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
