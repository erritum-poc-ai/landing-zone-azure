variable "stock_compare_dev_vault_name" {
  description = "Optional Stock Compare dev vault name for audit routing. Set privately in HCP."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition = var.stock_compare_dev_vault_name == null ? true : (
      can(regex("^[a-zA-Z][a-zA-Z0-9-]{1,22}[a-zA-Z0-9]$", var.stock_compare_dev_vault_name)) &&
      !strcontains(var.stock_compare_dev_vault_name, "--")
    )
    error_message = "Provide a valid Key Vault name, not a resource path."
  }
}

variable "enable_stock_compare_dev_diagnostics" {
  description = "Opt in after importing the existing Stock Compare dev managed-environment diagnostic setting."
  type        = bool
  default     = false
  nullable    = false
}

# The application root uses the Container Apps azure-monitor mode and receives
# no workspace ID or workspace-key permission. This platform root owns the
# cross-scope diagnostic setting and its existing shared workload destination.
resource "azapi_resource" "stock_compare_dev_environment_logs" {
  count = var.enable_stock_compare_dev_diagnostics ? 1 : 0

  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-stock-dev-logs-to-workload-law"
  parent_id = "${local.subscription_scope}/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.App/managedEnvironments/cae-stock-compare-dev-aue"
  body = {
    properties = {
      workspaceId                 = azapi_resource.log_analytics.id
      logAnalyticsDestinationType = "Dedicated"
      logs = [
        # Azure returns the full category list, including disabled entries.
        for category in [
          "ContainerAppConsoleLogs", "ContainerAppSystemLogs", "ContainerAppHTTPLogs",
          "AppEnvSpringAppConsoleLogs", "AppEnvSessionConsoleLogs",
          "AppEnvSessionPoolEventLogs", "AppEnvSessionLifeCycleLogs",
          ] : {
          category        = category
          categoryGroup   = null
          enabled         = contains(["ContainerAppConsoleLogs", "ContainerAppSystemLogs"], category)
          retentionPolicy = { days = 0, enabled = false }
        }
      ]
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Vault requests can generate audit volume independently of application logs.
resource "azapi_resource" "stock_audit_logs" {
  count     = nonsensitive(var.stock_compare_dev_vault_name != null) ? 1 : 0
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = "log-lz-stock-audit-aue"
  parent_id = azapi_resource.management_rg.id
  location  = var.location
  tags      = local.common_tags
  body      = azapi_resource.platform_log_analytics.body

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "stock_audit_cap_alert" {
  count     = length(azapi_resource.stock_audit_logs)
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-stock-audit-daily-cap"
  parent_id = azapi_resource.management_rg.id
  location  = var.location
  tags      = local.common_tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = merge(azapi_resource.platform_law_daily_cap_alert.body.properties, {
      displayName = "Stock Compare vault audit approaching daily cap"
      description = "Vault audit ingestion reached ${var.law_daily_cap_alert_gb} GB over the last 24 hours. Review the independent 0.5 GB daily cap."
      scopes      = [azapi_resource.stock_audit_logs[0].id]
    })
  }
}

resource "azapi_resource" "stock_compare_dev_vault_audit" {
  count     = nonsensitive(var.stock_compare_dev_vault_name != null) ? 1 : 0
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-vault-audit-to-central-law"
  parent_id = "${local.subscription_scope}/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.KeyVault/vaults/${var.stock_compare_dev_vault_name}"
  body = {
    properties = {
      # Workload-controlled audit volume must not consume protected platform capacity.
      workspaceId = azapi_resource.stock_audit_logs[0].id
      logs = [
        { category = "AuditEvent", enabled = true },
        { category = "AzurePolicyEvaluationDetails", enabled = false }
      ]
      metrics = [{ category = "AllMetrics", enabled = false }]
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

variable "mirror_stock_compare_dev_logs" {
  description = "Copy Stock Compare dev console and system logs to the staged workload workspace while retaining the original route."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.mirror_stock_compare_dev_logs || (var.enable_stock_compare_dev_diagnostics && var.stage_parallel_monitoring)
    error_message = "Mirroring requires both the existing dev diagnostic setting and staged monitoring."
  }
}

# Only the mirror is removable. The original setting remains protected.
resource "azapi_resource" "stock_compare_dev_environment_mirror" {
  count = var.mirror_stock_compare_dev_logs && var.enable_stock_compare_dev_diagnostics && var.stage_parallel_monitoring ? 1 : 0

  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-stock-dev-logs-to-observability"
  parent_id = azapi_resource.stock_compare_dev_environment_logs[0].parent_id
  body = {
    properties = merge(azapi_resource.stock_compare_dev_environment_logs[0].body.properties, {
      workspaceId = azapi_resource.parallel_logs["workload"].id
    })
  }
}

variable "mirror_stock_compare_dev_vault" {
  description = "Also send Stock Compare dev AuditEvent logs to the staged audit workspace."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.mirror_stock_compare_dev_vault || (var.stage_parallel_monitoring && var.stock_compare_dev_vault_name != null)
    error_message = "Vault mirroring requires the existing dev vault and staged audit workspace."
  }
}

resource "azapi_resource" "stock_compare_dev_vault_mirror" {
  count = var.mirror_stock_compare_dev_vault && var.stage_parallel_monitoring && nonsensitive(var.stock_compare_dev_vault_name != null) ? 1 : 0

  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-lz-vault-to-observability"
  parent_id = azapi_resource.stock_compare_dev_vault_audit[0].parent_id
  body = {
    properties = merge(azapi_resource.stock_compare_dev_vault_audit[0].body.properties, {
      workspaceId = azapi_resource.parallel_logs["audit"].id
    })
  }
}
