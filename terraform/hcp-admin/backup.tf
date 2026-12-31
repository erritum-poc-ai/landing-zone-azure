variable "platform_backup_team_id" {
  description = "Existing dedicated backup reader team. Leave null until inherited access has been reviewed."
  type        = string
  sensitive   = true
  default     = null
  validation {
    condition = var.platform_backup_team_id == null ? true : (
      var.enable_platform_admin_workspaces && can(regex("^team-[a-zA-Z0-9]+$", var.platform_backup_team_id)) &&
      var.platform_backup_team_id != var.platform_writer_team_id
    )
    error_message = "Enable platform administration and supply a backup team distinct from the writer."
  }
}

# Direct workspace access alone can hide the project relationship from the API.
# Grant project visibility without inheriting state or variable access on future workspaces.
resource "tfe_team_project_access" "backup_inventory" {
  count      = nonsensitive(var.platform_backup_team_id != null) && var.enable_platform_admin_workspaces ? 1 : 0
  project_id = tfe_project.platform[0].id
  team_id    = var.platform_backup_team_id
  access     = "custom"
  project_access {
    settings      = "read"
    teams         = "none"
    variable_sets = "none"
  }
  workspace_access {
    runs           = "read"
    state_versions = "none"
    variables      = "none"
  }
}

resource "tfe_team_access" "backup_reader" {
  for_each = nonsensitive(var.platform_backup_team_id != null) && var.enable_platform_admin_workspaces ? toset([
    "cloudflare-credentials", "github-admin"
  ]) : toset([])
  workspace_id = tfe_workspace.platform[each.key].id
  team_id      = var.platform_backup_team_id
  permissions {
    runs              = "read"
    variables         = "read"
    state_versions    = "read"
    sentinel_mocks    = "none"
    workspace_locking = false
    run_tasks         = false
  }
}
