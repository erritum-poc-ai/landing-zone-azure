terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "backup_resource_group_name" {
  description = "Existing backup resource group name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.backup_resource_group_name))
    error_message = "Provide a valid backup resource group name."
  }
}

variable "approved_log_workspace_ids" {
  description = "Platform-controlled ARM IDs from the applied management outputs. Supply separately from the requested diagnostic destination."
  type        = object({ workload = string, platform = string })
  sensitive   = true
  nullable    = false

  validation {
    condition = try(
      lower(var.approved_log_workspace_ids.workload) != lower(var.approved_log_workspace_ids.platform) &&
      alltrue([for id in var.approved_log_workspace_ids :
        can(regex("(?i)^/subscriptions/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", id))
      ]), false
    )
    error_message = "Provide distinct workload and platform Log Analytics ARM IDs from management."
  }
}

variable "tenant_id" {
  description = "Approved Entra tenant UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.tenant_id))
    error_message = "tenant_id must be a tenant UUID."
  }
}

variable "subscription_id" {
  description = "Dedicated backup subscription UUID, separate from the initial subscription. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }

  validation {
    condition = !startswith(
      lower(var.log_analytics_workspace_id),
      lower("/subscriptions/${var.subscription_id}/")
    )
    error_message = "subscription_id must be a dedicated backup subscription, not the one holding the protected platform Log Analytics workspace."
  }
}

variable "location" {
  description = "Azure deployment region."
  type        = string
  default     = "australiaeast"
  nullable    = false

  validation {
    condition     = var.location == "australiaeast"
    error_message = "State backup resources must be deployed in australiaeast."
  }
}

variable "owner_tag" {
  description = "Value for the required owner tag. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = length(trimspace(var.owner_tag)) > 0
    error_message = "owner_tag must not be empty."
  }
}

variable "environment_tag" {
  description = "Value for the required environment tag."
  type        = string
  default     = "prod"
  nullable    = false
}

variable "cost_centre_tag" {
  description = "Value for the required cost-centre tag."
  type        = string
  default     = "azure-platform"
  nullable    = false
}

variable "data_classification_tag" {
  description = "Value for the required data-classification tag."
  type        = string
  default     = "restricted"
  nullable    = false
}

variable "org_tag" {
  description = "Value for the ADR-0006 org tag."
  type        = string
  default     = "erritum-poc-ai"
  nullable    = false
}

variable "repo_tag" {
  description = "Value for the ADR-0006 repo tag."
  type        = string
  default     = "landing-zone-azure"
  nullable    = false
}

variable "managed_by_tag" {
  description = "Value for the ADR-0006 managed-by tag."
  type        = string
  default     = "terraform"
  nullable    = false
}

variable "storage_account_name" {
  description = "Globally unique Storage Account name (3-24 lowercase letters/digits). Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "storage_account_name must be 3 to 24 lowercase letters or digits."
  }
}

variable "storage_sku_name" {
  description = "Storage redundancy SKU. Defaults to Standard_LRS for low cost; use Standard_ZRS for zone-redundant backups."
  type        = string
  default     = "Standard_LRS"
  nullable    = false

  validation {
    condition     = contains(["Standard_LRS", "Standard_ZRS"], var.storage_sku_name)
    error_message = "storage_sku_name must be Standard_LRS or Standard_ZRS."
  }
}

variable "soft_delete_retention_days" {
  description = "Soft delete retention period in days for blobs and containers."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.soft_delete_retention_days >= 7 && var.soft_delete_retention_days <= 365
    error_message = "soft_delete_retention_days must be between 7 and 365."
  }
}

variable "immutability_period_days" {
  description = "Default time-based retention for each backup blob version. The policy is locked (irreversible; approved after the 2026-12-22 restore drill)."
  type        = number
  default     = 90
  nullable    = false

  validation {
    condition     = var.immutability_period_days >= 90 && var.immutability_period_days <= 365
    error_message = "immutability_period_days must be between 90 and 365."
  }
}

variable "log_analytics_workspace_id" {
  description = "Resource ID of the protected platform Log Analytics workspace. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = lower(var.log_analytics_workspace_id) == lower(var.approved_log_workspace_ids.platform)
    error_message = "The diagnostic destination must match the approved platform Log Analytics workspace ID."
  }
}

variable "budget_amount" {
  description = "Monthly budget alert amount for the backup subscription, in its billing currency."
  type        = number
  default     = 10
  nullable    = false

  validation {
    condition     = var.budget_amount > 0 && var.budget_amount <= 500
    error_message = "budget_amount must be between 1 and 500."
  }
}

variable "budget_start_date" {
  description = "First day of the budget start month in YYYY-MM-01 format."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01$", var.budget_start_date))
    error_message = "budget_start_date must be the first day of a month in YYYY-MM-01 format."
  }
}

