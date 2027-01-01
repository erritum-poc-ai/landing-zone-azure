variable "stage_protected_backup_alerts" {
  description = "Stage copies of both backup checks, inactive by default. Assign scoped readers and verify the new log stream before activation."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  backup_checks = {
    scopes     = azapi_resource.platform_missing_backup_alert
    workspaces = azapi_resource.missing_workspace_backup_alert
  }
}

resource "azapi_resource" "protected_backup_alert" {
  for_each  = var.stage_protected_backup_alerts ? toset(["scopes", "workspaces"]) : toset([])
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-protected-backup-${each.key}-missing"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags
  identity {
    type = "SystemAssigned"
  }
  body = {
    properties = merge(local.backup_checks[each.key].body.properties, {
      enabled = var.enable_protected_backup_alerts
      scopes  = [local.protected_mirror_id]
    })
  }
}

variable "enable_protected_backup_alerts" {
  description = "Enable the two staged checks only after confirming fresh backup writes and notification delivery. Leave the original checks running."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.enable_protected_backup_alerts || (var.stage_protected_backup_alerts && contains(var.backup_log_mirrors, "blob"))
    error_message = "Activation requires both staged alerts and the protected Blob diagnostic mirror."
  }
}
