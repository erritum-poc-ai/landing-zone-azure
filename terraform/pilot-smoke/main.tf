terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

provider "azapi" {
  subscription_id            = var.subscription_id
  use_cli                    = false
  skip_provider_registration = true
  enable_preflight           = false
}

variable "subscription_id" {
  description = "ID of the approved non-production Azure subscription. Set only in the HCP workspace."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

variable "tag_operation" {
  description = "Use Merge for the smoke test or Delete for the separately reviewed cleanup. There is no default."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["Merge", "Delete"], var.tag_operation)
    error_message = "tag_operation must be Merge or Delete. Replace is not allowed."
  }
}

locals {
  resource_group_id = "/subscriptions/${var.subscription_id}/resourceGroups/rg-azure-pilot-bootstrap"
  tag_key           = "lz-pilot-smoke-test"
  tag_value         = "hcp-terraform"
}

data "azapi_resource" "pilot" {
  type                   = "Microsoft.Resources/resourceGroups@2021-04-01"
  resource_id            = local.resource_group_id
  response_export_values = ["location", "tags"]
}

# The Tags API merges or deletes exactly the supplied tag; it never replaces the tag set.
resource "azapi_resource_action" "smoke_tag" {
  type        = "Microsoft.Resources/tags@2021-04-01"
  resource_id = "${local.resource_group_id}/providers/Microsoft.Resources/tags/default"
  method      = "PATCH"
  when        = "apply"

  body = {
    operation = var.tag_operation
    properties = {
      tags = { (local.tag_key) = local.tag_value }
    }
  }

  lifecycle {
    precondition {
      condition = alltrue([
        for prefix in ["microsoft", "azure", "windows"] : !startswith(lower(local.tag_key), prefix)
      ])
      error_message = "The smoke-test tag name must not start with microsoft, azure, or windows."
    }

    precondition {
      condition     = try(data.azapi_resource.pilot.output.location, null) == "australiaeast"
      error_message = "The pilot resource group must already exist in Australia East."
    }

    precondition {
      condition = alltrue([
        for key, value in coalesce(try(data.azapi_resource.pilot.output.tags, null), {}) :
        lower(key) != local.tag_key || value == local.tag_value
      ])
      error_message = "The reserved smoke-test tag has a different value. Stop and check who owns it."
    }
  }
}
