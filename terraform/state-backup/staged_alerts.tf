variable "stage_protected_backup_alerts" {
  description = "Create inactive copies of both backup checks. Assign scoped readers and verify the new log stream before activation."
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
      enabled = false
      scopes  = [local.protected_mirror_id]
    })
  }
}
