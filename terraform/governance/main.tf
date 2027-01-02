terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "initial_management_group_id" {
  description = "Existing initial management group id. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_.()-]{0,89}$", var.initial_management_group_id))
    error_message = "Provide a valid initial management group id."
  }
}

variable "tenant_id" {
  description = "ID of the approved Entra tenant and its Azure Tenant Root Group. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.tenant_id))
    error_message = "tenant_id must be a tenant UUID."
  }
}

variable "subscription_id" {
  description = "Approved initial subscription UUID for provider configuration and placement in the initial non-production management group."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

variable "backup_subscription_id" {
  description = "Optional dedicated backup subscription UUID to place under lz-platform. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = var.backup_subscription_id == null || can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.backup_subscription_id))
    error_message = "backup_subscription_id must be an Azure subscription UUID when set."
  }

  validation {
    condition     = var.backup_subscription_id == null || lower(var.backup_subscription_id) != lower(var.subscription_id)
    error_message = "backup_subscription_id must be separate from the initial subscription_id."
  }
}

variable "prod_subscription_id" {
  description = "Optional dedicated production subscription UUID to place under lz-prod. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = var.prod_subscription_id == null || can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.prod_subscription_id))
    error_message = "prod_subscription_id must be an Azure subscription UUID when set."
  }

  validation {
    condition     = var.prod_subscription_id == null || lower(var.prod_subscription_id) != lower(var.subscription_id)
    error_message = "prod_subscription_id must be separate from the initial subscription_id."
  }

  validation {
    condition     = var.prod_subscription_id == null || var.backup_subscription_id == null || lower(var.prod_subscription_id) != lower(var.backup_subscription_id)
    error_message = "prod_subscription_id must be separate from backup_subscription_id."
  }
}

provider "azapi" {
  tenant_id                  = var.tenant_id
  subscription_id            = var.subscription_id
  use_cli                    = false
  skip_provider_registration = true
}

locals {
  # Shared by the deployed group and its policy definitions and assignments.
  # Changing this label is an Azure update, independent of documentation naming.
  initial_group_display_name = "Original Workloads"

  management_group_type = "Microsoft.Management/managementGroups@2023-04-01"
  tenant_root_id        = "/providers/Microsoft.Management/managementGroups/${var.tenant_id}"
}

# The ARM scope is the tenant. Azure uses the request body to set the parent
# within the management group hierarchy.
resource "azapi_resource" "intermediate_root" {
  type      = local.management_group_type
  name      = "lz-root"
  parent_id = "/"
  body = {
    properties = {
      displayName = "Landing Zone Root"
      details     = { parent = { id = local.tenant_root_id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "branch" {
  for_each = {
    lz-platform      = "Platform"
    lz-landing-zones = "Landing Zones"
  }

  type      = local.management_group_type
  name      = each.key
  parent_id = "/"
  body = {
    properties = {
      displayName = each.value
      details     = { parent = { id = azapi_resource.intermediate_root.id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "initial_group" {
  type      = local.management_group_type
  name      = var.initial_management_group_id
  parent_id = "/"
  body = {
    properties = {
      displayName = local.initial_group_display_name
      details     = { parent = { id = azapi_resource.branch["lz-landing-zones"].id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "workload_group" {
  for_each = {
    lz-nonprod = "Non-Production"
    lz-prod    = "Production Workloads"
  }

  type      = local.management_group_type
  name      = each.key
  parent_id = "/"
  body = {
    properties = {
      displayName = each.value
      details     = { parent = { id = azapi_resource.branch["lz-landing-zones"].id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Empty siblings for the placement drill. Subscription moves are operator-led.
resource "azapi_resource" "move_sandbox" {
  for_each = {
    lz-move-a = "Subscription Move Sandbox A"
    lz-move-b = "Subscription Move Sandbox B"
  }

  type      = local.management_group_type
  name      = each.key
  parent_id = "/"
  body = {
    properties = {
      displayName = each.value
      details     = { parent = { id = azapi_resource.branch["lz-landing-zones"].id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "initial_subscription_placement" {
  type = "Microsoft.Management/managementGroups/subscriptions@2023-04-01"
  # AzAPI imports the ARM resource name without a sensitivity mark. Match
  # that representation to avoid scheduling an update to an identical name.
  # The input remains sensitive in HCP; plan details stay in the workspace.
  name      = nonsensitive(var.subscription_id)
  parent_id = azapi_resource.initial_group.id
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "backup_subscription_placement" {
  count     = var.backup_subscription_id == null ? 0 : 1
  type      = "Microsoft.Management/managementGroups/subscriptions@2023-04-01"
  name      = nonsensitive(var.backup_subscription_id)
  parent_id = azapi_resource.branch["lz-platform"].id
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "prod_subscription_placement" {
  count     = var.prod_subscription_id == null ? 0 : 1
  type      = "Microsoft.Management/managementGroups/subscriptions@2023-04-01"
  name      = nonsensitive(var.prod_subscription_id)
  parent_id = azapi_resource.workload_group["lz-prod"].id
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}
