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
  for_each  = var.backup_log_mirrors
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-recovery-${each.key}-to-protected"
  parent_id = local.backup_sources[each.key].parent_id
  body = {
    properties = merge(local.backup_sources[each.key].body.properties, { workspaceId = local.protected_mirror_id })
  }
  lifecycle {
    precondition {
      condition     = alltrue([for id in var.approved_log_workspace_ids : lower(id) != lower(local.protected_mirror_id)])
      error_message = "The protected mirror must be separate from both existing destinations."
    }
  }
}
