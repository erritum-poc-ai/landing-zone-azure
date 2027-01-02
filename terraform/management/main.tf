terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

variable "management_resource_group_name" {
  description = "Existing management resource group name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.management_resource_group_name))
    error_message = "Provide a valid management resource group name."
  }
}

variable "workload_workspace_name" {
  description = "Existing workload workspace name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]{2,61}[A-Za-z0-9]$", var.workload_workspace_name))
    error_message = "Provide a valid workload workspace name."
  }
}

variable "platform_workspace_name" {
  description = "Existing platform workspace name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]{2,61}[A-Za-z0-9]$", var.platform_workspace_name)) && lower(var.platform_workspace_name) != lower(var.workload_workspace_name)
    error_message = "Provide a valid platform workspace name, distinct from the workload workspace."
  }
}

variable "monthly_budget_name" {
  description = "Existing monthly budget name. Preserve the exact Azure value in HCP Terraform."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.monthly_budget_name))
    error_message = "Provide a valid monthly budget name."
  }
}

variable "parallel_monthly_budget" {
  description = "Optional second subscription budget during migration. Set a distinct name and the first day of the creation month, then keep both values stable."
  type = object({
    name       = string
    start_date = string
  })
  default = null

  validation {
    condition = var.parallel_monthly_budget == null || try(
      can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,89}$", var.parallel_monthly_budget.name)) &&
      lower(var.parallel_monthly_budget.name) != lower(var.monthly_budget_name) &&
      can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01$", var.parallel_monthly_budget.start_date)),
      false
    )
    error_message = "Use a distinct subscription budget name and a start date in YYYY-MM-01 format."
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
  description = "Approved initial subscription UUID. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be an Azure subscription UUID."
  }
}

variable "location" {
  description = "Azure deployment region."
  type        = string
  default     = "australiaeast"
  nullable    = false

  validation {
    condition     = var.location == "australiaeast"
    error_message = "Phase 1 management resources must be deployed in australiaeast."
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
  default     = "prod"
  nullable    = false
}

variable "cost_centre_tag" {
  description = "Value for the required cost-centre tag."
  type        = string
  default     = "azure-platform"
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
    error_message = "budget_amount must be between 1 and 500 for Phase 1."
  }
}

variable "pucca_budget_amount" {
  description = "Monthly alert amount for the pucca-avatar-studio dev resource group (used when workload_budgets is null)."
  type        = number
  default     = 10
  nullable    = false

  validation {
    condition     = var.pucca_budget_amount > 0 && var.pucca_budget_amount <= 500
    error_message = "pucca_budget_amount must be between 1 and 500."
  }
}

variable "workload_budgets" {
  description = "Optional map of per-workload monthly alert-only budgets in the shared subscription, keyed by slug. When null, keeps pucca-avatar-studio-dev."
  type = map(object({
    resource_group_name = string
    amount              = number
  }))
  default = null

  validation {
    condition = var.workload_budgets == null || alltrue([
      for key, budget in coalesce(var.workload_budgets, {}) :
      can(regex("^[a-z0-9][a-z0-9-]*$", key)) &&
      length(trimspace(budget.resource_group_name)) > 0 &&
      budget.amount > 0 && budget.amount <= 500
    ])
    error_message = "Each workload budget needs a lowercase slug key, a non-empty resource_group_name, and an amount between 1 and 500."
  }
}

variable "law_daily_cap_alert_gb" {
  description = "24-hour billable ingestion threshold (GB) that triggers a warning before either 0.5 GB Log Analytics daily cap."
  type        = number
  default     = 0.4
  nullable    = false

  validation {
    condition     = var.law_daily_cap_alert_gb > 0 && var.law_daily_cap_alert_gb < 0.5
    error_message = "law_daily_cap_alert_gb must be greater than 0 and below each 0.5 GB daily cap."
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
    "ResourceHealth",
  ]
  # Azure returns every category. Listing the disabled ones (after the enabled
  # ones, in Azure's order) keeps the plan free of false changes.
  disabled_activity_log_categories = [
    "Recommendation",
  ]
  workload_budgets = var.workload_budgets != null ? var.workload_budgets : {
    pucca-avatar-studio-dev = {
      resource_group_name = "rg-pucca-avatar-studio-dev-aue"
      amount              = var.pucca_budget_amount
    }
  }
  law_daily_cap_query = <<-KQL
    Usage
    | where TimeGenerated > ago(24h)
    | where IsBillable == true
    | summarize BillableGB = sum(Quantity) / 1024.0
  KQL
}

resource "azapi_resource" "management_rg" {
  type      = "Microsoft.Resources/resourceGroups@2024-03-01"
  name      = var.management_resource_group_name
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = !var.stage_platform_labels && var.next_owner_tag == null
      error_message = "The one-time label migration has retired. Remove the staging switch and owner override."
    }
  }
}

