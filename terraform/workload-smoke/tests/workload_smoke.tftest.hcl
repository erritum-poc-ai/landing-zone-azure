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

run "retired_by_default" {
  command = plan

  assert {
    condition     = !var.enable_workload_smoke && output.workload_resource_group_name == null && output.storage_account_id == null
    error_message = "Retired smoke outputs must stay empty."
  }
}

run "reject_activation" {
  command = plan
  variables {
    enable_workload_smoke = true
  }
  expect_failures = [output.workload_resource_group_name]
}

run "reject_disallowed_region" {
  command = plan

  variables {
    location = "eastus"
  }

  expect_failures = [output.workload_resource_group_name]
}

run "reject_invalid_storage_account_name" {
  command = plan

  variables {
    storage_account_name = "INVALID-NAME"
  }

  expect_failures = [output.storage_account_id]
}

run "reject_invalid_log_analytics_workspace_id" {
  command = plan

  variables {
    log_analytics_workspace_id = "not-a-workspace-id"
  }

  expect_failures = [output.storage_account_id]
}

run "reject_platform_log_analytics_workspace" {
  command = plan

  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }

  expect_failures = [output.storage_account_id]
}

run "reject_wrong_log_subscription" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/11111111-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
  expect_failures = [output.storage_account_id]
}

run "reject_wrong_log_group" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-other-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }
  expect_failures = [output.storage_account_id]
}
