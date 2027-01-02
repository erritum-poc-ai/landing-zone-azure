mock_provider "azapi" {
  override_during = plan
}

variables {
  approved_log_workspace_ids = {
    workload = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
    platform = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
  backup_resource_group_name = "rg-lz-example-state-backup-aue"
  workspace_bindings = {
    "azure-platform/governance"           = { id = "ws-test0", lineage = "example" }
    "azure-platform/management"           = { id = "ws-test1", lineage = "example" }
    "azure-platform/state-backup"         = { id = "ws-test2", lineage = "example" }
    "azure-platform/workload-smoke"       = { id = "ws-test3", lineage = "example" }
    "azure-platform/tag-smoke"            = { id = "ws-test4", lineage = "example" }
    "azure-platform/cloudflare-apps"      = { id = "ws-test5", lineage = "example" }
    "azure-platform/pucca-avatar-studio"  = { id = "ws-test6", lineage = "example" }
    "azure-platform/stock-compare-dev"    = { id = "ws-test7", lineage = "example" }
    "azure-platform/abs-explorer-staging" = { id = "ws-test8", lineage = "example" }
    "azure-platform/abs-explorer-prod"    = { id = "ws-test9", lineage = "example" }
    "lz-workloads/app-dev"                = { id = "ws-other", lineage = "example" }
  }

  tenant_id                  = "00000000-0000-0000-0000-000000000001"
  subscription_id            = "00000000-0000-0000-0000-000000000002"
  owner_tag                  = "example-platform-team"
  storage_account_name       = "stlzpstatebak0001"
  budget_start_date          = "2026-12-01"
  budget_alert_emails        = ["alerts@example.com"]
  log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
}

override_resource {
  override_during = plan
  target          = azapi_resource.backup_rg
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.backup_storage_account
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Storage/storageAccounts/stlzpstatebak0001"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.backup_vnet
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Network/virtualNetworks/vnet-lz-backup-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.job_nsg
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Network/networkSecurityGroups/nsg-lz-backup-job-aue"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.job_identity
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-lz-state-backup-job"
    output = {
      properties = {
        clientId    = "00000000-0000-0000-0000-000000000004"
        principalId = "00000000-0000-0000-0000-000000000005"
      }
    }
  }
}

