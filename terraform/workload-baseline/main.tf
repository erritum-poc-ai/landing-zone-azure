terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "approved_log_workspace_ids" {
  description = "Platform-controlled ARM IDs from the applied management outputs. Supply separately from the requested diagnostic destination."
  type        = object({ workload = string, platform = string })
  sensitive   = true
  default     = null

  validation {
    condition = var.approved_log_workspace_ids == null || try(
      lower(var.approved_log_workspace_ids.workload) != lower(var.approved_log_workspace_ids.platform) &&
      alltrue([for id in var.approved_log_workspace_ids :
        can(regex("(?i)^/subscriptions/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", id))
      ]), false
    )
    error_message = "Provide distinct workload and platform Log Analytics ARM IDs from management."
  }
}

variable "org" {
  description = "GitHub organization name for the org tag."
  type        = string
  default     = "erritum-poc-ai"
  nullable    = false

  validation {
    condition     = length(trimspace(var.org)) > 0
    error_message = "org must not be empty."
  }
}

variable "repo" {
  description = "Application repository slug (lowercase letters, digits, hyphens)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*$", var.repo))
    error_message = "repo must match ^[a-z0-9][a-z0-9-]*$."
  }
}

variable "environment" {
  description = "Deployment environment (dev, staging, prod, or sandbox)."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["dev", "staging", "prod", "sandbox"], var.environment)
    error_message = "environment must be one of dev, staging, prod, or sandbox."
  }
}

variable "archetype" {
  description = "Workload archetype: static-web, api-container, or worker."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["static-web", "api-container", "worker"], var.archetype)
    error_message = "archetype must be one of static-web, api-container, or worker."
  }
}

variable "subscription_id" {
  description = "Target Azure subscription UUID."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be a valid Azure subscription UUID."
  }
}

variable "location" {
  description = "Primary Azure region for the resource group and regional resources."
  type        = string
  default     = "australiaeast"
  nullable    = false

  validation {
    condition     = var.location == "australiaeast"
    error_message = "Primary workload location must be australiaeast."
  }
}

variable "static_site_location" {
  description = "Azure Static Web Apps control-plane region (matches the narrow lz-audit-location exception)."
  type        = string
  default     = "eastasia"
  nullable    = false

  validation {
    condition     = var.static_site_location == "eastasia"
    error_message = "static_site_location must remain eastasia to match the narrow policy exception."
  }
}

variable "owner_tag" {
  description = "Value for the required owner tag."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = length(trimspace(var.owner_tag)) > 0
    error_message = "owner_tag must not be empty."
  }
}

variable "cost_centre_tag" {
  description = "Value for the required cost-centre tag."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.cost_centre_tag)) > 0
    error_message = "cost_centre_tag must not be empty."
  }
}

variable "data_classification_tag" {
  description = "Value for the required data-classification tag."
  type        = string
  default     = "public"
  nullable    = false

  validation {
    condition     = contains(["public", "internal", "confidential", "restricted"], var.data_classification_tag)
    error_message = "data_classification_tag must be one of public, internal, confidential, or restricted."
  }
}

variable "extra_tags" {
  description = "Optional additional tags. Reserved Azure prefixes (azure, microsoft, windows) are rejected."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for k in keys(var.extra_tags) :
      !can(regex("^(?i)(azure|microsoft|windows)", k))
    ])
    error_message = "Tag keys must not start with reserved prefixes (azure, microsoft, windows)."
  }
}

variable "worker_storage_account_name" {
  description = "Globally unique Storage Account name for the worker archetype (3-24 lowercase alphanumeric)."
  type        = string
  default     = null

  validation {
    condition     = var.worker_storage_account_name == null || can(regex("^[a-z0-9]{3,24}$", var.worker_storage_account_name))
    error_message = "worker_storage_account_name must be 3-24 lowercase letters or digits."
  }
}

variable "log_analytics_workspace_id" {
  description = "Approved workload Log Analytics workspace ARM resource ID for worker diagnostic logging; never use a platform workspace."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = var.log_analytics_workspace_id == null || try(lower(var.log_analytics_workspace_id) == lower(var.approved_log_workspace_ids.workload), false)
    error_message = "The diagnostic destination must match the approved workload Log Analytics workspace ID."
  }
}

