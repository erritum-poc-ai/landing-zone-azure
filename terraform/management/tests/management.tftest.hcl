run "stock_compare_diagnostics_disabled_by_default" {
  command = plan
  assert {
    condition = (
      length(azapi_resource.stock_compare_dev_environment_logs) == 0 &&
      length(azapi_resource.stock_compare_dev_vault_audit) == 0 &&
      length(azapi_resource.stock_audit_logs) == 0 &&
      length(azapi_resource.stock_audit_cap_alert) == 0
    )
    error_message = "Stock Compare application and vault diagnostics must be opt-in."
  }
}

run "stock_compare_platform_owned_application_logs" {
  command = plan
  variables {
    enable_stock_compare_dev_diagnostics = true
  }
  assert {
    condition = (
      azapi_resource.stock_compare_dev_environment_logs[0].name == "diag-stock-dev-logs-to-workload-law" &&
      azapi_resource.stock_compare_dev_environment_logs[0].parent_id == "/subscriptions/${var.subscription_id}/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.App/managedEnvironments/cae-stock-compare-dev-aue" &&
      azapi_resource.stock_compare_dev_environment_logs[0].body.properties.workspaceId == azapi_resource.log_analytics.id &&
      azapi_resource.stock_compare_dev_environment_logs[0].body.properties.logAnalyticsDestinationType == "Dedicated" &&
      length(azapi_resource.stock_compare_dev_environment_logs[0].body.properties.logs) == 7 &&
      [for log in azapi_resource.stock_compare_dev_environment_logs[0].body.properties.logs : log.category if log.enabled] == [
        "ContainerAppConsoleLogs", "ContainerAppSystemLogs",
      ]
    )
    error_message = "Platform management must own the exact Stock Compare managed-environment log route and only its two approved categories."
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.stock_audit_logs
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-stock-audit-aue"
  }
}

run "vault_audit_only" {
  command = plan
  variables {
    stock_compare_dev_vault_name = "kv-example-dev"
  }
  assert {
    condition = (
      azapi_resource.stock_compare_dev_vault_audit[0].parent_id == "/subscriptions/${var.subscription_id}/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.KeyVault/vaults/kv-example-dev" &&
      azapi_resource.stock_compare_dev_vault_audit[0].body.properties.workspaceId == azapi_resource.stock_audit_logs[0].id &&
      azapi_resource.stock_audit_logs[0].id != azapi_resource.log_analytics.id &&
      azapi_resource.stock_audit_logs[0].body.properties.workspaceCapping.dailyQuotaGb == 0.5 &&
      azapi_resource.stock_audit_cap_alert[0].body.properties.scopes == [azapi_resource.stock_audit_logs[0].id] &&
      azapi_resource.stock_compare_dev_vault_audit[0].body.properties.workspaceId != azapi_resource.platform_log_analytics.id &&
      join(",", [for log in azapi_resource.stock_compare_dev_vault_audit[0].body.properties.logs : log.category if log.enabled]) == "AuditEvent" &&
      !azapi_resource.stock_compare_dev_vault_audit[0].body.properties.metrics[0].enabled
    )
    error_message = "Route only dev vault audit events to a separately capped audit workspace."
  }
}

run "reject_vault_path" {
  command = plan
  variables {
    stock_compare_dev_vault_name = "../another-vault"
  }
  expect_failures = [var.stock_compare_dev_vault_name]
}

mock_provider "azapi" {
  override_during = plan
}

variables {
  monthly_budget_name            = "budget-lz-example-monthly"
  platform_workspace_name        = "log-lz-example-platform-aue"
  workload_workspace_name        = "log-lz-example-aue"
  management_resource_group_name = "rg-lz-example-management-aue"
  tenant_id                      = "00000000-0000-0000-0000-000000000001"
  subscription_id                = "00000000-0000-0000-0000-000000000002"
  owner_tag                      = "platform-team"
  budget_amount                  = 20
  budget_start_date              = "2026-12-01"
  budget_alert_emails            = ["alerts@example.com"]
}

override_resource {
  override_during = plan
  target          = azapi_resource.management_rg
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.log_analytics
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.platform_log_analytics
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
}

