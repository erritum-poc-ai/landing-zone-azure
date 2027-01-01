# Keep privileged jobs out of the workload project and its team grants.
# Only private, reviewed configuration versions may be uploaded to these roots.
variable "enable_platform_admin_workspaces" {
  description = "Manage the isolated platform project and both API-driven administrative workspaces."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition = !var.enable_platform_admin_workspaces || (
      !contains(keys(var.projects), "platform-administration") &&
      !contains([for k, p in var.projects : lower(coalesce(p.name, k))], "platform-administration") &&
      length(setintersection(keys(var.workspaces), keys(local.platform_roots))) == 0
    )
    error_message = "The platform project and workspace names must not also appear in the general inventory."
  }
}

locals {
  platform_roots = {
    cloudflare-credentials = "terraform/cloudflare-credentials"
    github-admin           = "terraform/github-admin"
  }
}

resource "tfe_project" "platform" {
  count        = var.enable_platform_admin_workspaces ? 1 : 0
  organization = var.organization
  name         = "platform-administration"
  description  = "Owner-operated, API-driven platform administration"

  lifecycle {
    prevent_destroy = true
  }
}

resource "tfe_workspace" "platform" {
  for_each = var.enable_platform_admin_workspaces ? local.platform_roots : {}

  organization           = var.organization
  project_id             = tfe_project.platform[0].id
  name                   = each.key
  working_directory      = each.value
  terraform_version      = "1.17.3"
  auto_apply             = false
  auto_apply_run_trigger = false
  speculative_enabled    = false
  queue_all_runs         = false
  file_triggers_enabled  = false
  allow_destroy_plan     = false
  force_delete           = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "tfe_workspace_settings" "platform" {
  for_each = tfe_workspace.platform

  workspace_id              = each.value.id
  execution_mode            = "remote"
  global_remote_state       = false
  project_remote_state      = false
  remote_state_consumer_ids = []
}

variable "platform_writer_team_id" {
  description = "Existing HCP team ID for Write on the two administration workspaces. Supply privately in HCP."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition = var.platform_writer_team_id == null ? true : (
      var.enable_platform_admin_workspaces && can(regex("^team-[a-zA-Z0-9]+$", var.platform_writer_team_id))
    )
    error_message = "Enable the platform workspaces and supply an existing team ID, or leave the team unset."
  }
}

# Keep the allowlist independent of platform_roots. A future root must
# never inherit a credential-management grant simply by joining this project.
resource "tfe_team_access" "platform_writer" {
  for_each = nonsensitive(var.platform_writer_team_id != null) && var.enable_platform_admin_workspaces ? toset([
    "cloudflare-credentials",
    "github-admin",
  ]) : toset([])

  team_id      = var.platform_writer_team_id
  workspace_id = tfe_workspace.platform[each.key].id
  access       = "write"
}
