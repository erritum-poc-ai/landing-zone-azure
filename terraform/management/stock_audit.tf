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

resource "azapi_resource" "stock_compare_dev_vault_audit" {
  count     = nonsensitive(var.stock_compare_dev_vault_name != null) ? 1 : 0
  type      = "Microsoft.Insights/diagnosticSettings@2021-05-01-preview"
  name      = "diag-vault-audit-to-central-law"
  parent_id = "${local.subscription_scope}/resourceGroups/rg-stock-compare-dev-aue/providers/Microsoft.KeyVault/vaults/${var.stock_compare_dev_vault_name}"
  body = {
    properties = {
      workspaceId = azapi_resource.log_analytics.id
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
