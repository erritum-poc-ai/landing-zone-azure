variable "stage_platform_labels" {
  description = "One-run switch to merge environment and owner on the existing platform inventory."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition = !var.stage_platform_labels || (
      var.environment_tag == "pilot" && var.cost_centre_tag == "azure-platform" &&
      var.retain_legacy_backup_alert && var.backup_tag_migration_source == null && try(trimspace(var.next_owner_tag) != "" && var.next_owner_tag != var.owner_tag, false)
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

resource "azapi_resource_action" "merge_platform_labels" {
  for_each    = var.stage_platform_labels ? local.backup_tag_scopes : {}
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
