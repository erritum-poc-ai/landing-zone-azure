mock_provider "azapi" {
  override_during = plan
}

variables {
  approved_log_workspace_ids = {
    workload = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
    platform = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
  workload_resource_group_name = "rg-lz-example-workload-smoke-aue"
  tenant_id                    = "00000000-0000-0000-0000-000000000001"
  subscription_id              = "00000000-0000-0000-0000-000000000002"
  owner_tag                    = "platform-team"
  storage_account_name         = "stlzexamplesmoke001"
  log_analytics_workspace_id   = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
}

override_resource {
  override_during = plan
  target          = azapi_resource.workload_rg[0]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-workload-smoke-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.storage_account[0]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-workload-smoke-aue/providers/Microsoft.Storage/storageAccounts/stlzexamplesmoke001"
  }
}

run "disabled_by_default" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.workload_rg) == 0 &&
      length(azapi_resource.storage_account) == 0 &&
      length(azapi_resource.blob_diagnostics) == 0 &&
      output.workload_resource_group_name == null &&
      output.storage_account_id == null
    )
    error_message = "The smoke workload must remain disabled unless explicitly enabled."
  }
}

run "build_private_storage_smoke" {
  command = plan

  variables {
    enable_workload_smoke = true
  }

  assert {
    condition = (
      azapi_resource.workload_rg[0].type == "Microsoft.Resources/resourceGroups@2025-04-01" &&
      azapi_resource.workload_rg[0].name == "rg-lz-example-workload-smoke-aue" &&
      azapi_resource.workload_rg[0].location == "australiaeast" &&
      azapi_resource.workload_rg[0].tags["environment"] == "sandbox" &&
      azapi_resource.workload_rg[0].tags["cost-centre"] == "azure-platform" &&
      azapi_resource.workload_rg[0].tags["data-classification"] == "internal" &&
      azapi_resource.workload_rg[0].tags["org"] == "erritum-poc-ai" &&
      azapi_resource.workload_rg[0].tags["repo"] == "landing-zone-azure" &&
      azapi_resource.workload_rg[0].tags["managed-by"] == "terraform"
    )
    error_message = "Workload smoke resource group must be in australiaeast with required baseline tags."
  }

  assert {
    condition = (
      azapi_resource.storage_account[0].location == "australiaeast" &&
      azapi_resource.storage_account[0].body.kind == "StorageV2" &&
      azapi_resource.storage_account[0].body.sku.name == "Standard_LRS" &&
      azapi_resource.storage_account[0].body.properties.allowBlobPublicAccess == false &&
      azapi_resource.storage_account[0].body.properties.allowSharedKeyAccess == false &&
      azapi_resource.storage_account[0].body.properties.defaultToOAuthAuthentication == true &&
      azapi_resource.storage_account[0].body.properties.publicNetworkAccess == "Disabled" &&
      azapi_resource.storage_account[0].body.properties.supportsHttpsTrafficOnly == true &&
      azapi_resource.storage_account[0].body.properties.minimumTlsVersion == "TLS1_2" &&
      azapi_resource.storage_account[0].body.properties.networkAcls.defaultAction == "Deny" &&
      azapi_resource.storage_account[0].body.properties.networkAcls.bypass == "None" &&
      azapi_resource.storage_account[0].tags["environment"] == "sandbox" &&
      azapi_resource.storage_account[0].tags["cost-centre"] == "azure-platform" &&
      azapi_resource.storage_account[0].tags["data-classification"] == "internal"
    )
    error_message = "Smoke Storage Account must be private-only, Entra-only, HTTPS/TLS 1.2+, in australiaeast, with required baseline tags."
  }

  assert {
    condition = (
      azapi_resource.blob_diagnostics[0].parent_id == "${azapi_resource.storage_account[0].id}/blobServices/default" &&
      azapi_resource.blob_diagnostics[0].body.properties.workspaceId == var.log_analytics_workspace_id &&
      length(azapi_resource.blob_diagnostics[0].body.properties.logs) == 3 &&
      length(azapi_resource.blob_diagnostics[0].body.properties.metrics) == 1
    )
    error_message = "Blob diagnostic settings must send StorageRead/Write/Delete logs and Transaction metrics to workload Log Analytics."
  }
}

run "reject_disallowed_region" {
  command = plan

  variables {
    location = "eastus"
  }

  expect_failures = [var.location]
}

run "reject_invalid_storage_account_name" {
  command = plan

  variables {
    storage_account_name = "INVALID-NAME"
  }

  expect_failures = [var.storage_account_name]
}

run "reject_invalid_log_analytics_workspace_id" {
  command = plan

  variables {
    log_analytics_workspace_id = "not-a-workspace-id"
  }

  expect_failures = [var.log_analytics_workspace_id]
}

run "reject_platform_log_analytics_workspace" {
  command = plan

  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }

  expect_failures = [var.log_analytics_workspace_id]
}

run "reject_wrong_log_subscription" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/11111111-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
  expect_failures = [var.log_analytics_workspace_id]
}

run "reject_wrong_log_group" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-other-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
  expect_failures = [var.log_analytics_workspace_id]
}

run "accept_workspace_id_case_variation" {
  command = plan
  variables {
    log_analytics_workspace_id = "/SUBSCRIPTIONS/00000000-0000-0000-0000-000000000002/RESOURCEGROUPS/RG-LZ-EXAMPLE-MANAGEMENT-AUE/PROVIDERS/MICROSOFT.OPERATIONALINSIGHTS/WORKSPACES/LOG-LZ-EXAMPLE-AUE"
  }

}

run "reject_shared_destinations" {
  command = plan
  variables {
    approved_log_workspace_ids = {
      workload = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
      platform = "/SUBSCRIPTIONS/00000000-0000-0000-0000-000000000002/RESOURCEGROUPS/RG-LZ-EXAMPLE-MANAGEMENT-AUE/PROVIDERS/MICROSOFT.OPERATIONALINSIGHTS/WORKSPACES/LOG-LZ-EXAMPLE-AUE"
    }
  }
  expect_failures = [var.approved_log_workspace_ids]
}

run "reject_invalid_workload_resource_group_name" {
  command = plan
  variables {
    workload_resource_group_name = ""
  }
  expect_failures = [var.workload_resource_group_name]
}
