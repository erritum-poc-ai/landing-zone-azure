# The daily backup job: network, identity, token vault, function app and the
# alert for a missing backup. Role assignments are made outside Terraform so the
# apply identity never needs permission to grant access.

variable "hcp_projects" {
  description = "HCP Terraform project names backed up by the daily job (comma-joined into HCP_PROJECT)."
  type        = list(string)
  default     = ["azure-pilot"]
  nullable    = false

  validation {
    condition     = length(var.hcp_projects) > 0 && alltrue([for p in var.hcp_projects : length(trimspace(p)) > 0])
    error_message = "hcp_projects must contain at least one non-empty project name."
  }
}

variable "export_app_name_prefixes" {
  description = "Entra app registration displayName prefixes included in the daily settings export."
  type        = list(string)
  default     = ["app-azure-pilot-"]
  nullable    = false

  validation {
    condition     = length(var.export_app_name_prefixes) > 0 && alltrue([for p in var.export_app_name_prefixes : length(trimspace(p)) > 0])
    error_message = "export_app_name_prefixes must contain at least one non-empty prefix."
  }
}

locals {
  # Globally unique names, derived so no extra private variables are needed.
  name_suffix       = substr(sha256(lower(var.subscription_id)), 0, 10)
  key_vault_name    = "kv-lzbk-${local.name_suffix}"
  host_storage_name = "stlzbkfn${local.name_suffix}"
  function_app_name = "func-lz-backup-${local.name_suffix}"

  job_subnet_name           = "snet-backup-job"
  job_subnet_id             = "${azapi_resource.backup_vnet.id}/subnets/${local.job_subnet_name}"
  deployment_container_name = "app-package"
  token_secret_name         = "hcp-team-token"
  pilot_subscription_id     = split("/", var.log_analytics_workspace_id)[2]

  job_app_settings = {
    AzureWebJobsStorage__accountName = local.host_storage_name
    AzureWebJobsStorage__credential  = "managedidentity"
    AzureWebJobsStorage__clientId    = azapi_resource.job_identity.output.properties.clientId
    AZURE_CLIENT_ID                  = azapi_resource.job_identity.output.properties.clientId
    BACKUP_BLOB_ENDPOINT             = "https://${var.storage_account_name}.blob.core.windows.net/"
    BACKUP_CONTAINER                 = azapi_resource.backup_container.name
    HCP_TOKEN_SECRET_URI             = "https://${local.key_vault_name}.vault.azure.net/secrets/${local.token_secret_name}"
    HCP_ORGANIZATION                 = "erritum-poc-ai"
    HCP_PROJECT                      = join(",", var.hcp_projects)
    EXPORT_SUBSCRIPTION_IDS          = "${local.pilot_subscription_id},${var.subscription_id}"
    EXPORT_APP_NAME_PREFIX           = join(",", var.export_app_name_prefixes)
  }

  # A successful run writes one file under runs/. Fewer than one in 26 hours
  # means the daily run failed or did not happen.
  missing_backup_query = <<-KQL
    StorageBlobLogs
    | where TimeGenerated > ago(26h)
    | where AccountName == "${var.storage_account_name}"
    | where OperationName == "PutBlob" and toint(StatusCode) == 201
    | where Uri contains "/tfstate-backups/runs/"
    | summarize Runs = count()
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

# The Functions platform needs its own storage. It holds the code package and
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
            type  = "blobContainer"
            value = "https://${local.host_storage_name}.blob.core.windows.net/${local.deployment_container_name}"
            authentication = {
              type                           = "UserAssignedIdentity"
              userAssignedIdentityResourceId = azapi_resource.job_identity.id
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

  depends_on = [
    azapi_resource.deployment_container,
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

resource "azapi_resource" "missing_backup_alert" {
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-state-backup-missing"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags

  # The rule reads the protected platform workspace with its own identity.
  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = {
      displayName         = "State backup missing"
      description         = "No successful state backup run in the last 26 hours. The job failed or did not run."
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
            query               = local.missing_backup_query
            timeAggregation     = "Total"
            metricMeasureColumn = "Runs"
            operator            = "LessThan"
            threshold           = 1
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