run "build_management_baseline" {
  command = plan

  assert {
    condition = (
      azapi_resource.management_rg.name == "rg-lz-example-management-aue" &&
      azapi_resource.management_rg.location == "australiaeast" &&
      azapi_resource.management_rg.tags["environment"] == "pilot" &&
      azapi_resource.management_rg.tags["cost-centre"] == "azure-platform" &&
      azapi_resource.management_rg.tags["data-classification"] == "internal" &&
      azapi_resource.management_rg.tags["org"] == "erritum-poc-ai" &&
      azapi_resource.management_rg.tags["repo"] == "landing-zone-azure" &&
      azapi_resource.management_rg.tags["managed-by"] == "terraform"
    )
    error_message = "Management resource group must be in australiaeast with all 7 ADR-0006 tags."
  }

  assert {
    condition = (
      azapi_resource.log_analytics.name == "log-lz-example-aue" &&
      azapi_resource.log_analytics.location == "australiaeast" &&
      azapi_resource.log_analytics.body.properties.sku.name == "PerGB2018" &&
      azapi_resource.log_analytics.body.properties.retentionInDays == 90 &&
      azapi_resource.log_analytics.body.properties.workspaceCapping.dailyQuotaGb == 0.5
    )
    error_message = "Workload Log Analytics must retain its existing name, PerGB2018 SKU, 90-day retention, and isolated 0.5 GB cap."
  }

  assert {
    condition = (
      azapi_resource.platform_log_analytics.name == "log-lz-example-platform-aue" &&
      azapi_resource.platform_log_analytics.id != azapi_resource.log_analytics.id &&
      azapi_resource.platform_log_analytics.location == "australiaeast" &&
      azapi_resource.platform_log_analytics.body.properties.sku.name == "PerGB2018" &&
      azapi_resource.platform_log_analytics.body.properties.retentionInDays == 90 &&
      azapi_resource.platform_log_analytics.body.properties.workspaceCapping.dailyQuotaGb == 0.5 &&
      output.workload_log_analytics_workspace_id == azapi_resource.log_analytics.id &&
      output.platform_log_analytics_workspace_id == azapi_resource.platform_log_analytics.id
    )
    error_message = "Platform Log Analytics must be a distinct, independently capped workspace with stable workload and platform outputs."
  }

  assert {
    condition = (
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId == azapi_resource.platform_log_analytics.id &&
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId != azapi_resource.log_analytics.id &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if log.enabled] == [
        "Administrative", "Security", "ServiceHealth", "Alert", "Policy", "Autoscale", "ResourceHealth",
      ] &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if !log.enabled] == [
        "Recommendation",
      ]
    )
    error_message = "Subscription Activity Logs must use protected platform capacity, include ResourceHealth, and leave only Recommendation disabled."
  }

  assert {
    condition = (
      azapi_resource.monthly_budget[0].body.properties.category == "Cost" &&
      azapi_resource.monthly_budget[0].body.properties.timeGrain == "Monthly" &&
      azapi_resource.monthly_budget[0].body.properties.amount == 20 &&
      azapi_resource.monthly_budget[0].body.properties.timePeriod.startDate == "2026-12-01T00:00:00Z" &&
      length(keys(azapi_resource.monthly_budget[0].body.properties.notifications)) == 4 &&
      azapi_resource.monthly_budget[0].body.properties.notifications.forecasted_100_percent.thresholdType == "Forecasted" &&
      azapi_resource.monthly_budget[0].body.properties.notifications.forecasted_100_percent.threshold == 100 &&
      azapi_resource.monthly_budget[0].body.properties.notifications.forecasted_100_percent.enabled
    )
    error_message = "Monthly budget must configure Cost/Monthly with actual 50/80/100 and forecasted 100 alerts."
  }
}

run "production_disabled_by_default" {
  command = plan
  assert {
    condition     = length(azapi_resource.production_activity_log) == 0 && length(azapi_resource.production_budget) == 0
    error_message = "No production resources without explicit inputs."
  }
}

run "dedicated_production_monitoring" {
  command = plan
  variables {
    production_monitoring = {
      subscription_id = "00000000-0000-0000-0000-000000000003"
      monthly_amount  = 15
      start_date      = "2026-12-01"
    }
  }
  assert {
    condition = (
      azapi_resource.production_activity_log[0].parent_id == "/subscriptions/00000000-0000-0000-0000-000000000003" &&
      azapi_resource.production_budget[0].parent_id == azapi_resource.production_activity_log[0].parent_id &&
      azapi_resource.production_activity_log[0].body == azapi_resource.activity_log_diagnostics.body &&
      azapi_resource.production_budget[0].body.properties.amount == 15 &&
      azapi_resource.production_budget[0].body.properties.timePeriod.startDate == "2026-12-01T00:00:00Z" &&
      azapi_resource.production_budget[0].body.properties.notifications == azapi_resource.monthly_budget[0].body.properties.notifications
    )
    error_message = "Production must use a distinct scope, central diagnostics, its own amount and the shared notification routes."
  }
}