variable "budget_alert_emails" {
  description = "Recipient email addresses for budget and missing-backup alerts. Set only in HCP Terraform."
  type        = list(string)
  sensitive   = true
  nullable    = false

  validation {
    condition = (
      length(var.budget_alert_emails) > 0 &&
      alltrue([for email in var.budget_alert_emails : can(regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", email))])
    )
    error_message = "budget_alert_emails must contain at least one valid email address."
  }
}

provider "azapi" {
  tenant_id                  = var.tenant_id
  subscription_id            = var.subscription_id
  use_cli                    = false
  skip_provider_registration = true
}

locals {
  subscription_scope = "/subscriptions/${var.subscription_id}"
  common_tags = {
    owner               = var.owner_tag
    environment         = var.environment_tag
    cost-centre         = var.cost_centre_tag
    data-classification = var.data_classification_tag
    org                 = var.org_tag
    repo                = var.repo_tag
    managed-by          = var.managed_by_tag
  }
  blob_log_categories = [
    "StorageRead",
    "StorageWrite",
    "StorageDelete",
  ]
  # Azure returns each blob log and metric with this block, and lists the
  # Capacity metric even when off. Matching it avoids false changes.
  no_diagnostic_retention = {
    days    = 0
    enabled = false
  }
  activity_log_categories = [
    "Administrative",
    "Security",
    "ServiceHealth",
    "Alert",
    "Policy",
    "Autoscale",
  ]
  # Azure returns every category. Listing the disabled ones (after the enabled
  # ones, in Azure's order) keeps the plan free of false changes.
  disabled_activity_log_categories = [
    "Recommendation",
    "ResourceHealth",
  ]
}

resource "azapi_resource" "backup_rg" {
  type      = "Microsoft.Resources/resourceGroups@2024-03-01"
  name      = var.backup_resource_group_name
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = !var.stage_platform_labels && var.next_owner_tag == null
      error_message = "The one-time label migration has retired. Remove the staging switch and owner override."
    }
  }
}

resource "azapi_resource" "backup_storage_account" {
  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = var.storage_account_name
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    kind = "StorageV2"
    sku = {
      name = var.storage_sku_name
    }
    properties = {
      accessTier                   = "Hot"
      allowBlobPublicAccess        = false
      allowSharedKeyAccess         = false
      defaultToOAuthAuthentication = true
      minimumTlsVersion            = "TLS1_2"
      publicNetworkAccess          = "Enabled"
      supportsHttpsTrafficOnly     = true
      immutableStorageWithVersioning = {
        enabled = true
        immutabilityPolicy = {
          allowProtectedAppendWrites            = false
          immutabilityPeriodSinceCreationInDays = var.immutability_period_days
          # Locking is irreversible; approved after the 2026-12-22 restore drill passed.
          state = "Locked"
        }
      }
      # Keep the rollback subnet until the old Function is retired.
      networkAcls = {
        bypass        = "None"
        defaultAction = "Deny"
        virtualNetworkRules = [
          { id = local.job_subnet_id },
          { id = local.aca_subnet_id },
        ]
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_update_resource" "blob_service_protection" {
  type        = "Microsoft.Storage/storageAccounts/blobServices@2023-05-01"
  resource_id = "${azapi_resource.backup_storage_account.id}/blobServices/default"
  body = {
    properties = {
      isVersioningEnabled = true
      deleteRetentionPolicy = {
        enabled = true
        days    = var.soft_delete_retention_days
      }
      containerDeleteRetentionPolicy = {
        enabled = true
        days    = var.soft_delete_retention_days
      }
    }
  }
}

resource "azapi_resource" "backup_container" {
  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01"
  name      = "tfstate-backups"
  parent_id = "${azapi_resource.backup_storage_account.id}/blobServices/default"
  body = {
    properties = {
      publicAccess = "None"
      immutableStorageWithVersioning = {
        enabled = true
      }
    }
  }

  depends_on = [azapi_update_resource.blob_service_protection]

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "blob_diagnostics" {
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-state-backup-to-central-law"
  parent_id = "${azapi_resource.backup_storage_account.id}/blobServices/default"
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      logs = [
        for category in local.blob_log_categories : {
          category        = category
          categoryGroup   = null
          enabled         = true
          retentionPolicy = local.no_diagnostic_retention
        }
      ]
      metrics = [
        {
          category        = "Transaction"
          enabled         = true
          retentionPolicy = local.no_diagnostic_retention
        },
        {
          category        = "Capacity"
          enabled         = false
          retentionPolicy = local.no_diagnostic_retention
        },
      ]
    }
  }
}

resource "azapi_resource" "activity_log_diagnostics" {
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-activity-to-central-law"
  parent_id = local.subscription_scope
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      logs = [
        for category in concat(local.activity_log_categories, local.disabled_activity_log_categories) : {
          category      = category
          categoryGroup = null
          enabled       = contains(local.activity_log_categories, category)
        }
      ]
    }
  }
}

resource "azapi_resource" "monthly_budget" {
  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = "budget-lz-backup-monthly"
  parent_id = local.subscription_scope
  body = {
    properties = {
      category  = "Cost"
      amount    = var.budget_amount
      timeGrain = "Monthly"
      timePeriod = {
        startDate = "${var.budget_start_date}T00:00:00Z"
      }
      notifications = {
        for name, rule in {
          actual_50      = { threshold = 50, type = "Actual" }
          actual_80      = { threshold = 80, type = "Actual" }
          actual_100     = { threshold = 100, type = "Actual" }
          forecasted_100 = { threshold = 100, type = "Forecasted" }
          } : name => {
          enabled       = true
          operator      = "GreaterThanOrEqualTo"
          threshold     = rule.threshold
          thresholdType = rule.type
          contactEmails = var.budget_alert_emails
        }
      }
    }
  }
}

output "backup_resource_group_name" {
  description = "Name of the state backup resource group."
  value       = azapi_resource.backup_rg.name
}

output "backup_storage_account_id" {
  description = "Resource ID of the immutable, network-restricted state backup Storage Account."
  value       = azapi_resource.backup_storage_account.id
  sensitive   = true
}

output "backup_container_name" {
  description = "Name of the private, immutable state backup blob container."
  value       = azapi_resource.backup_container.name
}
