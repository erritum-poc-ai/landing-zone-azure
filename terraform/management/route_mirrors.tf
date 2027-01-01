variable "diagnostic_mirrors" {
  description = "Cumulative set of extra routes. Omission removes a copy, never its original."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition = length(setsubtract(var.diagnostic_mirrors, ["activity", "production"])) == 0 && (
      length(var.diagnostic_mirrors) == 0 || var.stage_parallel_monitoring
      ) && (
      !contains(var.diagnostic_mirrors, "production") || local.production_enabled
    )
    error_message = "Select only configured sources and stage monitoring first."
  }
}

locals {
  mirror_sources = {
    activity   = azapi_resource.activity_log_diagnostics
    production = one(azapi_resource.production_activity_log)
  }
}

resource "azapi_resource" "diagnostic_mirror" {
  for_each  = var.diagnostic_mirrors
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-lz-${each.key}-to-observability"
  parent_id = local.mirror_sources[each.key].parent_id
  body = {
    properties = merge(local.mirror_sources[each.key].body.properties, {
      workspaceId = azapi_resource.parallel_logs["platform"].id
    })
  }
}
