# One-shot migration. Keep the normal tag input unchanged until the merge is verified.
variable "backup_tag_migration_source" {
  description = "Expected current cost centre for a one-time merge to azure-platform. Null disables all actions."
  type        = string
  default     = null
  validation {
    condition = var.backup_tag_migration_source == null || (
      try(trimspace(var.backup_tag_migration_source), "") != "" &&
      var.backup_tag_migration_source != "azure-platform" &&
      var.backup_tag_migration_source == var.cost_centre_tag &&
      var.retain_legacy_backup_alert
    )
    error_message = "Confirm the current non-target cost centre and the original backup inventory before migrating."
  }
}

locals {
  backup_tag_scopes = {
    group         = azapi_resource.backup_rg.id
    storage       = azapi_resource.backup_storage_account.id
    nsg           = azapi_resource.job_nsg.id
    network       = azapi_resource.backup_vnet.id
    identity      = azapi_resource.job_identity.id
    vault         = azapi_resource.key_vault.id
    host          = azapi_resource.host_storage_account.id
    packages      = azapi_resource.package_storage_account.id
    plan          = azapi_resource.job_plan.id
    function      = azapi_resource.backup_job.id
    notifications = azapi_resource.alert_action_group.id
    platform      = azapi_resource.platform_missing_backup_alert.id
    workspaces    = azapi_resource.missing_workspace_backup_alert.id
    publisher     = azapi_resource.package_publisher.id
    legacy        = try(azapi_resource.missing_backup_alert[0].id, "")
  }
}

# PATCH the tags extension only. No request on removal of the action records.
resource "azapi_resource_action" "merge_backup_cost_centre" {
  for_each    = var.backup_tag_migration_source == null ? {} : local.backup_tag_scopes
  type        = "Microsoft.Resources/tags@2021-04-01"
  resource_id = "${each.value}/providers/Microsoft.Resources/tags/default"
  method      = "PATCH"
  when        = "apply"
  body = {
    operation = "Merge"
    properties = {
      tags = { cost-centre = "azure-platform" }
    }
  }
  response_export_values = []
}