variable "enable_resources" {
  description = "Set true to declare workload baseline resources. Defaults false so offline root validation manages nothing."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  resource_group_name = "rg-${var.repo}-${var.environment}-aue"
  static_site_name    = "stapp-${var.repo}-${var.environment}"

  # All 7 landing-zone baseline tags (ADR-0006).
  common_tags = merge(var.extra_tags, {
    owner                 = var.owner_tag
    environment           = var.environment
    "cost-centre"         = var.cost_centre_tag
    "data-classification" = var.data_classification_tag
    org                   = var.org
    repo                  = var.repo
    "managed-by"          = "terraform"
  })

  create_static_site = var.enable_resources && var.archetype == "static-web"
  create_worker_data = var.enable_resources && var.archetype == "worker"

  blob_log_categories = [
    "StorageRead",
    "StorageWrite",
    "StorageDelete",
  ]
}

resource "azapi_resource" "workload_rg" {
  count = var.enable_resources ? 1 : 0

  type      = "Microsoft.Resources/resourceGroups@2025-04-01"
  name      = local.resource_group_name
  parent_id = "/subscriptions/${nonsensitive(var.subscription_id)}"
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "static_site" {
  count = local.create_static_site ? 1 : 0

  type      = "Microsoft.Web/staticSites@2024-04-01"
  name      = local.static_site_name
  parent_id = azapi_resource.workload_rg[0].id
  location  = var.static_site_location
  tags      = local.common_tags
  body = {
    sku = {
      name = "Free"
      tier = "Free"
    }
    properties = {
      allowConfigFileUpdates   = false
      stagingEnvironmentPolicy = "Enabled"
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "worker_storage" {
  count = local.create_worker_data ? 1 : 0

  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = var.worker_storage_account_name
  parent_id = azapi_resource.workload_rg[0].id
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
      allowSharedKeyAccess         = false
      defaultToOAuthAuthentication = true
      minimumTlsVersion            = "TLS1_2"
      publicNetworkAccess          = "Disabled"
      supportsHttpsTrafficOnly     = true
      networkAcls = {
        bypass        = "None"
        defaultAction = "Deny"
      }
    }
  }

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = var.worker_storage_account_name != null
      error_message = "worker_storage_account_name must be provided when archetype is 'worker'."
    }
  }
}

resource "azapi_resource" "worker_blob_diagnostics" {
  count = local.create_worker_data ? 1 : 0

  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-blob-to-central-law"
  parent_id = "${azapi_resource.worker_storage[0].id}/blobServices/default"
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      logs = [
        for category in local.blob_log_categories : {
          category      = category
          categoryGroup = null
          enabled       = true
          retentionPolicy = {
            days    = 0
            enabled = false
          }
        }
      ]
      metrics = [
        {
          category = "Transaction"
          enabled  = true
          retentionPolicy = {
            days    = 0
            enabled = false
          }
        },
        {
          category = "Capacity"
          enabled  = false
          retentionPolicy = {
            days    = 0
            enabled = false
          }
        }
      ]
    }
  }

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = var.log_analytics_workspace_id != null
      error_message = "log_analytics_workspace_id must be provided when archetype is 'worker'."
    }
  }
}

output "resource_group_name" {
  description = "Standardized workload resource group name."
  value       = local.resource_group_name
}

output "resource_group_id" {
  description = "ARM resource ID of the workload resource group, or null when disabled."
  value       = one(azapi_resource.workload_rg[*].id)
}

output "common_tags" {
  description = "All 7 baseline landing-zone tags plus approved extra tags."
  value       = local.common_tags
  sensitive   = true
}

output "static_site_id" {
  description = "ARM resource ID of the Static Web App, or null when not provisioned."
  value       = one(azapi_resource.static_site[*].id)
}

output "worker_storage_id" {
  description = "ARM resource ID of the private-only worker Storage Account, or null when not provisioned."
  value       = one(azapi_resource.worker_storage[*].id)
  sensitive   = true
}
