# The daily backup job: network, identity, token vault, function app and the
# alert for a missing backup. Role assignments are made outside Terraform so the
# apply identity never needs permission to grant access.

variable "hcp_projects" {
  description = "HCP Terraform project names backed up by both daily trust-scope invocations."
  type        = list(string)
  default     = ["azure-platform"]
  nullable    = false

  validation {
    condition = (
      length(var.hcp_projects) > 0 &&
      length(var.hcp_projects) == length(distinct(var.hcp_projects)) &&
      alltrue([for p in var.hcp_projects : can(regex("^[0-9A-Za-z_-]+$", p))])
    )
    error_message = "hcp_projects must contain unique, path-safe project names."
  }
}

variable "expected_workspaces" {
  description = "Explicit project/workspace inventory monitored for a fresh successful result every day."
  type        = map(list(string))
  default = {
    azure-platform = [
      "governance",
      "management",
      "state-backup",
      "workload-smoke",
      "tag-smoke",
      "cloudflare-apps",
      "pucca-avatar-studio",
      "stock-compare-dev",
      "abs-explorer-staging",
      "abs-explorer-prod",
    ]
  }
  nullable = false

  validation {
    condition = (
      length(setsubtract(toset(keys(var.expected_workspaces)), toset(var.hcp_projects))) == 0 &&
      length(setsubtract(toset(var.hcp_projects), toset(keys(var.expected_workspaces)))) == 0 &&
      alltrue(flatten([
        for workspaces in values(var.expected_workspaces) : [
          length(workspaces) > 0,
          length(workspaces) == length(distinct(workspaces)),
          alltrue([for workspace in workspaces : can(regex("^[0-9A-Za-z_-]+$", workspace))]),
        ]
      ]))
    )
    error_message = "expected_workspaces must inventory unique, path-safe names for every configured HCP project."
  }
}

variable "workspace_bindings" {
  description = "Privately reviewed project/name to immutable workspace ID and established state lineage."
  type        = map(object({ id = string, lineage = string }))
  nullable    = false
  sensitive   = true
  validation {
    condition = length(var.workspace_bindings) <= 100 && length(distinct([for b in values(var.workspace_bindings) : b.id])) == length(var.workspace_bindings) && alltrue(flatten([
      for project, names in var.expected_workspaces : [
        for name in names : try(can(regex("^ws-[a-zA-Z0-9]+$", var.workspace_bindings["${project}/${name}"].id)) && length(trimspace(var.workspace_bindings["${project}/${name}"].lineage)) > 0, false)
      ]
    ]))
    error_message = "Bind each inventoried workspace to a distinct HCP ID and approved lineage."
  }
}

variable "platform_workspaces" {
  description = "Explicit platform-owned names backed up by the first invocation; other inventoried workspaces run later."
  type        = map(list(string))
  default = {
    azure-platform = [
      "governance",
      "management",
      "state-backup",
      "workload-smoke",
      "tag-smoke",
    ]
  }
  nullable = false

  validation {
    condition = (
      length(setsubtract(toset(keys(var.platform_workspaces)), toset(var.hcp_projects))) == 0 &&
      length(setsubtract(toset(var.hcp_projects), toset(keys(var.platform_workspaces)))) == 0 &&
      alltrue([
        for project, workspaces in var.platform_workspaces :
        length(workspaces) == length(distinct(workspaces)) &&
        length(setsubtract(toset(workspaces), toset(lookup(var.expected_workspaces, project, [])))) == 0
      ])
    )
    error_message = "platform_workspaces must contain only expected names and define every configured HCP project."
  }
}

variable "export_app_name_prefixes" {
  description = "Entra app registration displayName prefixes included in the daily settings export."
  type        = list(string)
  default     = ["app-azure-platform-"]
  nullable    = false

  validation {
    condition     = length(var.export_app_name_prefixes) > 0 && alltrue([for p in var.export_app_name_prefixes : length(trimspace(p)) > 0])
    error_message = "export_app_name_prefixes must contain at least one non-empty prefix."
  }
}

