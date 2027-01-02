# Azure rejects in-place changes to a scheduled query rule's workspace.
# Keep the original resource at its existing state address during migration.
variable "retain_legacy_backup_alert" {
  description = "Keep the original workload-scoped rule and identity in the existing deployment. The retained rule is disabled by default."
  type        = bool
  default     = false
  nullable    = false
}

variable "enable_legacy_backup_alert" {
  description = "Temporarily re-enable the retained workload-scoped alert for an approved rollback."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.enable_legacy_backup_alert || var.retain_legacy_backup_alert
    error_message = "Only a retained legacy alert can be re-enabled."
  }
}

locals {
  platform_alert_import_id    = "${local.subscription_scope}/resourceGroups/${var.backup_resource_group_name}/providers/Microsoft.Insights/scheduledQueryRules/alert-lz-state-backup-platform-missing?api-version=2023-12-01"
  legacy_log_workspace_id     = var.approved_log_workspace_ids.workload
  legacy_missing_backup_query = <<-KQL
    StorageBlobLogs
    | where TimeGenerated > ago(26h)
    | where AccountName == "${var.storage_account_name}"
    | where OperationName == "PutBlob" and toint(StatusCode) == 201
    | where Uri contains "/tfstate-backups/runs/"
    | summarize Runs = count()
  KQL
}

moved {
  from = azapi_resource.missing_backup_alert
  to   = azapi_resource.missing_backup_alert[0]
}

resource "azapi_resource" "missing_backup_alert" {
  count     = var.retain_legacy_backup_alert ? 1 : 0
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-state-backup-missing"
  parent_id = azapi_resource.backup_rg.id
  location  = var.location
  tags      = local.common_tags

  # Preserve the original identity and immutable scope for rollback.
  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = {
      displayName         = "State backup missing"
      description         = "No successful state backup run in the last 26 hours. The job failed or did not run."
      severity            = 1
      enabled             = var.enable_legacy_backup_alert
      scopes              = [local.legacy_log_workspace_id]
      evaluationFrequency = "PT1H"
      windowSize          = "P2D"
      skipQueryValidation = true
      autoMitigate        = true
      criteria = {
        allOf = [
          {
            query               = local.legacy_missing_backup_query
            timeAggregation     = "Total"
            metricMeasureColumn = "Runs"
            operator            = "LessThan"
            threshold           = 1
            failingPeriods = {
              numberOfEvaluationPeriods = 1
              minFailingPeriodsToAlert  = 1
            }
          }
        ]
      }
      actions = {
        actionGroups = [azapi_resource.alert_action_group.id]
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# The operator already provisioned the platform rule and granted its
# managed identity access. Adopt the resource without replacing that identity.
variable "adopt_platform_backup_alert" {
  type        = bool
  default     = false
  nullable    = false
  description = "Import the operator-created platform rule in the existing deployment only."
}

import {
  for_each = var.adopt_platform_backup_alert ? toset(["platform"]) : toset([])
  to       = azapi_resource.platform_missing_backup_alert
  id       = local.platform_alert_import_id
}
