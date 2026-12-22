mock_provider "azapi" {
  override_during = plan
}

variables {
  tenant_id                  = "00000000-0000-0000-0000-000000000001"
  subscription_id            = "00000000-0000-0000-0000-000000000002"
  owner_tag                  = "platform-pilot"
  storage_account_name       = "stlzpstatebak0001"
  budget_start_date          = "2026-12-01"
  budget_alert_emails        = ["alerts@example.com"]
  log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-pilot-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-pilot-aue"
}

override_resource {
  override_during = plan
  target          = azapi_resource.backup_rg
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-pilot-state-backup-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.backup_storage_account
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-pilot-state-backup-aue/providers/Microsoft.Storage/storageAccounts/stlzpstatebak0001"
  }
}

run "build_immutable_private_backup_storage" {
  command = plan

  assert {
    condition = (
      azapi_resource.backup_rg.name == "rg-lz-pilot-state-backup-aue" &&
      azapi_resource.backup_rg.location == "australiaeast" &&
      azapi_resource.backup_rg.tags["environment"] == "pilot" &&
      azapi_resource.backup_rg.tags["cost-centre"] == "azure-pilot" &&
      azapi_resource.backup_rg.tags["data-classification"] == "restricted"
    )
    error_message = "Backup resource group must be in australiaeast with required pilot tags and restricted classification."
  }

  assert {
    condition = (
      azapi_resource.backup_storage_account.location == "australiaeast" &&
      azapi_resource.backup_storage_account.body.kind == "StorageV2" &&
      azapi_resource.backup_storage_account.body.sku.name == "Standard_LRS" &&
      azapi_resource.backup_storage_account.body.properties.allowBlobPublicAccess == false &&
      azapi_resource.backup_storage_account.body.properties.allowSharedKeyAccess == false &&
      azapi_resource.backup_storage_account.body.properties.defaultToOAuthAuthentication == true &&
      azapi_resource.backup_storage_account.body.properties.publicNetworkAccess == "Disabled" &&
      azapi_resource.backup_storage_account.body.properties.supportsHttpsTrafficOnly == true &&
      azapi_resource.backup_storage_account.body.properties.minimumTlsVersion == "TLS1_2" &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.enabled == true &&
      azapi_resource.backup_storage_account.body.properties.networkAcls.defaultAction == "Deny" &&
      azapi_resource.backup_storage_account.body.properties.networkAcls.bypass == "None"
    )
    error_message = "Backup Storage Account must be private-only, Entra-only, HTTPS/TLS 1.2+, version-level immutable, and default-deny."
  }

  assert {
    condition = (
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.immutabilityPeriodSinceCreationInDays == 90 &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.state == "Unlocked" &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.allowProtectedAppendWrites == false
    )
    error_message = "Backup blob versions must default to 90-day unlocked time-based retention with no protected appends."
  }

  assert {
    condition = (
      azapi_update_resource.blob_service_protection.body.properties.isVersioningEnabled == true &&
      azapi_update_resource.blob_service_protection.body.properties.deleteRetentionPolicy.enabled == true &&
      azapi_update_resource.blob_service_protection.body.properties.deleteRetentionPolicy.days == 30 &&
      azapi_update_resource.blob_service_protection.body.properties.containerDeleteRetentionPolicy.enabled == true &&
      azapi_update_resource.blob_service_protection.body.properties.containerDeleteRetentionPolicy.days == 30
    )
    error_message = "Blob service must enable versioning and 30-day blob/container soft delete."
  }

  assert {
    condition = (
      azapi_resource.backup_container.name == "tfstate-backups" &&
      azapi_resource.backup_container.body.properties.publicAccess == "None" &&
      azapi_resource.backup_container.body.properties.immutableStorageWithVersioning.enabled == true
    )
    error_message = "Backup container must disable public access and enable version-level immutability."
  }

  assert {
    condition = (
      azapi_resource.blob_diagnostics.parent_id == "${azapi_resource.backup_storage_account.id}/blobServices/default" &&
      azapi_resource.blob_diagnostics.body.properties.workspaceId == var.log_analytics_workspace_id &&
      length(azapi_resource.blob_diagnostics.body.properties.logs) == 3 &&
      [for metric in azapi_resource.blob_diagnostics.body.properties.metrics : metric.category if metric.enabled] == ["Transaction"]
    )
    error_message = "Backup blob diagnostics must route StorageRead/Write/Delete logs and Transaction metrics to central Log Analytics."
  }

  assert {
    condition = (
      azapi_resource.activity_log_diagnostics.parent_id == "/subscriptions/${var.subscription_id}" &&
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId == var.log_analytics_workspace_id &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if log.enabled] == [
        "Administrative", "Security", "ServiceHealth", "Alert", "Policy", "Autoscale",
      ]
    )
    error_message = "Backup subscription Activity Log must be routed to central Log Analytics."
  }

  assert {
    condition = (
      azapi_resource.monthly_budget.body.properties.amount == 10 &&
      azapi_resource.monthly_budget.body.properties.timePeriod.startDate == "2026-12-01T00:00:00Z" &&
      length(azapi_resource.monthly_budget.body.properties.notifications) == 4 &&
      azapi_resource.monthly_budget.body.properties.notifications.forecasted_100.thresholdType == "Forecasted"
    )
    error_message = "Backup subscription must have a 10-unit monthly budget with four notifications."
  }
}

run "reject_disallowed_region" {
  command = plan

  variables {
    location = "eastus"
  }

  expect_failures = [var.location]
}

run "reject_unsupported_sku" {
  command = plan

  variables {
    storage_sku_name = "Premium_LRS"
  }

  expect_failures = [var.storage_sku_name]
}

run "reject_short_soft_delete" {
  command = plan

  variables {
    soft_delete_retention_days = 3
  }

  expect_failures = [var.soft_delete_retention_days]
}

run "reject_invalid_storage_account_name" {
  command = plan

  variables {
    storage_account_name = "BAD-NAME"
  }

  expect_failures = [var.storage_account_name]
}

run "reject_short_immutability" {
  command = plan

  variables {
    immutability_period_days = 30
  }

  expect_failures = [var.immutability_period_days]
}

run "reject_shared_subscription" {
  command = plan

  variables {
    subscription_id = "00000000-0000-0000-0000-000000000003"
  }

  expect_failures = [var.subscription_id]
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
