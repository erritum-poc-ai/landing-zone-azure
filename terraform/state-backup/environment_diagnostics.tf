variable "enable_backup_environment_logs" {
  description = "Send backup Container Apps console and system logs to the staged protected workspace after operator verification."
  type        = bool
  default     = false
  nullable    = false
}

# The operator owns the environment and both schedules. Only this diagnostic
# setting belongs to Terraform. The existing job mirror covers the Function.
resource "azapi_resource" "backup_environment_logs" {
  count = var.enable_backup_environment_logs ? 1 : 0

  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-recovery-environment-to-protected"
  parent_id = "${azapi_resource.backup_rg.id}/providers/Microsoft.App/managedEnvironments/cae-lz-backup-aue"
  body = {
    properties = {
      workspaceId                 = local.protected_mirror_id
      logAnalyticsDestinationType = "Dedicated"
      logs = [
        # Azure returns disabled categories as well as the enabled pair.
        for category in [
          "ContainerAppConsoleLogs", "ContainerAppSystemLogs", "ContainerAppHTTPLogs",
          "AppEnvSpringAppConsoleLogs", "AppEnvSessionConsoleLogs",
          "AppEnvSessionPoolEventLogs", "AppEnvSessionLifeCycleLogs",
          ] : {
          category        = category
          categoryGroup   = null
          enabled         = contains(["ContainerAppConsoleLogs", "ContainerAppSystemLogs"], category)
          retentionPolicy = local.no_diagnostic_retention
        }
      ]
    }
  }

  lifecycle {
    precondition {
      condition     = alltrue([for id in var.approved_log_workspace_ids : lower(id) != lower(local.protected_mirror_id)])
      error_message = "The backup environment must use the separate protected destination."
    }
  }
}