run "build_immutable_restricted_backup_storage" {
  command = plan

  assert {
    condition = (
      local.platform_alert_import_id == "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Insights/scheduledQueryRules/alert-lz-state-backup-platform-missing?api-version=2023-12-01" &&
      azapi_resource.backup_rg.name == "rg-lz-example-state-backup-aue" &&
      azapi_resource.backup_rg.location == "australiaeast" &&
      azapi_resource.backup_rg.tags["environment"] == "pilot" &&
      azapi_resource.backup_rg.tags["cost-centre"] == "azure-platform" &&
      azapi_resource.backup_rg.tags["data-classification"] == "restricted" &&
      azapi_resource.backup_rg.tags["org"] == "erritum-poc-ai" &&
      azapi_resource.backup_rg.tags["repo"] == "landing-zone-azure" &&
      azapi_resource.backup_rg.tags["managed-by"] == "terraform"
    )
    error_message = "Backup resource group must be in australiaeast with all 7 ADR-0006 tags and restricted classification."
  }

  assert {
    condition = (
      azapi_resource.backup_storage_account.location == "australiaeast" &&
      azapi_resource.backup_storage_account.body.kind == "StorageV2" &&
      azapi_resource.backup_storage_account.body.sku.name == "Standard_LRS" &&
      azapi_resource.backup_storage_account.body.properties.allowBlobPublicAccess == false &&
      azapi_resource.backup_storage_account.body.properties.allowSharedKeyAccess == false &&
      azapi_resource.backup_storage_account.body.properties.defaultToOAuthAuthentication == true &&
      azapi_resource.backup_storage_account.body.properties.publicNetworkAccess == "Enabled" &&
      azapi_resource.backup_storage_account.body.properties.supportsHttpsTrafficOnly == true &&
      azapi_resource.backup_storage_account.body.properties.minimumTlsVersion == "TLS1_2" &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.enabled == true &&
      azapi_resource.backup_storage_account.body.properties.networkAcls.defaultAction == "Deny" &&
      azapi_resource.backup_storage_account.body.properties.networkAcls.bypass == "None" &&
      [for rule in azapi_resource.backup_storage_account.body.properties.networkAcls.virtualNetworkRules : rule.id] == ["${azapi_resource.backup_vnet.id}/subnets/snet-backup-job", "${azapi_resource.backup_vnet.id}/subnets/snet-backup-aca"]
    )
    error_message = "Backup Storage Account must be Entra-only, HTTPS/TLS 1.2+, version-level immutable, default-deny and open only to the job subnet."
  }

  assert {
    condition = (
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.immutabilityPeriodSinceCreationInDays == 90 &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.state == "Locked" &&
      azapi_resource.backup_storage_account.body.properties.immutableStorageWithVersioning.immutabilityPolicy.allowProtectedAppendWrites == false
    )
    error_message = "Backup blob versions must use 90-day locked time-based retention with no protected appends."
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
    error_message = "Backup blob diagnostics must route StorageRead/Write/Delete logs and Transaction metrics to protected platform Log Analytics."
  }

  assert {
    condition = (
      azapi_resource.activity_log_diagnostics.parent_id == "/subscriptions/${var.subscription_id}" &&
      azapi_resource.activity_log_diagnostics.body.properties.workspaceId == var.log_analytics_workspace_id &&
      [for log in azapi_resource.activity_log_diagnostics.body.properties.logs : log.category if log.enabled] == [
        "Administrative", "Security", "ServiceHealth", "Alert", "Policy", "Autoscale",
      ]
    )
    error_message = "Backup subscription Activity Log must be routed to protected platform Log Analytics."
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

run "build_locked_down_backup_job" {
  command = plan

  assert {
    condition = (
      azapi_resource.backup_vnet.body.properties.subnets[0].properties.delegations[0].properties.serviceName == "Microsoft.App/environments" &&
      azapi_resource.backup_vnet.body.properties.subnets[0].properties.addressPrefix == "10.20.0.0/27" &&
      [for endpoint in azapi_resource.backup_vnet.body.properties.subnets[0].properties.serviceEndpoints : endpoint.service] == ["Microsoft.KeyVault", "Microsoft.Storage"] &&
      azapi_resource.backup_vnet.body.properties.subnets[0].properties.networkSecurityGroup.id == azapi_resource.job_nsg.id
    )
    error_message = "The job subnet must be a protected, delegated /27 with Storage and Key Vault service endpoints."
  }

  assert {
    condition = (
      azapi_resource.key_vault.body.properties.enableRbacAuthorization == true &&
      azapi_resource.key_vault.body.properties.enablePurgeProtection == true &&
      azapi_resource.key_vault.body.properties.networkAcls.defaultAction == "Deny" &&
      azapi_resource.key_vault.body.properties.networkAcls.bypass == "None" &&
      [for rule in azapi_resource.key_vault.body.properties.networkAcls.virtualNetworkRules : rule.id] == [lower("${azapi_resource.backup_vnet.id}/subnets/snet-backup-job"), lower("${azapi_resource.backup_vnet.id}/subnets/snet-backup-aca")]
    )
    error_message = "The token vault must use RBAC and purge protection and allow only the two backup subnets."
  }

  assert {
    condition = (
      azapi_resource.host_storage_account.body.properties.allowSharedKeyAccess == false &&
      azapi_resource.host_storage_account.body.properties.allowBlobPublicAccess == false &&
      azapi_resource.host_storage_account.body.properties.networkAcls.defaultAction == "Deny" &&
      length(azapi_resource.host_storage_account.body.properties.networkAcls.virtualNetworkRules) == 1 &&
      azapi_resource.package_storage_account.name != azapi_resource.host_storage_account.name &&
      azapi_resource.package_versions.body.properties.isVersioningEnabled &&
      strcontains(azapi_resource.backup_job.body.properties.functionAppConfig.deployment.storage.value, azapi_resource.package_storage_account.name) &&
      azapi_resource.host_storage_account.name != var.storage_account_name &&
      can(regex("^stlzbkfn[0-9a-f]{10}$", azapi_resource.host_storage_account.name))
    )
    error_message = "Function host storage must be separate, keyless and open only to the job subnet."
  }

  assert {
    condition = (
      azapi_resource.job_plan.body.sku.name == "FC1" &&
      azapi_resource.backup_job.body.properties.httpsOnly == true &&
      azapi_resource.backup_job.body.properties.virtualNetworkSubnetId == "${azapi_resource.backup_vnet.id}/subnets/snet-backup-job" &&
      azapi_resource.backup_job.body.properties.functionAppConfig.runtime.name == "python" &&
      azapi_resource.backup_job.body.properties.functionAppConfig.runtime.version == "3.13" &&
      azapi_resource.backup_job.body.properties.functionAppConfig.scaleAndConcurrency.instanceMemoryMB == 512 &&
      azapi_resource.backup_job.body.properties.functionAppConfig.scaleAndConcurrency.maximumInstanceCount == 1 &&
      azapi_resource.backup_job.body.properties.functionAppConfig.deployment.storage.authentication.type == "UserAssignedIdentity" &&
      [for policy in azapi_update_resource.job_basic_auth_off : policy.body.properties.allow] == [false, false]
    )
    error_message = "The job must be a VNet-integrated Python 3.13 Flex Consumption app with identity-only deployment."
  }

  assert {
    condition = (
      toset([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.name]) == toset([
        "AzureWebJobsStorage__accountName", "AzureWebJobsStorage__credential", "AzureWebJobsStorage__clientId",
        "AZURE_CLIENT_ID", "BACKUP_BLOB_ENDPOINT", "BACKUP_CONTAINER", "HCP_TOKEN_SECRET_URI",
        "HCP_ORGANIZATION", "HCP_PROJECT", "WORKSPACE_BINDINGS", "EXPECTED_WORKSPACES", "PLATFORM_WORKSPACES",
        "EXPORT_SUBSCRIPTION_IDS", "EXPORT_APP_NAME_PREFIX",
      ]) &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "EXPORT_SUBSCRIPTION_IDS"]) == "00000000-0000-0000-0000-000000000003,00000000-0000-0000-0000-000000000002" &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "EXPECTED_WORKSPACES"]) == jsonencode(var.expected_workspaces) &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "PLATFORM_WORKSPACES"]) == jsonencode(var.platform_workspaces)
    )
    error_message = "The job must receive exactly its documented settings, explicit inventory and trust-scope routing."
  }

  assert {
    condition = (
      azapi_resource.key_vault_diagnostics.body.properties.workspaceId == var.log_analytics_workspace_id &&
      azapi_resource.job_diagnostics.body.properties.workspaceId == var.log_analytics_workspace_id &&
      length(azapi_resource.job_diagnostics.body.properties.logs) == 4 &&
      [for log in azapi_resource.job_diagnostics.body.properties.logs : log.category if log.enabled] == ["FunctionAppLogs"]
    )
    error_message = "Backup vault and function diagnostics must use protected platform Log Analytics, with only FunctionAppLogs enabled for the function."
  }

  assert {
    condition = (
      length(azapi_resource.missing_backup_alert) == 0 &&
      azapi_resource.platform_missing_backup_alert.body.properties.enabled == true &&
      azapi_resource.platform_missing_backup_alert.body.properties.scopes == [var.log_analytics_workspace_id] &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, "ago(26h)") &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, "/tfstate-backups/runs/") &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, "-platform.json") &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, "-workload.json") &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, "dcount(Scope)") &&
      strcontains(azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].query, var.storage_account_name) &&
      azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].operator == "LessThan" &&
      azapi_resource.platform_missing_backup_alert.body.properties.criteria.allOf[0].threshold == 2 &&
      length(azapi_resource.alert_action_group.body.properties.emailReceivers) == 1
    )
    error_message = "The aggregate alert must require complete records from both isolated scopes within 26 hours."
  }

  assert {
    condition = (
      azapi_resource.missing_workspace_backup_alert.body.properties.enabled == true &&
      azapi_resource.missing_workspace_backup_alert.body.properties.scopes == [var.log_analytics_workspace_id] &&
      strcontains(azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].query, "ExpectedWorkspaces = datatable") &&
      strcontains(azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].query, "\"azure-platform\", \"governance\"") &&
      strcontains(azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].query, "/tfstate-backups/workspace-runs/") &&
      strcontains(azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].query, "Status == \"copied\"") &&
      strcontains(azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].query, "join kind=leftanti") &&
      azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].operator == "GreaterThan" &&
      azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].threshold == 0 &&
      [for d in azapi_resource.missing_workspace_backup_alert.body.properties.criteria.allOf[0].dimensions : d.name] == ["Project", "Workspace"] &&
      azapi_resource.missing_workspace_backup_alert.body.properties.actions.actionGroups == [azapi_resource.alert_action_group.id]
    )
    error_message = "The workspace alert must compare successful per-workspace writes with the explicit expected inventory."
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

