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
  description = "Approved pilot subscription for provider configuration only. This root does not move subscriptions."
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

# One-time adoption of lz-root (created on initial PUT before post-create GET
# failed prior to state write). Remove this import block in a follow-up PR
# after the governance apply succeeds.
import {
  to = azapi_resource.intermediate_root
  id = "/providers/Microsoft.Management/managementGroups/lz-root?api-version=2023-04-01"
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
