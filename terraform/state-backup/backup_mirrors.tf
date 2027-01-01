variable "backup_log_mirrors" {
  description = "Cumulative backup sources to also send to the protected workspace in the existing platform subscription."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition     = length(setsubtract(var.backup_log_mirrors, ["activity", "blob", "job", "vault", "packages", "coordination"])) == 0
    error_message = "Select only existing backup diagnostic sources."
  }
}

locals {
  # Bind the successor to the same trusted subscription. Never accept a caller-selected destination.
  protected_mirror_id = "/subscriptions/${split("/", var.approved_log_workspace_ids.platform)[2]}/resourceGroups/rg-lz-observability-aue/providers/Microsoft.OperationalInsights/workspaces/log-lz-protected-aue"
  backup_sources = {
    activity     = azapi_resource.activity_log_diagnostics
    blob         = azapi_resource.blob_diagnostics
    job          = azapi_resource.job_diagnostics
    vault        = azapi_resource.key_vault_diagnostics
    packages     = azapi_resource.storage_write_audit["packages"]
    coordination = azapi_resource.storage_write_audit["coordination"]
  }
}

resource "azapi_resource" "backup_log_mirror" {
  for_each = var.backup_log_mirrors
  type     = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name     = "diag-recovery-${each.key}-to-protected"
  # AzAPI imports these ARM IDs as unmarked strings. Keep that representation
  # only for the activity mirror. A conditional propagates sensitivity from
  # both branches and would force a write even with identical route settings.
  parent_id = {
    activity = nonsensitive(local.subscription_scope)
    other    = local.backup_sources[each.key].parent_id
  }[each.key == "activity" ? "activity" : "other"]
  body = {
    properties = merge(local.backup_sources[each.key].body.properties, {
      workspaceId = {
        activity = nonsensitive(local.protected_mirror_id)
        other    = local.protected_mirror_id
      }[each.key == "activity" ? "activity" : "other"]
    })
  }
  lifecycle {
    precondition {
      condition     = alltrue([for id in var.approved_log_workspace_ids : lower(id) != lower(local.protected_mirror_id)])
      error_message = "The protected mirror must be separate from both existing destinations."
    }
  }
}

# Recover a route created by Azure when the provider lost the response.
variable "adopt_backup_activity_mirror" {
  description = "Import the existing subscription mirror only during reconciliation."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.adopt_backup_activity_mirror || contains(var.backup_log_mirrors, "activity")
    error_message = "Adopting the activity mirror requires retaining it in backup_log_mirrors."
  }
}

import {
  for_each = var.adopt_backup_activity_mirror ? toset(["activity"]) : toset([])
  to       = azapi_resource.backup_log_mirror[each.key]
  id       = "${local.subscription_scope}/providers/Microsoft.Insights/diagnosticSettings/diag-recovery-activity-to-protected?api-version=2021-05-01-preview"
}