run "reject_workload_log_workspace" {
  command = plan

  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"
  }

  expect_failures = [var.log_analytics_workspace_id]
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

run "support_multiple_hcp_projects_and_prefixes" {
  command = plan

  variables {
    hcp_projects = ["azure-platform", "lz-workloads"]
    expected_workspaces = {
      azure-platform = ["governance", "management"]
      lz-workloads   = ["app-dev"]
    }
    platform_workspaces = {
      azure-platform = ["governance", "management"]
      lz-workloads   = []
    }
    export_app_name_prefixes = ["app-azure-platform-", "app-lz-"]
  }

  assert {
    condition = (
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "HCP_PROJECT"]) == "azure-platform,lz-workloads" &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "EXPECTED_WORKSPACES"]) == jsonencode(var.expected_workspaces) &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "PLATFORM_WORKSPACES"]) == jsonencode(var.platform_workspaces) &&
      one([for setting in azapi_resource.backup_job.body.properties.siteConfig.appSettings : setting.value if setting.name == "EXPORT_APP_NAME_PREFIX"]) == "app-azure-platform-,app-lz-"
    )
    error_message = "Multiple projects must preserve inventory, routing and Entra export settings."
  }
}

run "reject_empty_hcp_projects" {
  command = plan

  variables {
    hcp_projects = []
  }

  expect_failures = [var.hcp_projects]
}

run "reject_missing_project_inventory" {
  command = plan

  variables {
    hcp_projects = ["azure-platform", "lz-workloads"]
  }

  expect_failures = [var.expected_workspaces]
}

run "reject_platform_name_missing_from_inventory" {
  command = plan

  variables {
    expected_workspaces = {
      azure-platform = ["management", "state-backup"]
    }
  }

  expect_failures = [var.platform_workspaces]
}

override_resource {
  override_during = plan
  target          = azapi_resource.alert_action_group
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Insights/actionGroups/ag-backup"
  }
}

run "reject_unbound_inventory" {
  command = plan
  variables { workspace_bindings = {} }
  expect_failures = [var.workspace_bindings]
}