run "reject_shared_production_scope" {
  command = plan
  variables {
    production_monitoring = {
      subscription_id = "00000000-0000-0000-0000-000000000002"
      monthly_amount  = 15
      start_date      = "2026-12-01"
    }
  }
  expect_failures = [var.production_monitoring]
}

run "workload_budgets_and_law_cap_alert" {
  command = plan

  assert {
    condition = (
      endswith(azapi_resource.workload_budget["pucca-avatar-studio-dev"].parent_id, "/resourceGroups/rg-pucca-avatar-studio-dev-aue") &&
      azapi_resource.workload_budget["pucca-avatar-studio-dev"].body.properties.amount == 10 &&
      azapi_resource.workload_budget["pucca-avatar-studio-dev"].body.properties.timeGrain == "Monthly" &&
      length(keys(azapi_resource.workload_budget["pucca-avatar-studio-dev"].body.properties.notifications)) == 4
    )
    error_message = "Default workload_budgets must preserve pucca-avatar-studio-dev with its resource-group budget and four baseline alerts."
  }

  assert {
    condition = (
      azapi_resource.law_daily_cap_alert.body.properties.enabled == true &&
      azapi_resource.law_daily_cap_alert.body.properties.scopes == [azapi_resource.log_analytics.id] &&
      azapi_resource.platform_law_daily_cap_alert.body.properties.enabled == true &&
      azapi_resource.platform_law_daily_cap_alert.body.properties.scopes == [azapi_resource.platform_log_analytics.id] &&
      azapi_resource.platform_law_daily_cap_alert.body.properties.scopes != azapi_resource.law_daily_cap_alert.body.properties.scopes &&
      strcontains(azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].query, "Usage") &&
      strcontains(azapi_resource.platform_law_daily_cap_alert.body.properties.criteria.allOf[0].query, "Usage") &&
      azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].operator == "GreaterThanOrEqual" &&
      azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].threshold == 0.4 &&
      azapi_resource.platform_law_daily_cap_alert.body.properties.criteria.allOf[0].threshold == 0.4 &&
      length(azapi_resource.management_alert_action_group.body.properties.emailReceivers) == 1
    )
    error_message = "Independent workload and platform cap alerts must warn at 0.4 GB via the management action group."
  }
}

run "custom_workload_budgets_override" {
  command = plan

  variables {
    workload_budgets = {
      app-a-dev = {
        resource_group_name = "rg-app-a-dev-aue"
        amount              = 15
      }
      app-b-dev = {
        resource_group_name = "rg-app-b-dev-aue"
        amount              = 25
      }
    }
  }

  assert {
    condition = (
      length(azapi_resource.workload_budget) == 2 &&
      azapi_resource.workload_budget["app-a-dev"].body.properties.amount == 15 &&
      azapi_resource.workload_budget["app-b-dev"].body.properties.amount == 25
    )
    error_message = "Overriding workload_budgets must create one budget per map entry."
  }
}

run "reject_invalid_law_cap_threshold" {
  command = plan

  variables {
    law_daily_cap_alert_gb = 0.5
  }

  expect_failures = [var.law_daily_cap_alert_gb]
}

run "reject_disallowed_region" {
  command = plan

  variables {
    location = "eastus"
  }

  expect_failures = [var.location]
}

run "reject_invalid_budget_start_date" {
  command = plan

  variables {
    budget_start_date = "2026-12-15"
  }

  expect_failures = [var.budget_start_date]
}

run "reject_empty_alert_emails" {
  command = plan

  variables {
    budget_alert_emails = []
  }

  expect_failures = [var.budget_alert_emails]
}

run "reject_invalid_platform_workspace_name" {
  command = plan
  variables {
    platform_workspace_name = "LOG-LZ-EXAMPLE-AUE"
  }
  expect_failures = [var.platform_workspace_name]
}

run "no_parallel_budget_by_default" {
  command = plan
  assert {
    condition     = length(azapi_resource.parallel_monthly_budget) == 0
    error_message = "The original budget must remain the only subscription budget by default."
  }
}

