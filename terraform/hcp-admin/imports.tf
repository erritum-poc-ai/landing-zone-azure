# One-time variable-driven adoption import for newly created HCP Terraform workspaces.
# Defaults to {} so offline CI stays inert and real HCP workspace IDs stay
# exclusively in HCP Terraform workspace variables (never in public Git).
# Remove this file in a follow-up PR after the verified import-only apply succeeds.

variable "import_workspace_ids" {
  description = "Temporary map of workspace_key => HCP workspace ID (ws-...) for one-time import of both tfe_workspace and tfe_workspace_settings. Supply only in HCP Terraform."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for k, v in var.import_workspace_ids :
      contains(keys(var.workspaces), k) && can(regex("^ws-[A-Za-z0-9]+$", v))
    ])
    error_message = "Each import_workspace_ids entry must reference a declared workspace key and match 'ws-<id>'."
  }
}

import {
  for_each = var.import_workspace_ids
  to       = tfe_workspace.managed[each.key]
  id       = each.value
}

import {
  for_each = var.import_workspace_ids
  to       = tfe_workspace_settings.managed[each.key]
  id       = each.value
}