variable "retain_rollback_package" {
  description = "Keep the pre-migration Function on its original host package while Container Apps runs backups."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  aca_subnet_name       = "snet-backup-aca"
  aca_subnet_id         = "${azapi_resource.backup_vnet.id}/subnets/${local.aca_subnet_name}"
  rollback_storage_name = var.retain_rollback_package ? local.host_storage_name : local.package_storage_name
  # Globally unique names, derived so no extra private variables are needed.
  name_suffix          = substr(sha256(lower(var.subscription_id)), 0, 10)
  key_vault_name       = "kv-lzbk-${local.name_suffix}"
  package_storage_name = "stlzbkpkg${local.name_suffix}"
  host_storage_name    = "stlzbkfn${local.name_suffix}"
  function_app_name    = "func-lz-backup-${local.name_suffix}"

  job_subnet_name            = "snet-backup-job"
  job_subnet_id              = "${azapi_resource.backup_vnet.id}/subnets/${local.job_subnet_name}"
  deployment_container_name  = "app-package"
  token_secret_name          = "hcp-team-token"
  management_subscription_id = split("/", var.log_analytics_workspace_id)[2]

  job_app_settings = {
    AzureWebJobsStorage__accountName = local.host_storage_name
    AzureWebJobsStorage__credential  = "managedidentity"
    AzureWebJobsStorage__clientId    = azapi_resource.job_identity.output.properties.clientId
    AZURE_CLIENT_ID                  = azapi_resource.job_identity.output.properties.clientId
    BACKUP_BLOB_ENDPOINT             = "https://${var.storage_account_name}.blob.core.windows.net/"
    BACKUP_CONTAINER                 = azapi_resource.backup_container.name
    HCP_TOKEN_SECRET_URI             = "https://${local.key_vault_name}.vault.azure.net/secrets/${local.token_secret_name}"
    HCP_ORGANIZATION                 = "erritum-poc-ai"
    HCP_PROJECT                      = join(",", local.backup_projects)
    EXPECTED_WORKSPACES              = jsonencode(local.backup_inventory)
    WORKSPACE_BINDINGS               = jsonencode(local.backup_bindings)
    PLATFORM_WORKSPACES              = jsonencode(local.backup_platform)
    EXPORT_SUBSCRIPTION_IDS          = "${local.management_subscription_id},${var.subscription_id}"
    EXPORT_APP_NAME_PREFIX           = join(",", var.export_app_name_prefixes)
  }

  expected_workspace_rows = flatten([
    for project, workspaces in local.backup_inventory : [
      for workspace in workspaces : "    \"${project}\", \"${workspace}\", \"${try(local.backup_bindings["${project}/${workspace}"].id, "missing")}\""
    ]
  ])

  # Only complete, scope-qualified records are written below runs/. Partial
  # manifests and failed workspace results use other prefixes.
  missing_backup_query = <<-KQL
    StorageBlobLogs
    | where TimeGenerated > ago(26h)
    | where AccountName == "${var.storage_account_name}"
    | where OperationName == "PutBlob" and toint(StatusCode) == 201
    | where Uri contains "/tfstate-backups/runs/"
    | extend Scope = case(Uri endswith "-platform.json", "platform", Uri endswith "-workload.json", "workload", "")
    | where Scope != ""
    | summarize CompletedScopes = dcount(Scope)
  KQL

  # Only the explicitly uninitialised workspace accepts an observation instead of a copy.
  missing_workspace_query = <<-KQL
    let ExpectedWorkspaces = datatable(Project:string, Workspace:string, WorkspaceId:string) [
    ${join(",\n", local.expected_workspace_rows)}
    ];
    let FreshWorkspaces = StorageBlobLogs
    | where TimeGenerated > ago(26h)
    | where AccountName == "${var.storage_account_name}"
    | where OperationName == "PutBlob" and toint(StatusCode) == 201
    | where Uri contains "/tfstate-backups/workspace-runs/"
    | parse Uri with * "/tfstate-backups/workspace-runs/" Project:string "/" Workspace:string "/" WorkspaceId:string "/" Status:string "/" *
    | where Status == "copied"${local.pending_filter}
    | distinct Project, Workspace, WorkspaceId;
    ExpectedWorkspaces
    | join kind=leftanti FreshWorkspaces on Project, Workspace, WorkspaceId
    | summarize MissingWorkspaces = count() by Project, Workspace
  KQL
}

resource "azapi_resource" "job_nsg" {
  type      = "Microsoft.Network/networkSecurityGroups@2024-05-01"
  name      = "nsg-lz-backup-job-aue"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    properties = {}
  }
}

