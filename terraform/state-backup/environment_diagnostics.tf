variable "enable_backup_environment_logs" {
  description = "Send backup Container Apps console and system logs to the staged protected workspace after operator verification."
  type        = bool
  default     = false
  nullable    = false
}

variable "use_backup_environment_service_defaults" {
  description = "Preserve Azure's null table selector and disabled AllMetrics entry after verifying dedicated-table delivery."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.use_backup_environment_service_defaults || var.enable_backup_environment_logs
    error_message = "Service defaults require the backup environment setting."
  }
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
      # AzAPI imports this same ARM ID unmarked on the existing activity mirror.
      workspaceId                 = nonsensitive(local.protected_mirror_id)
      logAnalyticsDestinationType = var.use_backup_environment_service_defaults ? null : "Dedicated"
      metrics = [{
        category        = "AllMetrics"
        enabled         = false
        retentionPolicy = local.no_diagnostic_retention
      }]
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

variable "adopt_backup_environment_logs" {
  description = "Import the operator-created diagnostic setting during reconciliation only."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.adopt_backup_environment_logs || var.enable_backup_environment_logs
    error_message = "Enable backup environment logging before adopting its existing diagnostic setting."
  }
}

locals {
  backup_environment_setting_id = "${local.subscription_scope}/resourceGroups/${var.backup_resource_group_name}/providers/Microsoft.App/managedEnvironments/cae-lz-backup-aue/providers/Microsoft.Insights/diagnosticSettings/diag-recovery-environment-to-protected?api-version=2021-05-01-preview"
}

import {
  for_each = var.adopt_backup_environment_logs && var.enable_backup_environment_logs ? toset(["environment"]) : toset([])
  to       = azapi_resource.backup_environment_logs[0]
  id       = local.backup_environment_setting_id
}
