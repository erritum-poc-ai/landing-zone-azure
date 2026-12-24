terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "tenant_id" {
  description = "Approved Entra tenant UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.tenant_id))
    error_message = "tenant_id must be a tenant UUID."
  }
}

variable "subscription_id" {
  description = "Approved pilot subscription UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

variable "location" {
  description = "Pilot Azure region."
  type        = string
  default     = "australiaeast"
  nullable    = false

  validation {
    condition     = var.location == "australiaeast"
    error_message = "Phase 1 pilot management resources must be deployed in australiaeast."
  }
}

variable "owner_tag" {
  description = "Value for the required owner tag. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = length(trimspace(var.owner_tag)) > 0
    error_message = "owner_tag must not be empty."
  }
}

variable "environment_tag" {
  description = "Value for the required environment tag."
  type        = string
  default     = "pilot"
  nullable    = false
}

variable "cost_centre_tag" {
  description = "Value for the required cost-centre tag."
  type        = string
  default     = "azure-pilot"
  nullable    = false
}

variable "data_classification_tag" {
  description = "Value for the required data-classification tag."
  type        = string
  default     = "internal"
  nullable    = false
}

variable "org_tag" {
  description = "Value for the ADR-0006 org tag."
  type        = string
  default     = "erritum-poc-ai"
  nullable    = false
}

variable "repo_tag" {
  description = "Value for the ADR-0006 repo tag."
  type        = string
  default     = "landing-zone-azure"
  nullable    = false
}

variable "managed_by_tag" {
  description = "Value for the ADR-0006 managed-by tag."
  type        = string
  default     = "terraform"
  nullable    = false
}

variable "budget_amount" {
  description = "Monthly Azure Consumption budget alert amount in the subscription's billing currency."
  type        = number
  default     = 20
  nullable    = false

  validation {
    condition     = var.budget_amount > 0 && var.budget_amount <= 500
    error_message = "budget_amount must be between 1 and 500 for the Phase 1 pilot."
  }
}

variable "stock_compare_budget_amount" {
  description = "Monthly alert amount for the stock-compare dev resource group, in the billing currency."
  type        = number
  default     = 10
  nullable    = false

  validation {
    condition     = var.stock_compare_budget_amount > 0 && var.stock_compare_budget_amount <= 500
    error_message = "stock_compare_budget_amount must be between 1 and 500."
  }
}

variable "budget_start_date" {
  description = "First day of the budget start month in YYYY-MM-01 format."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01$", var.budget_start_date))
    error_message = "budget_start_date must be the first day of a month in YYYY-MM-01 format."
  }
}

variable "budget_alert_emails" {
  description = "Recipient email addresses for monthly budget notifications. Set only in HCP Terraform."
  type        = list(string)
  sensitive   = true
  nullable    = false

  validation {
    condition = (
      length(var.budget_alert_emails) > 0 &&
      alltrue([for email in var.budget_alert_emails : can(regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", email))])
    )
    error_message = "budget_alert_emails must contain at least one valid email address."
  }
}

provider "azapi" {
  tenant_id                  = var.tenant_id
  subscription_id            = var.subscription_id
  use_cli                    = false
  skip_provider_registration = true
}

locals {
  subscription_scope = "/subscriptions/${var.subscription_id}"
  common_tags = {
    owner               = var.owner_tag
    environment         = var.environment_tag
    cost-centre         = var.cost_centre_tag
    data-classification = var.data_classification_tag
    org                 = var.org_tag
    repo                = var.repo_tag
    managed-by          = var.managed_by_tag
  }
  activity_log_categories = [
    "Administrative",
    "Security",
    "ServiceHealth",
    "Alert",
    "Policy",
    "Autoscale",
  ]
  # Azure returns every category. Listing the disabled ones (after the enabled
  # ones, in Azure's order) keeps the plan free of false changes.
  disabled_activity_log_categories = [
    "Recommendation",
    "ResourceHealth",
  ]
}

resource "azapi_resource" "management_rg" {
  type      = "Microsoft.Resources/resourceGroups@2024-03-01"
  name      = "rg-lz-pilot-management-aue"
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "log_analytics" {
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = "log-lz-pilot-aue"
  parent_id = azapi_resource.management_rg.id
  location  = var.location
  tags      = local.common_tags
  body = {
    properties = {
      sku = {
        name = "PerGB2018"
      }
      retentionInDays = 90
      workspaceCapping = {
        dailyQuotaGb = 0.5
      }
      publicNetworkAccessForIngestion = "Enabled"
      publicNetworkAccessForQuery     = "Enabled"
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "activity_log_diagnostics" {
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-activity-to-central-law"
  parent_id = local.subscription_scope
  body = {
    properties = {
      workspaceId = azapi_resource.log_analytics.id
      logs = [
        for category in concat(local.activity_log_categories, local.disabled_activity_log_categories) : {
          category      = category
          categoryGroup = null
          enabled       = contains(local.activity_log_categories, category)
        }
      ]
    }
  }
}

resource "azapi_resource" "monthly_budget" {
  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = "budget-lz-pilot-monthly"
  parent_id = local.subscription_scope
  body = {
    properties = {
      category  = "Cost"
      amount    = var.budget_amount
      timeGrain = "Monthly"
      timePeriod = {
        startDate = "${var.budget_start_date}T00:00:00Z"
      }
      notifications = {
        actual_50 = {
          enabled       = true
          operator      = "GreaterThanOrEqualTo"
          threshold     = 50
          thresholdType = "Actual"
          contactEmails = var.budget_alert_emails
        }
        actual_80 = {
          enabled       = true
          operator      = "GreaterThanOrEqualTo"
          threshold     = 80
          thresholdType = "Actual"
          contactEmails = var.budget_alert_emails
        }
        actual_100 = {
          enabled       = true
          operator      = "GreaterThanOrEqualTo"
          threshold     = 100
          thresholdType = "Actual"
          contactEmails = var.budget_alert_emails
        }
        forecasted_100 = {
          enabled       = true
          operator      = "GreaterThanOrEqualTo"
          threshold     = 100
          thresholdType = "Forecasted"
          contactEmails = var.budget_alert_emails
        }
      }
    }
  }
}

# Workload budget inside the shared pilot subscription (ADR-0006). Scoped to the
# resource group so untagged charges count. Alerts only; it does not stop spend.
resource "azapi_resource" "stock_compare_budget" {
  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = "budget-stock-compare-dev-monthly"
  parent_id = "${local.subscription_scope}/resourceGroups/rg-stock-compare-dev-aue"
  body = {
    properties = {
      category  = "Cost"
      amount    = var.stock_compare_budget_amount
      timeGrain = "Monthly"
      timePeriod = {
        startDate = "${var.budget_start_date}T00:00:00Z"
      }
      notifications = azapi_resource.monthly_budget.body.properties.notifications
    }
  }
}

output "management_resource_group_name" {
  description = "Name of the central pilot management resource group."
  value       = azapi_resource.management_rg.name
}

output "log_analytics_workspace_id" {
  description = "Resource ID of the central pilot Log Analytics workspace."
  value       = azapi_resource.log_analytics.id
  sensitive   = true
}