resource "azapi_resource" "backup_vnet" {
  type      = "Microsoft.Network/virtualNetworks@2024-05-01"
  name      = "vnet-lz-backup-aue"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    properties = {
      addressSpace = {
        addressPrefixes = ["10.20.0.0/24"]
      }
      subnets = [
        {
          name = local.job_subnet_name
          properties = {
            addressPrefix = "10.20.0.0/27"
            networkSecurityGroup = {
              id = azapi_resource.job_nsg.id
            }
            delegations = [
              {
                name = "flex-consumption"
                properties = {
                  serviceName = "Microsoft.App/environments"
                }
              }
            ]
            serviceEndpoints = [
              { service = "Microsoft.KeyVault" },
              { service = "Microsoft.Storage" },
            ]
          }
        },
        {
          name = local.aca_subnet_name
          properties = {
            addressPrefix        = "10.20.0.32/27"
            networkSecurityGroup = { id = azapi_resource.job_nsg.id }
            delegations = [{
              name       = "container-apps"
              properties = { serviceName = "Microsoft.App/environments" }
            }]
            serviceEndpoints = [
              { service = "Microsoft.KeyVault" },
              { service = "Microsoft.Storage" },
            ]
          }
        }
      ]
    }
  }
}

resource "azapi_resource" "job_identity" {
  type      = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name      = "id-lz-state-backup-job"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body      = {}

  response_export_values = ["properties.clientId", "properties.principalId"]
}

resource "azapi_resource" "key_vault" {
  type      = "Microsoft.KeyVault/vaults@2023-07-01"
  name      = local.key_vault_name
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    properties = {
      tenantId = var.tenant_id
      sku = {
        family = "A"
        name   = "standard"
      }
      enableRbacAuthorization   = true
      enableSoftDelete          = true
      softDeleteRetentionInDays = 90
      enablePurgeProtection     = true
      publicNetworkAccess       = "Enabled"
      networkAcls = {
        bypass        = "None"
        defaultAction = "Deny"
        # Key Vault stores this ID in lowercase. Matching it avoids false changes.
        virtualNetworkRules = [
          { id = lower(local.job_subnet_id) },
          { id = lower(local.aca_subnet_id) },
        ]
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "key_vault_diagnostics" {
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-backup-vault-to-central-law"
  parent_id = azapi_resource.key_vault.id
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      logs = [
        for category, enabled in {
          AuditEvent                   = true
          AzurePolicyEvaluationDetails = false
          } : {
          category        = category
          categoryGroup   = null
          enabled         = enabled
          retentionPolicy = local.no_diagnostic_retention
        }
      ]
      metrics = [
        {
          category        = "AllMetrics"
          enabled         = false
          retentionPolicy = local.no_diagnostic_retention
        },
      ]
    }
  }
}

# The Functions platform needs its own storage. The host account holds only
# timer locks, never backups.
resource "azapi_resource" "host_storage_account" {
  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = local.host_storage_name
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    kind = "StorageV2"
    sku = {
      name = "Standard_LRS"
    }
    properties = {
      accessTier                   = "Hot"
      allowBlobPublicAccess        = false
      allowCrossTenantReplication  = false
      allowSharedKeyAccess         = false
      defaultToOAuthAuthentication = true
      minimumTlsVersion            = "TLS1_2"
      publicNetworkAccess          = "Enabled"
      supportsHttpsTrafficOnly     = true
      networkAcls = {
        bypass        = "None"
        defaultAction = "Deny"
        virtualNetworkRules = [
          { id = local.job_subnet_id },
        ]
      }
    }
  }
}

resource "azapi_resource" "deployment_container" {
  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01"
  name      = local.deployment_container_name
  parent_id = "${azapi_resource.host_storage_account.id}/blobServices/default"
  body = {
    properties = {
      publicAccess = "None"
    }
  }
}

resource "azapi_resource" "package_storage_account" {
  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = local.package_storage_name
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    kind = "StorageV2"
    sku = {
      name = "Standard_LRS"
    }
    properties = {
      accessTier                   = "Hot"
      allowBlobPublicAccess        = false
      allowCrossTenantReplication  = false
      allowSharedKeyAccess         = false
      defaultToOAuthAuthentication = true
      minimumTlsVersion            = "TLS1_2"
      publicNetworkAccess          = "Enabled"
      supportsHttpsTrafficOnly     = true
      networkAcls = {
        bypass        = "None"
        defaultAction = "Deny"
        virtualNetworkRules = [
          { id = local.job_subnet_id },
        ]
      }
    }
  }
}

resource "azapi_resource" "package_container" {
  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01"
  name      = local.deployment_container_name
  parent_id = "${azapi_resource.package_storage_account.id}/blobServices/default"
  body = {
    properties = {
      publicAccess = "None"
    }
  }
}

resource "azapi_resource" "package_versions" {
  type      = "Microsoft.Storage/storageAccounts/blobServices@2023-05-01"
  name      = "default"
  parent_id = azapi_resource.package_storage_account.id
  body      = { properties = { isVersioningEnabled = true } }
}

