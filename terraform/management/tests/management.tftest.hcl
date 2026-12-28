run "vault_audit_disabled_by_default" {
  command = plan
  assert {
    condition     = length(azapi_resource.stock_compare_dev_vault_audit) == 0
    error_message = "Vault logging must be opt-in."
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
      azapi_resource.stock_compare_dev_vault_audit[0].body.properties.workspaceId == azapi_resource.log_analytics.id &&
      join(",", [for log in azapi_resource.stock_compare_dev_vault_audit[0].body.properties.logs : log.category if log.enabled]) == "AuditEvent" &&
      !azapi_resource.stock_compare_dev_vault_audit[0].body.properties.metrics[0].enabled
    )
    error_message = "Route only dev vault audit events to the central workspace."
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
  tenant_id           = "00000000-0000-0000-0000-000000000001"
  subscription_id     = "00000000-0000-0000-0000-000000000002"
  owner_tag           = "platform-pilot"
  budget_amount       = 20
  budget_start_date   = "2026-12-01"
  budget_alert_emails = ["alerts@example.com"]
}

override_resource {
  override_during = plan
  target          = azapi_resource.management_rg
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-pilot-management-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.log_analytics
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-pilot-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-pilot-aue"
  }
}

run "build_management_baseline" {
  command = plan

  assert {
    condition = (
      azapi_resource.management_rg.name == "rg-lz-pilot-management-aue" &&
      azapi_resource.management_rg.location == "australiaeast" &&
      azapi_resource.management_rg.tags["environment"] == "pilot" &&
      azapi_resource.management_rg.tags["cost-centre"] == "azure-pilot" &&
      azapi_resource.management_rg.tags["data-classification"] == "internal" &&
      azapi_resource.management_rg.tags["org"] == "erritum-poc-ai" &&
      azapi_resource.management_rg.tags["repo"] == "landing-zone-azure" &&
      azapi_resource.management_rg.tags["managed-by"] == "terraform"
    )
    error_message = "Management resource group must be in australiaeast with all 7 ADR-0006 tags."
  }

  assert {
    condition = (
      azapi_resource.log_analytics.name == "log-lz-pilot-aue" &&
      azapi_resource.log_analytics.location == "australiaeast" &&
      azapi_resource.log_analytics.body.properties.sku.name == "PerGB2018" &&
      azapi_resource.log_analytics.body.properties.retentionInDays == 90 &&
      azapi_resource.log_analytics.body.properties.workspaceCapping.dailyQuotaGb == 0.5
    )
    error_message = "Log Analytics workspace must use PerGB2018, 90-day retention, and a 0.5 GB daily cap."
  }

  assert {
    condition = (
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId == azapi_resource.log_analytics.id &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if log.enabled] == [
        "Administrative", "Security", "ServiceHealth", "Alert", "Policy", "Autoscale", "ResourceHealth",
      ] &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if !log.enabled] == [
        "Recommendation",
      ]
    )
    error_message = "Subscription Activity Log diagnostics must include ResourceHealth and leave only Recommendation disabled."
  }

  assert {
    condition = (
      azapi_resource.monthly_budget.body.properties.category == "Cost" &&
      azapi_resource.monthly_budget.body.properties.timeGrain == "Monthly" &&
      azapi_resource.monthly_budget.body.properties.amount == 20 &&
      azapi_resource.monthly_budget.body.properties.timePeriod.startDate == "2026-12-01T00:00:00Z" &&
      length(keys(azapi_resource.monthly_budget.body.properties.notifications)) == 4 &&
      azapi_resource.monthly_budget.body.properties.notifications.forecasted_100_percent.thresholdType == "Forecasted" &&
      azapi_resource.monthly_budget.body.properties.notifications.forecasted_100_percent.threshold == 100 &&
      azapi_resource.monthly_budget.body.properties.notifications.forecasted_100_percent.enabled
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
      azapi_resource.production_budget[0].body.properties.notifications == azapi_resource.monthly_budget.body.properties.notifications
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
      strcontains(azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].query, "Usage") &&
      azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].operator == "GreaterThanOrEqual" &&
      azapi_resource.law_daily_cap_alert.body.properties.criteria.allOf[0].threshold == 0.4 &&
      length(azapi_resource.management_alert_action_group.body.properties.emailReceivers) == 1
    )
    error_message = "Daily cap alert must warn at 0.4 GB (80% of the 0.5 GB cap) via the management action group."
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
