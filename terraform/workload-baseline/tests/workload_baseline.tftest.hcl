mock_provider "azapi" {
  override_during = plan
}

variables {
  approved_log_workspace_ids = {
    workload = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
    platform = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
  repo                    = "example-app"
  environment             = "dev"
  archetype               = "static-web"
  subscription_id         = "00000000-0000-0000-0000-000000000001"
  owner_tag               = "platform"
  cost_centre_tag         = "cc-example-app"
  data_classification_tag = "public"
}

override_resource {
  override_during = plan
  target          = azapi_resource.workload_rg[0]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-example-app-dev-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.worker_storage[0]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-example-app-dev-aue/providers/Microsoft.Storage/storageAccounts/stexampledev001"
  }
}

run "disabled_by_default_creates_nothing" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.workload_rg) == 0 &&
      length(azapi_resource.static_site) == 0 &&
      length(azapi_resource.worker_storage) == 0 &&
      length(azapi_resource.worker_blob_diagnostics) == 0 &&
      output.resource_group_name == "rg-example-app-dev-aue"
    )
    error_message = "Default module state must create zero resources."
  }
}

run "static_web_archetype_applies_all_seven_tags_and_exception_region" {
  command = plan

  variables {
    enable_resources = true
    archetype        = "static-web"
  }

  assert {
    condition = (
      azapi_resource.workload_rg[0].name == "rg-example-app-dev-aue" &&
      azapi_resource.workload_rg[0].location == "australiaeast" &&
      azapi_resource.workload_rg[0].tags["org"] == "erritum-poc-ai" &&
      azapi_resource.workload_rg[0].tags["repo"] == "example-app" &&
      azapi_resource.workload_rg[0].tags["managed-by"] == "terraform" &&
      azapi_resource.workload_rg[0].tags["environment"] == "dev" &&
      azapi_resource.workload_rg[0].tags["cost-centre"] == "cc-example-app" &&
      azapi_resource.workload_rg[0].tags["data-classification"] == "public" &&
      azapi_resource.static_site[0].name == "stapp-example-app-dev" &&
      azapi_resource.static_site[0].location == "eastasia" &&
      length(azapi_resource.worker_storage) == 0
    )
    error_message = "static-web archetype must provision RG in australiaeast and Static Site in eastasia with all 7 tags."
  }
}

run "worker_archetype_creates_private_storage_and_normalized_diagnostics" {
  command = plan

  variables {
    enable_resources            = true
    archetype                   = "worker"
    worker_storage_account_name = "stexampledev001"
    log_analytics_workspace_id  = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }

  assert {
    condition = (
      azapi_resource.worker_storage[0].location == "australiaeast" &&
      azapi_resource.worker_storage[0].body.properties.allowBlobPublicAccess == false &&
      azapi_resource.worker_storage[0].body.properties.publicNetworkAccess == "Disabled" &&
      azapi_resource.worker_storage[0].body.properties.allowSharedKeyAccess == false &&
      azapi_resource.worker_storage[0].body.properties.minimumTlsVersion == "TLS1_2" &&
      length(azapi_resource.worker_blob_diagnostics[0].body.properties.logs) == 3 &&
      length(azapi_resource.worker_blob_diagnostics[0].body.properties.metrics) == 2 &&
      azapi_resource.worker_blob_diagnostics[0].body.properties.metrics[1].enabled == false &&
      length(azapi_resource.static_site) == 0
    )
    error_message = "worker archetype must enforce private-only Entra storage and ARM-normalized diagnostics."
  }
}

run "api_container_archetype_creates_tagged_rg_baseline" {
  command = plan

  variables {
    enable_resources = true
    archetype        = "api-container"
  }

  assert {
    condition = (
      length(azapi_resource.workload_rg) == 1 &&
      length(azapi_resource.static_site) == 0 &&
      length(azapi_resource.worker_storage) == 0
    )
    error_message = "api-container archetype must provision only the tagged baseline resource group."
  }
}

run "reject_reserved_tag_prefix" {
  command = plan

  variables {
    extra_tags = {
      azure_owner = "bad"
    }
  }

  expect_failures = [var.extra_tags]
}

run "reject_disallowed_region" {
  command = plan

  variables {
    location = "eastus"
  }

  expect_failures = [var.location]
}

run "reject_worker_without_storage_name" {
  command = plan

  variables {
    enable_resources           = true
    archetype                  = "worker"
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }

  expect_failures = [azapi_resource.worker_storage]
}

run "reject_worker_without_law" {
  command = plan

  variables {
    enable_resources            = true
    archetype                   = "worker"
    worker_storage_account_name = "stexampledev001"
  }

  expect_failures = [azapi_resource.worker_blob_diagnostics]
}

run "reject_worker_platform_law" {
  command = plan

  variables {
    enable_resources            = true
    archetype                   = "worker"
    worker_storage_account_name = "stexampledev001"
    log_analytics_workspace_id  = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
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

run "reject_unapproved_destination" {
  command = plan
  variables {
    approved_log_workspace_ids = null
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
  expect_failures = [var.log_analytics_workspace_id]
}

run "static_site_needs_no_logging_inputs" {
  command = plan
  variables {
    approved_log_workspace_ids = null
  }

}