run "overlap_subscription_budgets" {
  command = plan
  variables {
    parallel_monthly_budget = { name = "budget-lz-platform-monthly", start_date = "2027-01-01" }
    budget_amount           = 37
    budget_alert_emails     = ["first@example.com", "second@example.com"]
  }
  assert {
    condition = (
      azapi_resource.monthly_budget[0].name == var.monthly_budget_name &&
      azapi_resource.monthly_budget[0].body.properties.timePeriod.startDate == "2026-12-01T00:00:00Z" &&
      azapi_resource.parallel_monthly_budget[0].name == "budget-lz-platform-monthly" &&
      azapi_resource.parallel_monthly_budget[0].parent_id == azapi_resource.monthly_budget[0].parent_id &&
      azapi_resource.parallel_monthly_budget[0].body.properties.amount == 37 &&
      azapi_resource.parallel_monthly_budget[0].body.properties.timeGrain == "Monthly" &&
      azapi_resource.parallel_monthly_budget[0].body.properties.category == "Cost" &&
      azapi_resource.parallel_monthly_budget[0].body.properties.timePeriod.startDate == "2027-01-01T00:00:00Z" &&
      azapi_resource.parallel_monthly_budget[0].body.properties.notifications == azapi_resource.monthly_budget[0].body.properties.notifications
    )
    error_message = "Both budgets must cover the same subscription, costs, thresholds and recipients with independent start dates."
  }
}

run "reject_duplicate_subscription_budget" {
  command = plan
  variables {
    parallel_monthly_budget = { name = "BUDGET-LZ-EXAMPLE-MONTHLY", start_date = "2027-01-01" }
  }
  expect_failures = [var.parallel_monthly_budget]
}

run "reject_midmonth_parallel_budget" {
  command = plan
  variables {
    parallel_monthly_budget = { name = "budget-lz-platform-monthly", start_date = "2027-01-15" }
  }
  expect_failures = [var.parallel_monthly_budget]
}

run "monitoring_stage_off_by_default" {
  command = plan
  assert {
    condition = (
      length(azapi_resource.parallel_monitoring_rg) == 0 &&
      length(azapi_resource.parallel_logs) == 0 &&
      length(azapi_resource.parallel_action_group) == 0 &&
      length(azapi_resource.parallel_cap_alert) == 0
    )
    error_message = "Staging requires explicit opt-in."
  }
}

run "stage_monitoring_without_audit" {
  command = plan
  variables {
    stage_parallel_monitoring = true
  }
  assert {
    condition     = toset(keys(azapi_resource.parallel_logs)) == toset(["workload", "platform"]) && length(azapi_resource.parallel_cap_alert) == 2
    error_message = "Omit the additional audit workspace when the original is absent."
  }
}

run "stage_monitoring_preserves_live_routes" {
  command = plan
  variables {
    stage_parallel_monitoring            = true
    stock_compare_dev_vault_name         = "kv-example-dev"
    enable_stock_compare_dev_diagnostics = true
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_monitoring_rg[0]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue" }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_action_group[0]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.Insights/actionGroups/ag-lz-observability" }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["workload"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-workload-aue" }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["platform"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue" }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["audit"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-vault-audit-aue" }
  }
  assert {
    condition = (
      length(azapi_resource.parallel_logs) == 3 &&
      length(distinct([for log in azapi_resource.parallel_logs : log.name])) == 3 &&
      alltrue([for key, log in azapi_resource.parallel_logs :
        log.parent_id == azapi_resource.parallel_monitoring_rg[0].id &&
        log.body.properties.retentionInDays == 90 &&
        log.body.properties.workspaceCapping.dailyQuotaGb == 0.5 &&
        azapi_resource.parallel_cap_alert[key].identity[0].type == "SystemAssigned" &&
        !azapi_resource.parallel_cap_alert[key].body.properties.enabled &&
        azapi_resource.parallel_cap_alert[key].body.properties.scopes == [log.id] &&
        azapi_resource.parallel_cap_alert[key].body.properties.actions.actionGroups == [azapi_resource.parallel_action_group[0].id]
      ]) &&
      length(azapi_resource.stock_compare_dev_environment_mirror) == 0 &&
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId == azapi_resource.platform_log_analytics.id &&
      azapi_resource.stock_compare_dev_environment_logs[0].body.properties.workspaceId == azapi_resource.log_analytics.id &&
      azapi_resource.stock_compare_dev_vault_audit[0].body.properties.workspaceId == azapi_resource.stock_audit_logs[0].id &&
      output.platform_log_analytics_workspace_id == azapi_resource.platform_log_analytics.id &&
      output.workload_log_analytics_workspace_id == azapi_resource.log_analytics.id
    )
    error_message = "Keep all three log streams isolated, preserve live destinations and leave new rules inactive."
  }
}

