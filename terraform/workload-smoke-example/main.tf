terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "workload_resource_group_name" {
  description = "Existing workload resource group name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.workload_resource_group_name))
    error_message = "Provide a valid workload resource group name."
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
  description = "Approved initial subscription UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

variable "enable_workload_smoke" {
  description = "Opt in to the temporary workload smoke resources after reviewing their plan."
  type        = bool
  default     = false
  nullable    = false
}

variable "location" {
  description = "Azure deployment region."
  type        = string
  default     = "australiaeast"
  nullable    = false

  validation {
    condition     = var.location == "australiaeast"
    error_message = "Phase 1 workload-smoke resources must be deployed in australiaeast."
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
  default     = "sandbox"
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
  default     = "internal"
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
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "storage_account_name must be 3 to 24 lowercase letters or digits."
  }
}

variable "log_analytics_workspace_id" {
  description = "Resource ID of the capped workload Log Analytics workspace. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = lower(var.log_analytics_workspace_id) == lower(var.approved_log_workspace_ids.workload)
    error_message = "The diagnostic destination must match the approved workload Log Analytics workspace ID."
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
}

moved {
  from = azapi_resource.workload_rg
  to   = azapi_resource.workload_rg[0]
}

moved {
  from = azapi_resource.storage_account
  to   = azapi_resource.storage_account[0]
}

moved {
  from = azapi_resource.blob_diagnostics
  to   = azapi_resource.blob_diagnostics[0]
}

resource "azapi_resource" "workload_rg" {
  count = var.enable_workload_smoke ? 1 : 0

  # Newer API versions require an AzAPI provider schema update.
  type      = "Microsoft.Resources/resourceGroups@2025-04-01"
  name      = var.workload_resource_group_name
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "storage_account" {
  count     = var.enable_workload_smoke ? 1 : 0
  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = var.storage_account_name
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
  }
}

resource "azapi_resource" "blob_diagnostics" {
  count     = var.enable_workload_smoke ? 1 : 0
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-blob-to-central-law"
  parent_id = "${azapi_resource.storage_account[0].id}/blobServices/default"
  body = {
    properties = {
      workspaceId = var.log_analytics_workspace_id
      logs = [
        for category in local.blob_log_categories : {
          category = category
          enabled  = true
        }
      ]
      metrics = [
        {
          category = "Transaction"
          enabled  = true
        }
      ]
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

output "workload_resource_group_name" {
  description = "Name of the workload-smoke resource group, or null when disabled."
  value       = one(azapi_resource.workload_rg[*].name)
}

output "storage_account_id" {
  description = "Resource ID of the private-only smoke Storage Account, or null when disabled."
  value       = one(azapi_resource.storage_account[*].id)
  sensitive   = true
}