run "audit_storage_mutations_only" {
  command = plan

  assert {
    condition = alltrue([
      for key in ["coordination", "packages"] :
      { for log in azapi_resource.storage_write_audit[key].body.properties.logs : log.category => log.enabled } == {
        StorageWrite  = true
        StorageDelete = true
        StorageRead   = false
      }
    ])
    error_message = "Package and host audits must capture writes and deletes and leave reads disabled."
  }
}

run "disable_only_the_retained_legacy_alert" {
  command = plan
  variables {
    retain_legacy_backup_alert = true
  }

  assert {
    condition = (
      azapi_resource.missing_backup_alert[0].name == "alert-lz-state-backup-missing" &&
      !azapi_resource.missing_backup_alert[0].body.properties.enabled &&
      azapi_resource.missing_backup_alert[0].identity[0].type == "SystemAssigned" &&
      azapi_resource.missing_backup_alert[0].body.properties.actions.actionGroups == [azapi_resource.alert_action_group.id] &&
      azapi_resource.missing_backup_alert[0].body.properties.scopes == ["/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-aue"] &&
      azapi_resource.missing_backup_alert[0].body.properties.criteria.allOf[0].threshold == 1 &&
      azapi_resource.platform_missing_backup_alert.name == "alert-lz-state-backup-platform-missing" &&
      azapi_resource.platform_missing_backup_alert.body.properties.scopes == [var.log_analytics_workspace_id] &&
      azapi_resource.platform_missing_backup_alert.body.properties.enabled &&
      azapi_resource.missing_workspace_backup_alert.body.properties.enabled &&
      azapi_resource.alert_action_group.body.properties.enabled
    )
    error_message = "Keep the disabled legacy rule and identity while both replacement alerts and their notification group remain enabled."
  }
}

run "allow_explicit_legacy_alert_rollback" {
  command = plan
  variables {
    retain_legacy_backup_alert = true
    enable_legacy_backup_alert = true
  }
  assert {
    condition = (
      azapi_resource.missing_backup_alert[0].body.properties.enabled &&
      azapi_resource.platform_missing_backup_alert.body.properties.enabled &&
      azapi_resource.missing_workspace_backup_alert.body.properties.enabled
    )
    error_message = "Re-enabling the retained rule must preserve both platform alerts."
  }
}

run "reject_legacy_rollback_without_retained_rule" {
  command = plan
  variables {
    enable_legacy_backup_alert = true
  }
  expect_failures = [var.enable_legacy_backup_alert]
}

run "preserve_rollback_and_separate_jobs" {
  command = plan
  variables {
    retain_rollback_package = true
  }
  assert {
    condition = (
      azapi_resource.backup_job.body.properties.functionAppConfig.deployment.storage.value == "https://${azapi_resource.host_storage_account.name}.blob.core.windows.net/app-package" &&
      azapi_resource.backup_job.body.properties.functionAppConfig.deployment.storage.type == "BlobContainer" &&
      azapi_resource.backup_job.body.properties.functionAppConfig.deployment.storage.authentication.userAssignedIdentityResourceId == "/subscriptions/00000000-0000-0000-0000-000000000002/resourcegroups/rg-lz-example-state-backup-aue/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-lz-state-backup-job" &&
      length(azapi_resource.backup_vnet.body.properties.subnets) == 2 &&
      azapi_resource.backup_vnet.body.properties.subnets[1].properties.addressPrefix == "10.20.0.32/27" &&
      azapi_resource.backup_vnet.body.properties.subnets[1].properties.delegations[0].properties.serviceName == "Microsoft.App/environments" &&
      azapi_resource.backup_vnet.body.properties.subnets[1].properties.networkSecurityGroup.id == azapi_resource.job_nsg.id &&
      [for endpoint in azapi_resource.backup_vnet.body.properties.subnets[1].properties.serviceEndpoints : endpoint.service] == ["Microsoft.KeyVault", "Microsoft.Storage"]
    )
    error_message = "Keep the rollback Function intact and delegate a separate protected subnet to Container Apps."
  }
}

run "administration_overlay" {
  command = plan
  variables {
    administration_bindings = {
      cloudflare-credentials = { id = "ws-testCF", lineage = "line-a" }
      github-admin           = { id = "ws-testGH", lineage = null }
    }
  }
  assert {
    condition = (
      local.backup_projects == tolist(["azure-platform", "platform-administration"]) &&
      local.backup_inventory["azure-platform"] == var.expected_workspaces["azure-platform"] &&
      local.backup_platform["platform-administration"] == tolist(["cloudflare-credentials", "github-admin"]) &&
      local.backup_bindings["platform-administration/cloudflare-credentials"].lineage == "line-a" &&
      strcontains(local.missing_workspace_query, "ws-testCF") && strcontains(local.missing_workspace_query, "ws-testGH") &&
      strcontains(local.missing_workspace_query, "awaiting-first-state")
    )
    error_message = "Extend platform routing, pinned bindings and alert coverage together."
  }
}
run "reject_admin_id_collision" {
  command = plan
  variables {
    administration_bindings = {
      cloudflare-credentials = { id = "ws-test0", lineage = "line-a" }
      github-admin           = { id = "ws-testGH", lineage = "line-b" }
    }
  }
  expect_failures = [var.administration_bindings]
}
run "reject_missing_credentials_lineage" {
  command = plan
  variables {
    administration_bindings = {
      cloudflare-credentials = { id = "ws-testCF", lineage = null }
      github-admin           = { id = "ws-testGH", lineage = "line-b" }
    }
  }
  expect_failures = [var.administration_bindings]
}

