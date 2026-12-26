# One-time variable-driven adoption imports for existing HCP Terraform objects.
# All maps default to {} so offline CI stays inert and real HCP object IDs stay
# exclusively in HCP Terraform workspace variables (never in public Git).
# Remove this file in a follow-up PR after the verified import-only apply succeeds.

variable "import_project_ids" {
  description = "Temporary map of project_key => HCP project ID (prj-...) for one-time import. Supply only in HCP Terraform."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for k, v in var.import_project_ids :
      contains(keys(var.projects), k) && can(regex("^prj-[A-Za-z0-9]+$", v))
    ])
    error_message = "Each import_project_ids entry must reference a declared project key and match 'prj-<id>'."
  }
}

variable "import_team_ids" {
  description = "Temporary map of team_key => HCP team ID (team-...) for one-time import. Supply only in HCP Terraform."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for k, v in var.import_team_ids :
      contains(keys(var.teams), k) && can(regex("^team-[A-Za-z0-9]+$", v))
    ])
    error_message = "Each import_team_ids entry must reference a declared team key and match 'team-<id>'."
  }
}

variable "import_team_project_access_ids" {
  description = "Temporary map of grant_key => HCP team-project access ID (tprj-...) for one-time import. Supply only in HCP Terraform."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for k, v in var.import_team_project_access_ids :
      contains(keys(var.team_project_access), k) && can(regex("^tprj-[A-Za-z0-9]+$", v))
    ])
    error_message = "Each import_team_project_access_ids entry must reference a declared team_project_access key and match 'tprj-<id>'."
  }
}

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
  for_each = var.import_project_ids
  to       = tfe_project.managed[each.key]
  id       = each.value
}

import {
  for_each = var.import_team_ids
  to       = tfe_team.managed[each.key]
  id       = "${var.organization}/${each.value}"
}

import {
  for_each = var.import_team_project_access_ids
  to       = tfe_team_project_access.managed[each.key]
  id       = each.value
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
