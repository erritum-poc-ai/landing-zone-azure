# Staging alone leaves all live routes and outputs unchanged.
variable "stage_parallel_monitoring" {
  description = "Stage isolated Log Analytics destinations and inactive cap alerts. Keep enabled after creation to retain protected resources."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  parallel_monitoring_names = merge({
    workload = "log-lz-workload-aue"
    platform = "log-lz-protected-aue"
  }, length(azapi_resource.stock_audit_logs) == 1 ? { audit = "log-lz-vault-audit-aue" } : {})
  parallel_monitoring_targets = var.stage_parallel_monitoring ? local.parallel_monitoring_names : {}
}

resource "azapi_resource" "parallel_monitoring_rg" {
  count     = var.stage_parallel_monitoring ? 1 : 0
  type      = "Microsoft.Resources/resourceGroups@2024-03-01"
  name      = "rg-lz-observability-aue"
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = lower(var.management_resource_group_name) != "rg-lz-observability-aue"
      error_message = "The staging group must be distinct from the active management group."
    }
  }
}

resource "azapi_resource" "parallel_logs" {
  for_each  = local.parallel_monitoring_targets
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = each.value
  parent_id = azapi_resource.parallel_monitoring_rg[0].id
  location  = var.location
  tags      = local.common_tags
  body      = each.key == "workload" ? azapi_resource.log_analytics.body : azapi_resource.platform_log_analytics.body

  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = !contains([lower(var.workload_workspace_name), lower(var.platform_workspace_name)], lower(each.value))
      error_message = "A staged workspace name conflicts with a live destination."
    }
  }
}

resource "azapi_resource" "parallel_action_group" {
  count     = var.stage_parallel_monitoring ? 1 : 0
  type      = "Microsoft.Insights/actionGroups@2023-01-01"
  name      = "ag-lz-observability"
  parent_id = azapi_resource.parallel_monitoring_rg[0].id
  location  = "Global"
  tags      = local.common_tags
  body = {
    properties = merge(azapi_resource.management_alert_action_group.body.properties, {
      groupShortName = "lzobserve"
    })
  }
}

# Enable only after each identity has reader access to its own workspace.
resource "azapi_resource" "parallel_cap_alert" {
  for_each  = local.parallel_monitoring_targets
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-observe-${each.key}-daily-cap"
  parent_id = azapi_resource.parallel_monitoring_rg[0].id
  location  = var.location
  tags      = local.common_tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = merge(azapi_resource.platform_law_daily_cap_alert.body.properties, {
      displayName = "Staged ${each.key} Log Analytics approaching daily cap"
      description = "Review ${each.key} ingestion before the independent daily quota is reached."
      enabled     = contains(var.active_parallel_cap_alerts, each.key)
      scopes      = [azapi_resource.parallel_logs[each.key].id]
      actions     = { actionGroups = [azapi_resource.parallel_action_group[0].id] }
    })
  }
}

variable "active_parallel_cap_alerts" {
  description = "Cumulative list of tested alert identities to activate after delivery verification."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition     = length(setsubtract(var.active_parallel_cap_alerts, keys(local.parallel_monitoring_targets))) == 0
    error_message = "Only staged cap rules can be enabled."
  }
}