run "both_administration_states_required_after_initialisation" {
  command = plan
  variables {
    administration_bindings = {
      cloudflare-credentials = { id = "ws-testCF", lineage = "line-a" }
      github-admin           = { id = "ws-testGH", lineage = "line-b" }
    }
  }
  assert {
    condition = (
      !strcontains(local.missing_workspace_query, "awaiting-first-state") &&
      jsondecode(local.job_app_settings.WORKSPACE_BINDINGS)["platform-administration/github-admin"].lineage == "line-b" &&
      jsondecode(local.job_app_settings.EXPECTED_WORKSPACES)["platform-administration"][1] == "github-admin"
    )
    error_message = "Require copies once github-admin has a lineage."
  }
}

run "original_function_before_operator_release" {
  state_key = "receipt"
  command   = apply
  variables {
    expected_workspaces     = { azure-platform = ["governance"] }
    platform_workspaces     = { azure-platform = ["governance"] }
    retain_rollback_package = true
  }
}

run "reject_unverified_inventory_change" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces     = { azure-platform = ["governance"] }
    platform_workspaces     = { azure-platform = ["governance"] }
    retain_rollback_package = true
    administration_bindings = {
      cloudflare-credentials = { id = "ws-testCF", lineage = "line-a" }
      github-admin           = { id = "ws-testGH", lineage = null }
    }
  }
  expect_failures = [azapi_resource.backup_job]
}

run "reject_partial_operator_receipt" {
  command = plan
  variables {
    expected_workspaces       = { azure-platform = ["governance"] }
    platform_workspaces       = { azure-platform = ["governance"] }
    retain_rollback_package   = true
    verified_inventory_hashes = { HCP_PROJECT = sha256("azure-platform") }
  }
  expect_failures = [azapi_resource.backup_job]
}

run "verified_operator_release" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces     = { azure-platform = ["governance"] }
    platform_workspaces     = { azure-platform = ["governance"] }
    retain_rollback_package = true
    administration_bindings = {
      cloudflare-credentials = { id = "ws-testCF", lineage = "line-a" }
      github-admin           = { id = "ws-testGH", lineage = null }
    }
    verified_inventory_hashes = {
      HCP_PROJECT = sha256("azure-platform,platform-administration")
      EXPECTED_WORKSPACES = sha256(jsonencode(merge({ azure-platform = ["governance"] }, {
        platform-administration = ["cloudflare-credentials", "github-admin"]
      })))
      PLATFORM_WORKSPACES = sha256(jsonencode(merge({ azure-platform = ["governance"] }, {
        platform-administration = ["cloudflare-credentials", "github-admin"]
      })))
      WORKSPACE_BINDINGS = sha256(jsonencode(merge(var.workspace_bindings, {
        "platform-administration/cloudflare-credentials" = { id = "ws-testCF", lineage = "line-a" }
        "platform-administration/github-admin"           = { id = "ws-testGH", lineage = null }
      })))
    }
  }
  assert {
    condition = (
      azapi_resource.backup_job.body.properties.siteConfig.appSettings[10].value == "azure-platform" &&
      local.job_app_settings.HCP_PROJECT == "azure-platform,platform-administration" &&
      strcontains(local.missing_workspace_query, "ws-testCF")
    )
    error_message = "Avoid a site write while retaining the intended inventory for alerts."
  }
}


run "reject_unverified_export_filter_change" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces      = { azure-platform = ["governance"] }
    platform_workspaces      = { azure-platform = ["governance"] }
    retain_rollback_package  = true
    export_app_name_prefixes = ["app-azure-platform-", "example-dev-plan", "example-dev-apply"]
  }
  expect_failures = [azapi_resource.backup_job]
}

run "reject_export_receipt_without_inventory" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces           = { azure-platform = ["governance"] }
    platform_workspaces           = { azure-platform = ["governance"] }
    retain_rollback_package       = true
    export_app_name_prefixes      = ["app-azure-platform-", "example-dev-plan"]
    verified_export_prefix_sha256 = sha256("app-azure-platform-,example-dev-plan")
  }
  expect_failures = [azapi_resource.backup_job]
}


run "reject_stale_export_filter_receipt" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces           = { azure-platform = ["governance"] }
    platform_workspaces           = { azure-platform = ["governance"] }
    retain_rollback_package       = true
    export_app_name_prefixes      = ["app-azure-platform-", "example-dev-plan", "example-dev-apply"]
    verified_export_prefix_sha256 = sha256("app-azure-platform-,example-dev-plan")
    verified_inventory_hashes = {
      HCP_PROJECT         = sha256("azure-platform")
      EXPECTED_WORKSPACES = sha256(jsonencode({ azure-platform = ["governance"] }))
      PLATFORM_WORKSPACES = sha256(jsonencode({ azure-platform = ["governance"] }))
      WORKSPACE_BINDINGS  = sha256(jsonencode(var.workspace_bindings))
    }
  }
  expect_failures = [azapi_resource.backup_job]
}