resource "azapi_resource" "job_plan" {
  type      = "Microsoft.Web/serverfarms@2024-04-01"
  name      = "plan-lz-backup-aue"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    kind = "functionapp"
    sku = {
      tier = "FlexConsumption"
      name = "FC1"
    }
    properties = {
      reserved = true
    }
  }
}

resource "azapi_resource" "backup_job" {
  type      = "Microsoft.Web/sites@2024-04-01"
  name      = local.function_app_name
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azapi_resource.job_identity.id]
  }

  body = {
    kind = "functionapp,linux"
    properties = {
      serverFarmId           = azapi_resource.job_plan.id
      httpsOnly              = true
      virtualNetworkSubnetId = local.job_subnet_id
      siteConfig = {
        minTlsVersion = "1.2"
        ftpsState     = "Disabled"
        appSettings = [
          for name, value in local.job_app_settings : {
            name  = name
            value = value
          }
        ]
      }
      functionAppConfig = {
        deployment = {
          storage = {
            # ARM returns these spellings for the restored package. Match them
            # exactly so a refresh never asks routine apply to rewrite the site.
            type  = var.retain_rollback_package ? "BlobContainer" : "blobContainer"
            value = "https://${local.rollback_storage_name}.blob.core.windows.net/${local.deployment_container_name}"
            authentication = {
              type                           = "UserAssignedIdentity"
              userAssignedIdentityResourceId = var.retain_rollback_package ? replace(azapi_resource.job_identity.id, "resourceGroups", "resourcegroups") : azapi_resource.job_identity.id
            }
          }
        }
        runtime = {
          name    = "python"
          version = "3.13"
        }
        scaleAndConcurrency = {
          instanceMemoryMB     = 512
          maximumInstanceCount = 1
        }
      }
    }
  }

  lifecycle {
    # The operator releases inventory and export settings. Fail closed if the
    # sorted list ever moves a different setting into one of these positions.
    ignore_changes = [
      body.properties.siteConfig.appSettings[6].value,
      body.properties.siteConfig.appSettings[7].value,
      body.properties.siteConfig.appSettings[10].value,
      body.properties.siteConfig.appSettings[12].value,
      body.properties.siteConfig.appSettings[13].value,
    ]
    precondition {
      condition     = try(keys(local.job_app_settings)[7] == "EXPORT_APP_NAME_PREFIX", false)
      error_message = "Review the Function export setting position before changing the settings list."
    }
    precondition {
      condition = var.verified_export_prefix_sha256 == null ? true : (
        var.retain_rollback_package &&
        var.verified_inventory_hashes != null &&
        var.verified_export_prefix_sha256 == sha256(local.job_app_settings.EXPORT_APP_NAME_PREFIX)
      )
      error_message = "Verify the exact live export value and the complete inventory on the retained Function."
    }
    postcondition {
      condition = try(
        self.body.properties.siteConfig.appSettings[7].name == "EXPORT_APP_NAME_PREFIX" &&
        (var.verified_export_prefix_sha256 != null || self.body.properties.siteConfig.appSettings[7].value == local.job_app_settings.EXPORT_APP_NAME_PREFIX),
        false
      )
      error_message = "Export filter changes require an operator release and verified read-back of the stopped Function."
    }
    precondition {
      condition = alltrue([
        for name, slot in local.inventory_slots : try(keys(local.job_app_settings)[slot] == name, false)
      ])
      error_message = "Review the Function inventory positions before changing the settings list."
    }
    precondition {
      condition     = var.verified_inventory_hashes == null ? true : var.retain_rollback_package && var.verified_inventory_hashes == local.desired_inventory_hashes
      error_message = "The operator receipt must verify the complete intended inventory of the retained Function."
    }
    postcondition {
      condition = alltrue([
        for name, slot in local.inventory_slots : try(
          self.body.properties.siteConfig.appSettings[slot].name == name &&
          (var.verified_inventory_hashes != null || self.body.properties.siteConfig.appSettings[slot].value == local.job_app_settings[name]),
        false)
      ])
      error_message = "Inventory changes require a verified operator release. Check the four settings on the live Function."
    }
  }

  depends_on = [
    azapi_resource.package_container,
    azapi_resource.package_versions,
    azapi_resource.host_storage_account,
  ]
}

# Deployment uses Entra sign-in only.
resource "azapi_update_resource" "job_basic_auth_off" {
  for_each = toset(["ftp", "scm"])

  type        = "Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01"
  resource_id = "${azapi_resource.backup_job.id}/basicPublishingCredentialsPolicies/${each.key}"
  body = {
    properties = {
      allow = false
    }
  }
}

