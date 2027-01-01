variable "stage_recovery_group" {
  description = "Reserve only an empty recovery group. No scheduler or data moves."
  type        = bool
  default     = false
  nullable    = false
}

resource "azapi_resource" "recovery_group" {
  count     = var.stage_recovery_group ? 1 : 0
  type      = "Microsoft.Resources/resourceGroups@2024-03-01"
  name      = "rg-lz-recovery-aue"
  parent_id = local.subscription_scope
  location  = var.location
  tags      = local.common_tags
  body      = {}
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = lower(var.backup_resource_group_name) != "rg-lz-recovery-aue"
      error_message = "Recovery requires a separate group."
    }
  }
}