run "verified_export_filter_release" {
  state_key = "receipt"
  command   = plan
  variables {
    expected_workspaces           = { azure-platform = ["governance"] }
    platform_workspaces           = { azure-platform = ["governance"] }
    retain_rollback_package       = true
    export_app_name_prefixes      = ["app-azure-platform-", "example-dev-plan", "example-dev-apply"]
    verified_export_prefix_sha256 = sha256("app-azure-platform-,example-dev-plan,example-dev-apply")
    verified_inventory_hashes = {
      HCP_PROJECT         = sha256("azure-platform")
      EXPECTED_WORKSPACES = sha256(jsonencode({ azure-platform = ["governance"] }))
      PLATFORM_WORKSPACES = sha256(jsonencode({ azure-platform = ["governance"] }))
      WORKSPACE_BINDINGS  = sha256(jsonencode(var.workspace_bindings))
    }
  }
  assert {
    condition = (
      azapi_resource.backup_job.body.properties.siteConfig.appSettings[7].name == "EXPORT_APP_NAME_PREFIX" &&
      azapi_resource.backup_job.body.properties.siteConfig.appSettings[7].value == "app-azure-platform-" &&
      local.job_app_settings.EXPORT_APP_NAME_PREFIX == "app-azure-platform-,example-dev-plan,example-dev-apply"
    )
    error_message = "Retain the cached Function body and verify the new operator release separately."
  }
}

override_resource {
  override_during = apply
  target          = azapi_resource.key_vault
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.KeyVault/vaults/testkey"
  }
}

override_resource {
  override_during = apply
  target          = azapi_resource.package_storage_account
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Storage/storageAccounts/testpackage"
  }
}

override_resource {
  override_during = apply
  target          = azapi_resource.host_storage_account
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Storage/storageAccounts/testhost"
  }
}

override_resource {
  override_during = apply
  target          = azapi_resource.backup_job
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Web/sites/testbackup"
  }
}

run "reject_wrong_log_subscription" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/11111111-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
  expect_failures = [var.log_analytics_workspace_id]
}

run "reject_wrong_log_group" {
  command = plan
  variables {
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-other-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
  }
  expect_failures = [var.log_analytics_workspace_id]
}

run "accept_workspace_id_case_variation" {
  command = plan
  variables {
    log_analytics_workspace_id = "/SUBSCRIPTIONS/00000000-0000-0000-0000-000000000003/RESOURCEGROUPS/RG-LZ-EXAMPLE-MANAGEMENT-AUE/PROVIDERS/MICROSOFT.OPERATIONALINSIGHTS/WORKSPACES/LOG-LZ-EXAMPLE-PLATFORM-AUE"
  }

}

run "reject_shared_destinations" {
  command = plan
  variables {
    approved_log_workspace_ids = {
      workload = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
      platform = "/SUBSCRIPTIONS/00000000-0000-0000-0000-000000000003/RESOURCEGROUPS/RG-LZ-EXAMPLE-MANAGEMENT-AUE/PROVIDERS/MICROSOFT.OPERATIONALINSIGHTS/WORKSPACES/LOG-LZ-EXAMPLE-PLATFORM-AUE"
    }
  }
  expect_failures = [var.approved_log_workspace_ids]
}

run "reject_invalid_backup_resource_group_name" {
  command = plan
  variables {
    backup_resource_group_name = ""
  }
  expect_failures = [var.backup_resource_group_name]
}

run "tag_merge_is_opt_in" {
  command = plan
  assert {
    condition     = length(azapi_resource_action.merge_backup_cost_centre) == 0
    error_message = "Normal plans must never run tag actions."
  }
}

run "isolate_cost_centre_merge" {
  command = plan
  variables {
    retain_legacy_backup_alert  = true
    cost_centre_tag             = "previous"
    backup_tag_migration_source = "previous"
  }
  assert {
    condition = (
      length(azapi_resource_action.merge_backup_cost_centre) == 15 &&
      azapi_resource.job_identity.tags["cost-centre"] == "previous" &&
      azapi_resource.backup_vnet.tags["cost-centre"] == "previous" &&
      azapi_resource_action.merge_backup_cost_centre["group"].resource_id == "${azapi_resource.backup_rg.id}/providers/Microsoft.Resources/tags/default" &&
      azapi_resource_action.merge_backup_cost_centre["identity"].resource_id == "${azapi_resource.job_identity.id}/providers/Microsoft.Resources/tags/default" &&
      azapi_resource_action.merge_backup_cost_centre["network"].resource_id == "${azapi_resource.backup_vnet.id}/providers/Microsoft.Resources/tags/default" &&
      alltrue([for a in azapi_resource_action.merge_backup_cost_centre :
        a.type == "Microsoft.Resources/tags@2021-04-01" &&
        a.method == "PATCH" && a.when == "apply" &&
        jsonencode(a.body) == jsonencode({ operation = "Merge", properties = { tags = { cost-centre = "azure-platform" } } })
      ])
    )
    error_message = "Only a single tag key may be merged on the original 15 scopes."
  }
}

