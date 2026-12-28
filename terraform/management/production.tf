variable "production_monitoring" {
  description = "Optional dedicated production subscription and alert-only budget. Supply privately in HCP."
  type = object({
    subscription_id = string
    monthly_amount  = number
    start_date      = string
  })
  sensitive = true
  default   = null

  validation {
    condition = var.production_monitoring == null ? true : (
      can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.production_monitoring.subscription_id)) &&
      lower(var.production_monitoring.subscription_id) != lower(var.subscription_id) &&
      var.production_monitoring.monthly_amount >= 1 &&
      var.production_monitoring.monthly_amount <= 500 &&
      can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01$", var.production_monitoring.start_date))
    )
    error_message = "Use a separate production subscription, a monthly amount from 1 to 500 and a YYYY-MM-01 start date."
  }
}

locals {
  # Only the presence of the optional configuration is public.
  production_enabled = nonsensitive(var.production_monitoring != null)
  production_scope   = local.production_enabled ? "/subscriptions/${var.production_monitoring.subscription_id}" : null
}

resource "azapi_resource" "production_activity_log" {
  count     = local.production_enabled ? 1 : 0
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-activity-to-central-law"
  parent_id = local.production_scope
  body      = azapi_resource.activity_log_diagnostics.body

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "production_budget" {
  count     = local.production_enabled ? 1 : 0
  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = "budget-lz-prod-monthly"
  parent_id = local.production_scope
  body = {
    properties = {
      category  = "Cost"
      amount    = var.production_monitoring.monthly_amount
      timeGrain = "Monthly"
      timePeriod = {
        startDate = "${var.production_monitoring.start_date}T00:00:00Z"
      }
      notifications = azapi_resource.monthly_budget.body.properties.notifications
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
