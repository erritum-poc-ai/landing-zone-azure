terraform {
  required_version = ">= 1.12, < 2.0"
}

# Retain input validation for the existing HCP workspace without an Azure provider.
variable "workload_resource_group_name" {
  description = "Existing workload resource group name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false
}

variable "approved_log_workspace_ids" {
  description = "Platform-controlled ARM IDs from the applied management outputs. Supply separately from the requested diagnostic destination."
  type        = object({ workload = string, platform = string })
  sensitive   = true
  nullable    = false
}

variable "tenant_id" {
  description = "Approved Entra tenant UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false
}

variable "subscription_id" {
  description = "Approved initial subscription UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false
}

variable "enable_workload_smoke" {
  description = "Retired workspace. Activation is prohibited."
  type        = bool
  default     = false
  nullable    = false
}

variable "location" {
  description = "Azure deployment region."
  type        = string
  default     = "australiaeast"
  nullable    = false
}

variable "owner_tag" {
  description = "Value for the required owner tag. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false
}

variable "storage_account_name" {
  description = "Globally unique Storage Account name (3-24 lowercase letters/digits). Set only in HCP Terraform."
  type        = string
  nullable    = false
}

variable "log_analytics_workspace_id" {
  description = "Resource ID of the capped workload Log Analytics workspace. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false
}

# Preserve the disabled interface for consumers. No live resource IDs exist.
output "workload_resource_group_name" {
  value = null

  precondition {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.workload_resource_group_name))
    error_message = "Provide a valid workload resource group name."
  }

  precondition {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.tenant_id))
    error_message = "tenant_id must be a tenant UUID."
  }

  precondition {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }

  precondition {
    condition     = !var.enable_workload_smoke
    error_message = "This workspace is retired. Request a separately reviewed deployment."
  }

  precondition {
    condition     = var.location == "australiaeast"
    error_message = "Phase 1 workload-smoke resources must be deployed in australiaeast."
  }

  precondition {
    condition     = length(trimspace(var.owner_tag)) > 0
    error_message = "owner_tag must not be empty."
  }
}

output "storage_account_id" {
  value     = null
  sensitive = true

  precondition {
    condition = try(
      lower(var.approved_log_workspace_ids.workload) != lower(var.approved_log_workspace_ids.platform) &&
      alltrue([for id in var.approved_log_workspace_ids :
        can(regex("(?i)^/subscriptions/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", id))
      ]), false
    )
    error_message = "Provide distinct workload and platform Log Analytics ARM IDs from management."
  }

  precondition {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "storage_account_name must be 3 to 24 lowercase letters or digits."
  }

  precondition {
    condition     = lower(var.log_analytics_workspace_id) == lower(var.approved_log_workspace_ids.workload)
    error_message = "The diagnostic destination must match the approved workload Log Analytics workspace ID."
  }
}