resource "azapi_resource" "job_diagnostics" {
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-backup-job-to-central-law"
  parent_id = azapi_resource.backup_job.id
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      # Azure returns every category, in this order.
      logs = [
        for category in [
          "FunctionAppLogs",
          "AppServiceAuditLogs",
          "AppServiceIPSecAuditLogs",
          "AppServiceAuthenticationLogs",
          ] : {
          category        = category
          categoryGroup   = null
          enabled         = category == "FunctionAppLogs"
          retentionPolicy = local.no_diagnostic_retention
        }
      ]
    }
  }
}

resource "azapi_resource" "alert_action_group" {
  type      = "Microsoft.Insights/actionGroups@2023-01-01"
  name      = "ag-lz-backup"
  parent_id = azapi_resource.backup_rg.id
  location  = "Global"
  tags      = local.common_tags
  body = {
    properties = {
      enabled        = true
      groupShortName = "lzbackup"
      emailReceivers = [
        for index, email in var.budget_alert_emails : {
          name                 = "owner-${index + 1}"
          emailAddress         = email
          useCommonAlertSchema = true
        }
      ]
    }
  }
}

resource "azapi_resource" "platform_missing_backup_alert" {
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-state-backup-platform-missing"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags

  # The rule reads the protected platform workspace with its own identity.
  identity {
    type         = "SystemAssigned"
    identity_ids = []
  }

  body = {
    properties = {
      displayName         = "Platform and workload backup completion missing"
      description         = "One or both isolated backup scopes have no complete record in the last 26 hours."
      severity            = 1
      enabled             = true
      scopes              = [var.log_analytics_workspace_id]
      evaluationFrequency = "PT1H"
      windowSize          = "P2D"
      skipQueryValidation = true
      autoMitigate        = true
      criteria = {
        allOf = [
          {
            query               = chomp(local.missing_backup_query)
            timeAggregation     = "Total"
            metricMeasureColumn = "CompletedScopes"
            operator            = "LessThan"
            threshold           = 2
            failingPeriods = {
              numberOfEvaluationPeriods = 1
              minFailingPeriodsToAlert  = 1
            }
          }
        ]
      }
      actions = {
        actionGroups = [azapi_resource.alert_action_group.id]
      }
    }
  }
}

resource "azapi_resource" "missing_workspace_backup_alert" {
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-state-backup-workspace-missing"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = {
      displayName         = "Workspace state backup missing"
      description         = "At least one expected workspace has no successful result in the last 26 hours."
      severity            = 1
      enabled             = true
      scopes              = [var.log_analytics_workspace_id]
      evaluationFrequency = "PT1H"
      windowSize          = "P2D"
      skipQueryValidation = true
      autoMitigate        = true
      criteria = {
        allOf = [
          {
            query = local.missing_workspace_query
            dimensions = [
              for name in ["Project", "Workspace"] : { name = name, operator = "Include", values = ["*"] }
            ]
            timeAggregation     = "Total"
            metricMeasureColumn = "MissingWorkspaces"
            operator            = "GreaterThan"
            threshold           = 0
            failingPeriods = {
              numberOfEvaluationPeriods = 1
              minFailingPeriodsToAlert  = 1
            }
          }
        ]
      }
      actions = {
        actionGroups = [azapi_resource.alert_action_group.id]
      }
    }
  }
}

output "backup_job_name" {
  description = "Name of the function app that runs the daily backup."
  value       = azapi_resource.backup_job.name
  sensitive   = true
}

output "backup_key_vault_name" {
  description = "Name of the Key Vault that holds the HCP team token."
  value       = azapi_resource.key_vault.name
  sensitive   = true
}

# The release identity is deliberately absent from backup_job.identity_ids.
# As with the runtime, its narrow role assignment is made out of band.
resource "azapi_resource" "package_publisher" {
  type      = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name      = "id-lz-backup-package-publisher"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body      = {}
}

resource "azapi_resource" "storage_write_audit" {
  for_each = {
    packages     = azapi_resource.package_storage_account.id
    coordination = azapi_resource.host_storage_account.id
  }
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-backup-${each.key}-writes"
  parent_id = "${each.value}/blobServices/default"
  body = {
    properties = {
      workspaceId                 = var.log_analytics_workspace_id
      logAnalyticsDestinationType = "Dedicated"
      # Azure returns disabled read logging alongside the enabled audit categories.
      logs = [
        for category in ["StorageWrite", "StorageDelete", "StorageRead"] : {
          category = category
          enabled  = category != "StorageRead"
        }
      ]
    }
  }
}