# Existing workload-only ingestion tier. Keeping this resource address and name
# preserves deployed diagnostic destinations while its cap remains isolated.
resource "azapi_resource" "log_analytics" {
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = var.workload_workspace_name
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

# Protected platform ingestion tier with capacity independent of workload volume.
resource "azapi_resource" "platform_log_analytics" {
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = var.platform_workspace_name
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
      workspaceId = azapi_resource.platform_log_analytics.id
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

variable "retire_original_monthly_budget" {
  type        = bool
  nullable    = false
  default     = false
  description = "Remove only the original subscription budget after the replacement has been verified."

  validation {
    condition     = !var.retire_original_monthly_budget || var.parallel_monthly_budget != null
    error_message = "Keep a replacement subscription budget when retiring the original."
  }
}

locals {
  subscription_budget_body = {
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
        forecasted_100_percent = {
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

moved {
  from = azapi_resource.monthly_budget
  to   = azapi_resource.monthly_budget[0]
}

resource "azapi_resource" "monthly_budget" {
  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = var.monthly_budget_name
  parent_id = local.subscription_scope
  count     = var.retire_original_monthly_budget ? 0 : 1
  body      = local.subscription_budget_body
}

resource "azapi_resource" "parallel_monthly_budget" {
  count = var.parallel_monthly_budget == null ? 0 : 1

  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = var.parallel_monthly_budget.name
  parent_id = local.subscription_scope
  body = {
    properties = merge(local.subscription_budget_body.properties, {
      timePeriod = {
        startDate = "${var.parallel_monthly_budget.start_date}T00:00:00Z"
      }
    })
  }
}

# Preserve existing state address when migrating pucca_budget to workload_budget.
moved {
  from = azapi_resource.pucca_budget
  to   = azapi_resource.workload_budget["pucca-avatar-studio-dev"]
}

# Workload budgets inside the shared subscription (ADR-0006). Scoped to each
# resource group so untagged charges count. Alerts only; they do not stop spend.
resource "azapi_resource" "workload_budget" {
  for_each = local.workload_budgets

  type      = "Microsoft.Consumption/budgets@2023-11-01"
  name      = "budget-${each.key}-monthly"
  parent_id = "${local.subscription_scope}/resourceGroups/${each.value.resource_group_name}"
  body = {
    properties = {
      category  = "Cost"
      amount    = each.value.amount
      timeGrain = "Monthly"
      timePeriod = {
        startDate = "${var.budget_start_date}T00:00:00Z"
      }
      notifications = local.subscription_budget_body.properties.notifications
    }
  }
}

resource "azapi_resource" "management_alert_action_group" {
  type      = "Microsoft.Insights/actionGroups@2023-01-01"
  name      = "ag-lz-management"
  parent_id = azapi_resource.management_rg.id
  location  = "Global"
  tags      = local.common_tags
  body = {
    properties = {
      enabled        = true
      groupShortName = "lzmgmt"
      emailReceivers = [
        for index, email in var.budget_alert_emails : {
          name                 = "owner-${index + 1}"
          emailAddress         = email
          useCommonAlertSchema = true
        }
      ]
    }
  }
}

# Warn before workload diagnostics reach their isolated 0.5 GB daily cap.
# Grant Log Analytics Reader to the rule identity post-apply.
resource "azapi_resource" "law_daily_cap_alert" {
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-law-daily-cap"
  parent_id = azapi_resource.management_rg.id
  location  = var.location
  tags      = local.common_tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = {
      displayName         = "Workload Log Analytics approaching daily cap"
      description         = "Workload ingestion reached ${var.law_daily_cap_alert_gb} GB over the last 24 hours. Review ingestion by table before the isolated 0.5 GB daily cap interrupts workload collection."
      severity            = 2
      enabled             = true
      scopes              = [azapi_resource.log_analytics.id]
      evaluationFrequency = "PT1H"
      windowSize          = "P1D"
      skipQueryValidation = true
      autoMitigate        = true
      criteria = {
        allOf = [
          {
            query               = local.law_daily_cap_query
            timeAggregation     = "Maximum"
            metricMeasureColumn = "BillableGB"
            operator            = "GreaterThanOrEqual"
            threshold           = var.law_daily_cap_alert_gb
            failingPeriods = {
              numberOfEvaluationPeriods = 1
              minFailingPeriodsToAlert  = 1
            }
          }
        ]
      }
      actions = {
        actionGroups = [azapi_resource.management_alert_action_group.id]
      }
    }
  }
}

# Platform, security and backup-health signals use an independent quota that
# workload runtime volume cannot consume. Grant Log Analytics Reader to the
# rule identity post-apply.
resource "azapi_resource" "platform_law_daily_cap_alert" {
  type      = "Microsoft.Insights/scheduledQueryRules@2023-12-01"
  name      = "alert-lz-platform-law-daily-cap"
  parent_id = azapi_resource.management_rg.id
  location  = var.location
  tags      = local.common_tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    properties = {
      displayName         = "Platform Log Analytics approaching daily cap"
      description         = "Protected platform ingestion reached ${var.law_daily_cap_alert_gb} GB over the last 24 hours. Review ingestion before the independent 0.5 GB daily cap interrupts collection."
      severity            = 2
      enabled             = true
      scopes              = [azapi_resource.platform_log_analytics.id]
      evaluationFrequency = "PT1H"
      windowSize          = "P1D"
      skipQueryValidation = true
      autoMitigate        = true
      criteria = {
        allOf = [
          {
            query               = local.law_daily_cap_query
            timeAggregation     = "Maximum"
            metricMeasureColumn = "BillableGB"
            operator            = "GreaterThanOrEqual"
            threshold           = var.law_daily_cap_alert_gb
            failingPeriods = {
              numberOfEvaluationPeriods = 1
              minFailingPeriodsToAlert  = 1
            }
          }
        ]
      }
      actions = {
        actionGroups = [azapi_resource.management_alert_action_group.id]
      }
    }
  }
}

output "management_resource_group_name" {
  description = "Name of the central management resource group."
  value       = azapi_resource.management_rg.name
}

output "log_analytics_workspace_id" {
  description = "Compatibility output for the capped workload Log Analytics workspace."
  value       = azapi_resource.log_analytics.id
  sensitive   = true
}

output "workload_log_analytics_workspace_id" {
  description = "Resource ID of the capped workload Log Analytics workspace."
  value       = azapi_resource.log_analytics.id
  sensitive   = true
}

output "platform_log_analytics_workspace_id" {
  description = "Resource ID of the independently capped platform and backup Log Analytics workspace."
  value       = azapi_resource.platform_log_analytics.id
  sensitive   = true
}