run "reject_active_monitoring_group" {
  command = plan
  variables {
    stage_parallel_monitoring      = true
    management_resource_group_name = "RG-LZ-OBSERVABILITY-AUE"
  }
  expect_failures = [azapi_resource.parallel_monitoring_rg]
}

run "reject_active_workspace_name" {
  command = plan
  variables {
    stage_parallel_monitoring = true
    platform_workspace_name   = "LOG-LZ-WORKLOAD-AUE"
  }
  expect_failures = [azapi_resource.parallel_logs]
}

run "mirror_requires_original" {
  command = plan
  variables {
    mirror_stock_compare_dev_logs = true
    stage_parallel_monitoring     = true
  }
  expect_failures = [var.mirror_stock_compare_dev_logs]
}

run "mirror_requires_staging" {
  command = plan
  variables {
    mirror_stock_compare_dev_logs        = true
    enable_stock_compare_dev_diagnostics = true
  }
  expect_failures = [var.mirror_stock_compare_dev_logs]
}

run "mirror_only_dev_workload_logs" {
  command = plan
  variables {
    mirror_stock_compare_dev_logs        = true
    enable_stock_compare_dev_diagnostics = true
    stage_parallel_monitoring            = true
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["workload"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-workload-aue" }
  }
  assert {
    condition = (
      length(azapi_resource.stock_compare_dev_environment_mirror) == 1 &&
      azapi_resource.stock_compare_dev_environment_mirror[0].name == "diag-stock-dev-logs-to-observability" &&
      azapi_resource.stock_compare_dev_environment_mirror[0].parent_id == azapi_resource.stock_compare_dev_environment_logs[0].parent_id &&
      azapi_resource.stock_compare_dev_environment_mirror[0].body.properties.workspaceId == azapi_resource.parallel_logs["workload"].id &&
      azapi_resource.stock_compare_dev_environment_mirror[0].body.properties.logAnalyticsDestinationType == "Dedicated" &&
      azapi_resource.stock_compare_dev_environment_mirror[0].body.properties.logs == azapi_resource.stock_compare_dev_environment_logs[0].body.properties.logs &&
      azapi_resource.stock_compare_dev_environment_logs[0].body.properties.workspaceId == azapi_resource.log_analytics.id &&
      output.workload_log_analytics_workspace_id == azapi_resource.log_analytics.id
    )
    error_message = "Only the new copy may use the staged workload destination."
  }
}

run "vault_mirror_off_by_default" {
  command = plan
  variables {
    stage_parallel_monitoring    = true
    stock_compare_dev_vault_name = "kv-example-dev"
  }
  assert {
    condition     = length(azapi_resource.stock_compare_dev_vault_mirror) == 0 && length(azapi_resource.stock_compare_dev_vault_audit) == 1
    error_message = "Staging alone must keep only the original vault route."
  }
}

run "vault_mirror_requires_staging" {
  command = plan
  variables {
    mirror_stock_compare_dev_vault = true
    stock_compare_dev_vault_name   = "kv-example-dev"
  }
  expect_failures = [var.mirror_stock_compare_dev_vault]
}

run "vault_mirror_requires_vault" {
  command = plan
  variables {
    mirror_stock_compare_dev_vault = true
    stage_parallel_monitoring      = true
    stock_compare_dev_vault_name   = null
  }
  expect_failures = [var.mirror_stock_compare_dev_vault]
}

run "vault_mirror_is_audit_only" {
  command = plan
  variables {
    mirror_stock_compare_dev_vault = true
    stage_parallel_monitoring      = true
    stock_compare_dev_vault_name   = "kv-example-dev"
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["audit"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-vault-audit-aue" }
  }
  assert {
    condition = (
      azapi_resource.stock_compare_dev_vault_mirror[0].parent_id == azapi_resource.stock_compare_dev_vault_audit[0].parent_id &&
      azapi_resource.stock_compare_dev_vault_mirror[0].body.properties.workspaceId == azapi_resource.parallel_logs["audit"].id &&
      azapi_resource.stock_compare_dev_vault_audit[0].body.properties.workspaceId == azapi_resource.stock_audit_logs[0].id &&
      [for l in azapi_resource.stock_compare_dev_vault_mirror[0].body.properties.logs : l.category if l.enabled] == ["AuditEvent"] &&
      alltrue([for metric in azapi_resource.stock_compare_dev_vault_mirror[0].body.properties.metrics : !metric.enabled])
    )
    error_message = "Copy only AuditEvent to isolated audit logs while preserving the original destination."
  }
}

run "labels_disabled" {
  command = plan
  assert {
    condition     = length(azapi_resource_action.merge_platform_labels) == 0
    error_message = "No implicit tag requests."
  }
}

run "labels_reject_missing_owner" {
  command = plan
  variables {
    stage_parallel_monitoring    = true
    stock_compare_dev_vault_name = "kv-example-dev"
    stage_platform_labels        = true
  }
  expect_failures = [var.stage_platform_labels]
}

run "labels_merge_two_tags_only" {
  command = plan
  variables {
    stage_parallel_monitoring    = true
    stock_compare_dev_vault_name = "kv-example-dev"
    stage_platform_labels        = true
    next_owner_tag               = "example-team"
  }
  assert {
    condition = length(azapi_resource_action.merge_platform_labels) == 16 && alltrue([
      for item in azapi_resource_action.merge_platform_labels :
      item.when == "apply" && item.method == "PATCH" && item.type == "Microsoft.Resources/tags@2021-04-01" &&
      jsonencode(item.body) == jsonencode({ operation = "Merge", properties = { tags = { environment = "prod", owner = "example-team" } } })
    ])
    error_message = "Only environment and owner merges are allowed."
  }
}

run "isolated_route_destinations" {
  command = plan
  variables {
    stage_parallel_monitoring    = true
    diagnostic_mirrors           = ["activity", "production"]
    stock_compare_dev_vault_name = "kv-example-dev"
    production_monitoring = {
      subscription_id = "00000000-0000-0000-0000-000000000003"
      monthly_amount  = 15
      start_date      = "2026-12-01"
    }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["platform"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue" }
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.parallel_logs["audit"]
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-vault-audit-aue" }
  }
  assert {
    condition = length(azapi_resource.diagnostic_mirror) == 2 && alltrue([
      for key, route in azapi_resource.diagnostic_mirror :
      route.parent_id == local.mirror_sources[key].parent_id &&
      route.body.properties.logs == local.mirror_sources[key].body.properties.logs &&
      route.body.properties.workspaceId == azapi_resource.parallel_logs["platform"].id
    ])
    error_message = "Preserve sources, log categories, and protected log destination."
  }
}

run "reject_unknown_mirror" {
  command = plan
  variables {
    diagnostic_mirrors = ["unknown"]
  }
  expect_failures = [var.diagnostic_mirrors]
}

run "no_implicit_activity_mirrors" {
  command = plan
  variables {
    stage_parallel_monitoring = true
  }
  assert {
    condition     = length(azapi_resource.diagnostic_mirror) == 0
    error_message = "Never mirror Activity Logs by default."
  }
}

run "require_production_source" {
  command = plan
  variables {
    stage_parallel_monitoring = true
    diagnostic_mirrors        = ["production"]
    production_monitoring     = null
  }
  expect_failures = [var.diagnostic_mirrors]
}

run "only_selected_cap_alert_enabled" {
  command = plan
  variables {
    stage_parallel_monitoring  = true
    active_parallel_cap_alerts = ["workload"]
  }
  assert {
    condition     = azapi_resource.parallel_cap_alert["workload"].body.properties.enabled && !azapi_resource.parallel_cap_alert["platform"].body.properties.enabled && azapi_resource.law_daily_cap_alert.body.properties.enabled
    error_message = "Enable the selected rule only, retaining the original."
  }
}

run "reject_unstaged_alert" {
  command = plan
  variables {
    stage_parallel_monitoring  = false
    active_parallel_cap_alerts = ["platform"]
  }
  expect_failures = [var.active_parallel_cap_alerts]
}

run "reject_budget_retirement_without_replacement" {
  command = plan
  variables {
    retire_original_monthly_budget = true
  }
  expect_failures = [var.retire_original_monthly_budget]
}

run "retire_only_original_budget" {
  command = plan
  variables {
    parallel_monthly_budget        = { name = "budget-platform-replacement", start_date = "2027-01-01" }
    retire_original_monthly_budget = true
  }
  assert {
    condition     = length(azapi_resource.monthly_budget) == 0 && length(azapi_resource.parallel_monthly_budget) == 1 && length(keys(azapi_resource.parallel_monthly_budget[0].body.properties.notifications)) == 4
    error_message = "Keep all four replacement budget alerts."
  }
}