run "reject_stale_cost_centre" {
  command = plan
  variables {
    retain_legacy_backup_alert  = true
    backup_tag_migration_source = "stale"
  }
  expect_failures = [var.backup_tag_migration_source]
}

run "backup_mirrors_off_by_default" {
  command = plan
  assert {
    condition     = length(azapi_resource.backup_log_mirror) == 0
    error_message = "Default settings must preserve all original routes without creating copies."
  }
}

run "reject_unknown_backup_mirror" {
  command = plan
  variables {
    backup_log_mirrors = ["unsupported"]
  }
  expect_failures = [var.backup_log_mirrors]
}

run "isolate_first_backup_mirror" {
  command = plan
  variables {
    backup_log_mirrors = ["blob"]
  }
  assert {
    condition = (
      length(azapi_resource.backup_log_mirror) == 1 &&
      azapi_resource.backup_log_mirror["blob"].body.properties.metrics == azapi_resource.blob_diagnostics.body.properties.metrics &&
      azapi_resource.backup_log_mirror["blob"].body.properties.logs == azapi_resource.blob_diagnostics.body.properties.logs &&
      azapi_resource.backup_log_mirror["blob"].parent_id == azapi_resource.blob_diagnostics.parent_id
    )
    error_message = "The first mirror must preserve all Blob categories, metrics and source settings."
  }
}

run "parallel_recovery_routes" {
  command = plan
  variables {
    backup_log_mirrors = ["activity", "blob", "job", "vault", "packages", "coordination"]
  }
  override_resource {
    override_during = plan
    target          = azapi_resource.key_vault
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.KeyVault/vaults/testkey"
    }
  }

  override_resource {
    override_during = plan
    target          = azapi_resource.package_storage_account
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Storage/storageAccounts/testpackage"
    }
  }

  override_resource {
    override_during = plan
    target          = azapi_resource.host_storage_account
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Storage/storageAccounts/testhost"
    }
  }

  override_resource {
    override_during = plan
    target          = azapi_resource.backup_job
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.Web/sites/testbackup"
    }
  }

  assert {
    condition = length(azapi_resource.backup_log_mirror) == 6 && alltrue([
      for key, route in azapi_resource.backup_log_mirror :
      route.parent_id == local.backup_sources[key].parent_id &&
      route.body.properties.logs == local.backup_sources[key].body.properties.logs &&
      route.body.properties.workspaceId == "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue" &&
      local.backup_sources[key].body.properties.workspaceId == var.approved_log_workspace_ids.platform
    ]) && azapi_resource.backup_job.parent_id == azapi_resource.backup_rg.id
    error_message = "Keep backup job in place and mirror only into protected platform logs."
  }

  assert {
    condition = (
      length(azapi_resource.backup_environment_logs) == 0 &&
      azapi_resource.backup_log_mirror["job"].parent_id == azapi_resource.job_diagnostics.parent_id &&
      [for log in azapi_resource.job_diagnostics.body.properties.logs : log.category if log.enabled] == ["FunctionAppLogs"]
    )
    error_message = "Preserve the rollback Function route without activating environment logs."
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
    retain_legacy_backup_alert = true
    stage_platform_labels      = true
  }
  expect_failures = [var.stage_platform_labels]
}

run "labels_merge_two_tags_only" {
  command = plan
  variables {
    retain_legacy_backup_alert = true
    stage_platform_labels      = true
    next_owner_tag             = "example-team"
  }
  assert {
    condition = length(azapi_resource_action.merge_platform_labels) == 15 && alltrue([
      for item in azapi_resource_action.merge_platform_labels :
      item.when == "apply" && item.method == "PATCH" && item.type == "Microsoft.Resources/tags@2021-04-01" &&
      jsonencode(item.body) == jsonencode({ operation = "Merge", properties = { tags = { environment = "prod", owner = "example-team" } } })
    ])
    error_message = "Only environment and owner merges are allowed."
  }
}
run "staged_backup_checks_are_inactive" {
  command = plan
  variables {
    stage_protected_backup_alerts = true
  }
  assert {
    condition = length(azapi_resource.protected_backup_alert) == 2 && alltrue([
      for key, rule in azapi_resource.protected_backup_alert :
      !rule.body.properties.enabled &&
      rule.body.properties.scopes == [local.protected_mirror_id] &&
      rule.body.properties.criteria == local.backup_checks[key].body.properties.criteria &&
      local.backup_checks[key].body.properties.enabled
    ])
    error_message = "Duplicate only the inactive checks and keep the original checks enabled."
  }
}

run "empty_recovery_group" {
  command = plan
  variables {
    stage_recovery_group = true
  }
  assert {
    condition     = one(azapi_resource.recovery_group).name == "rg-lz-recovery-aue" && azapi_resource.backup_job.parent_id == azapi_resource.backup_rg.id
    error_message = "Keep the active scheduler in the existing group."
  }
}

