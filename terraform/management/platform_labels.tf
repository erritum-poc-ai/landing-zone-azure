variable "stage_platform_labels" {
  description = "One-run switch to merge environment and owner on the existing platform inventory."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition = !var.stage_platform_labels || (
      var.environment_tag == "pilot" && var.cost_centre_tag == "azure-platform" &&
      var.stage_parallel_monitoring && var.stock_compare_dev_vault_name != null && try(trimspace(var.next_owner_tag) != "" && var.next_owner_tag != var.owner_tag, false)
    )
    error_message = "Confirm the original inventory, current labels and a distinct owner before staging."
  }
}

variable "next_owner_tag" {
  description = "Proposed team handle for the one-time merge. Supply privately."
  type        = string
  sensitive   = true
  default     = null
}

locals {
  management_tag_scopes = merge({
    group               = azapi_resource.management_rg.id
    action_group        = azapi_resource.management_alert_action_group.id
    workload_logs       = azapi_resource.log_analytics.id
    platform_logs       = azapi_resource.platform_log_analytics.id
    workload_alert      = azapi_resource.law_daily_cap_alert.id
    platform_alert      = azapi_resource.platform_law_daily_cap_alert.id
    audit_alert         = try(azapi_resource.stock_audit_cap_alert[0].id, "")
    audit_logs          = try(azapi_resource.stock_audit_logs[0].id, "")
    staged_group        = try(azapi_resource.parallel_monitoring_rg[0].id, "")
    staged_action_group = try(azapi_resource.parallel_action_group[0].id, "")
    },
    { for key, item in azapi_resource.parallel_logs : "staged_logs_${key}" => item.id },
    { for key, item in azapi_resource.parallel_cap_alert : "staged_alert_${key}" => item.id }
  )
}

resource "azapi_resource_action" "merge_platform_labels" {
  for_each    = var.stage_platform_labels ? local.management_tag_scopes : {}
  type        = "Microsoft.Resources/tags@2021-04-01"
  resource_id = "${each.value}/providers/Microsoft.Resources/tags/default"
  method      = "PATCH"
  when        = "apply"
  body = {
    operation = "Merge"
    properties = {
      tags = { environment = "prod", owner = var.next_owner_tag }
    }
  }
  response_export_values = []
}
