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