run "reject_adoption_without_activity_mirror" {
  command = plan
  variables {
    backup_log_mirrors           = ["blob"]
    adopt_backup_activity_mirror = true
  }
  expect_failures = [var.adopt_backup_activity_mirror]
}

run "activation_requires_staged_checks" {
  command = plan
  variables {
    enable_protected_backup_alerts = true
    backup_log_mirrors             = ["blob"]
  }
  expect_failures = [var.enable_protected_backup_alerts]
}

run "activation_requires_blob_mirror" {
  command = plan
  variables {
    stage_protected_backup_alerts  = true
    enable_protected_backup_alerts = true
    backup_log_mirrors             = ["job"]
  }
  expect_failures = [var.enable_protected_backup_alerts]
}

run "activation_preserves_original_checks" {
  command = plan
  variables {
    stage_protected_backup_alerts  = true
    enable_protected_backup_alerts = true
    backup_log_mirrors             = ["blob"]
  }
  assert {
    condition = length(azapi_resource.protected_backup_alert) == 2 && alltrue([
      for key, rule in azapi_resource.protected_backup_alert :
      rule.body.properties.enabled &&
      local.backup_checks[key].body.properties.enabled &&
      rule.body.properties.scopes == [local.protected_mirror_id] &&
      rule.body.properties.criteria == local.backup_checks[key].body.properties.criteria &&
      rule.body.properties.actions == local.backup_checks[key].body.properties.actions
    ])
    error_message = "Both sets must be active with matching criteria and actions."
  }
}

run "isolate_backup_environment_logs" {
  command = plan
  variables {
    enable_backup_environment_logs = true
  }
  assert {
    condition = (
      length(azapi_resource.backup_environment_logs) == 1 &&
      azapi_resource.backup_environment_logs[0].parent_id == "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-lz-example-state-backup-aue/providers/Microsoft.App/managedEnvironments/cae-lz-backup-aue" &&
      azapi_resource.backup_environment_logs[0].body.properties.workspaceId == "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue" &&
      azapi_resource.backup_environment_logs[0].body.properties.logAnalyticsDestinationType == "Dedicated" &&
      [for log in azapi_resource.backup_environment_logs[0].body.properties.logs : log.category if log.enabled] == ["ContainerAppConsoleLogs", "ContainerAppSystemLogs"] &&
      length(azapi_resource.backup_log_mirror) == 0 &&
      length(azapi_resource.protected_backup_alert) == 0
    )
    error_message = "Route only console and system logs to the protected workspace without enabling any other route or alert."
  }
}

run "reject_environment_logs_to_workload_destination" {
  command = plan
  variables {
    enable_backup_environment_logs = true
    approved_log_workspace_ids = {
      workload = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/RG-LZ-OBSERVABILITY-AUE/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue"
      platform = "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-example-management-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-example-platform-aue"
    }
  }
  expect_failures = [azapi_resource.backup_environment_logs[0]]
}

run "reject_adoption_of_disabled_environment_logs" {
  command = plan
  variables {
    adopt_backup_environment_logs = true
  }
  expect_failures = [var.adopt_backup_environment_logs]
}

run "adopt_fixed_backup_environment_setting" {
  override_resource {
    target = azapi_resource.backup_environment_logs[0]
  }
  command = plan
  variables {
    enable_backup_environment_logs = true
    adopt_backup_environment_logs  = true
  }
  assert {
    condition = (
      local.backup_environment_setting_id == "${azapi_resource.backup_environment_logs[0].parent_id}/providers/Microsoft.Insights/diagnosticSettings/${azapi_resource.backup_environment_logs[0].name}?api-version=2021-05-01-preview" &&
      length(azapi_resource.backup_log_mirror) == 0 &&
      length(azapi_resource.protected_backup_alert) == 0
    )
    error_message = "Adoption must target only the fixed environment setting without enabling other routes or alerts."
  }
}

run "preserve_operator_environment_defaults" {
  command = plan
  variables {
    enable_backup_environment_logs          = true
    use_backup_environment_service_defaults = true
  }
  assert {
    condition = (
      azapi_resource.backup_environment_logs[0].body.properties.logAnalyticsDestinationType == null &&
      azapi_resource.backup_environment_logs[0].body.properties.workspaceId == "/subscriptions/00000000-0000-0000-0000-000000000003/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue" &&
      [for m in azapi_resource.backup_environment_logs[0].body.properties.metrics : m.category if !m.enabled] == ["AllMetrics"] &&
      [for log in azapi_resource.backup_environment_logs[0].body.properties.logs : log.category if log.enabled] == ["ContainerAppConsoleLogs", "ContainerAppSystemLogs"]
    )
    error_message = "Preserve the operator's two logs, protected destination and disabled metrics."
  }
}

run "reject_service_defaults_without_setting" {
  command = plan
  variables {
    use_backup_environment_service_defaults = true
  }
  expect_failures = [var.use_backup_environment_service_defaults]
}
