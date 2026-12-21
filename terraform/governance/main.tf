terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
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
  description = "Approved pilot subscription UUID for provider configuration and placement under lz-pilot."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

provider "azapi" {
  tenant_id                  = var.tenant_id
  subscription_id            = var.subscription_id
  use_cli                    = false
  skip_provider_registration = true
}

locals {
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

resource "azapi_resource" "pilot" {
  type      = local.management_group_type
  name      = "lz-pilot"
  parent_id = "/"
  body = {
    properties = {
      displayName = "Pilot"
      details     = { parent = { id = azapi_resource.branch["lz-landing-zones"].id } }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# One-time adoption of the verified Azure association. Remove this block after
# the owner applies an import-only plan and verifies the managed placement.
import {
  to = azapi_resource.pilot_subscription_placement
  id = "/providers/Microsoft.Management/managementGroups/lz-pilot/subscriptions/${var.subscription_id}?api-version=2023-04-01"
}

resource "azapi_resource" "pilot_subscription_placement" {
  type = "Microsoft.Management/managementGroups/subscriptions@2023-04-01"
  # AzAPI imports the ARM resource name without a sensitivity mark. Match
  # that representation to avoid scheduling an update to an identical name.
  # The input remains sensitive in HCP; plan details stay in the workspace.
  name      = nonsensitive(var.subscription_id)
  parent_id = azapi_resource.pilot.id
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}
