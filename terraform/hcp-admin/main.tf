terraform {
  required_version = ">= 1.17, < 2.0"

  required_providers {
    tfe = {
      source  = "hashicorp/tfe"
      version = "0.84.0"
    }
  }
}

# No standing credentials. Refresh with read-only access. Administrative
# operations require an approved immutable bundle in an isolated non-VCS run.
provider "tfe" {}

variable "organization" {
  description = "HCP Terraform organization name."
  type        = string
  default     = "erritum-poc-ai"
  nullable    = false

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]*$", var.organization))
    error_message = "organization must be a valid HCP Terraform organization name."
  }
}

variable "github_app_installation_id" {
  description = "HCP Terraform GitHub App installation ID (ghain-...) for VCS-connected workspaces. Set only in HCP Terraform."
  type        = string
  sensitive   = true
  default     = ""
  nullable    = false

  validation {
    condition     = var.github_app_installation_id == "" || can(regex("^ghain-[A-Za-z0-9]+$", var.github_app_installation_id))
    error_message = "github_app_installation_id must be empty or match 'ghain-<id>'."
  }
}

variable "projects" {
  description = "Map of HCP Terraform projects keyed by stable identifiers. The optional name defaults to its key."
  type = map(object({
    name = optional(string)
    # Supply only a verified live tag map for a reviewed rename.
    rename_tags = optional(map(string))
    description = optional(string, "")
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k in keys(var.projects) : can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]*$", k))
    ])
    error_message = "Each project key must be a valid HCP Terraform project name."
  }

  validation {
    condition = (
      alltrue([for item in var.projects : item.name == null || can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]*$", item.name))]) &&
      length(distinct([for key, item in var.projects : lower(coalesce(item.name, key))])) == length(var.projects)
    )
    error_message = "Effective project names must be valid and unique, including names inherited from keys."
  }
}

variable "teams" {
  description = "Map of HCP Terraform teams keyed by stable identifiers. The optional name defaults to its key."
  type = map(object({
    name                          = optional(string)
    visibility                    = optional(string, "secret")
    allow_member_token_management = optional(bool, false)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k, t in var.teams :
      can(regex("^[a-zA-Z0-9][a-zA-Z0-9 _-]*$", k)) &&
      contains(["secret", "organization"], t.visibility)
    ])
    error_message = "Each team needs a valid name and visibility ('secret' or 'organization')."
  }

  validation {
    condition = (
      alltrue([for item in var.teams : item.name == null || can(regex("^[a-zA-Z0-9][a-zA-Z0-9 _-]*$", item.name))]) &&
      length(distinct([for key, item in var.teams : lower(coalesce(item.name, key))])) == length(var.teams)
    )
    error_message = "Effective team names must be valid and unique, including names inherited from keys."
  }
}

variable "trusted_cloudflare_repository" {
  description = "Exact owner/repository of the private platform-controlled Cloudflare root. Leave unset to disable its VCS link."
  type        = string
  sensitive   = true
  default     = ""
  nullable    = false
}

variable "workspaces" {
  description = "Map of HCP Terraform workspaces keyed by workspace name. Keep private repository names out of public Git; supply live inventory via private HCP variables. Automatic speculative runs must remain disabled."
  type = map(object({
    project_key           = string
    terraform_version     = optional(string, "1.17.3")
    execution_mode        = optional(string, "remote")
    auto_apply            = optional(bool, false)
    speculative_enabled   = optional(bool, false)
    queue_all_runs        = optional(bool, false)
    file_triggers_enabled = optional(bool, true)
    working_directory     = optional(string, "")
    trigger_prefixes      = optional(list(string), [])
    trigger_patterns      = optional(list(string), [])
    force_delete          = optional(bool, null)
    vcs_repo = optional(object({
      identifier = string
      branch     = optional(string, "main")
    }), null)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k, w in var.workspaces :
      can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]*$", k)) &&
      # Application roots and administrative execution are API-only.
      (w.vcs_repo == null ? true : (
        w.vcs_repo.branch == "main" && (
          (contains(["governance", "management", "state-backup", "workload-smoke"], k) &&
            w.working_directory == "terraform/${k}" &&
          w.vcs_repo.identifier == "erritum-poc-ai/landing-zone-azure") ||
          (k == "cloudflare-apps" && w.working_directory == "terraform/cloudflare-apps" &&
          w.vcs_repo.identifier == var.trusted_cloudflare_repository)
        )
      )) &&
      contains(keys(var.projects), w.project_key) &&
      can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", w.terraform_version)) &&
      contains(["remote", "local", "agent"], w.execution_mode) &&
      w.auto_apply == false &&
      w.speculative_enabled == false &&
      (length(w.trigger_prefixes) == 0 || length(w.trigger_patterns) == 0) &&
      (w.vcs_repo == null || can(regex("^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$", w.vcs_repo.identifier)))
    ])
    error_message = "Only approved platform roots may connect VCS. Each workspace needs a valid name, a declared project_key, pinned X.Y.Z terraform_version, valid execution_mode, auto_apply = false, speculative_enabled = false, at most one of trigger_prefixes or trigger_patterns, and valid owner/repo vcs_repo.identifier when VCS-connected."
  }
}

variable "team_project_access" {
  description = "Map of HCP team-to-project access grants keyed by slug."
  type = map(object({
    team_key    = string
    project_key = string
    access      = string
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for _, g in var.team_project_access :
      contains(keys(var.teams), g.team_key) &&
      contains(keys(var.projects), g.project_key) &&
      contains(["read", "write", "maintain", "admin"], g.access)
    ])
    error_message = "Each team_project_access entry must reference declared team_key and project_key with access in read|write|maintain|admin."
  }
}

variable "non_sensitive_variables" {
  description = "Non-secret workspace variables managed as code. Never supply tokens, passwords, or private IDs here; manage secrets out-of-band in HCP."
  type = map(object({
    workspace_key = string
    key           = string
    value         = string
    category      = optional(string, "terraform")
    hcl           = optional(bool, false)
    description   = optional(string, "")
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for _, v in var.non_sensitive_variables :
      contains(keys(var.workspaces), v.workspace_key) &&
      contains(["terraform", "env"], v.category) &&
      !can(regex("(?i)(token|secret|password|passwd|private_key|api_key|credential)", v.key))
    ])
    error_message = "Each non_sensitive_variables entry must reference a declared workspace_key, use category terraform|env, and must not name a secret/token/password/credential."
  }
}

resource "tfe_project" "managed" {
  for_each = var.projects

  organization = var.organization
  name         = coalesce(each.value.name, each.key)
  description  = each.value.description
  tags         = each.value.name == null ? null : each.value.rename_tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "tfe_team" "managed" {
  for_each = var.teams

  organization                  = var.organization
  name                          = coalesce(each.value.name, each.key)
  visibility                    = each.value.visibility
  allow_member_token_management = each.value.allow_member_token_management

  lifecycle {
    prevent_destroy = true
  }
}

resource "tfe_workspace" "managed" {
  for_each = var.workspaces

  organization          = var.organization
  project_id            = tfe_project.managed[each.value.project_key].id
  name                  = each.key
  terraform_version     = each.value.terraform_version
  auto_apply            = each.value.auto_apply
  speculative_enabled   = each.value.speculative_enabled
  queue_all_runs        = each.value.queue_all_runs
  file_triggers_enabled = each.value.file_triggers_enabled
  working_directory     = each.value.working_directory
  trigger_prefixes      = length(each.value.trigger_prefixes) > 0 ? each.value.trigger_prefixes : null
  trigger_patterns      = length(each.value.trigger_patterns) > 0 ? each.value.trigger_patterns : null
  force_delete          = each.value.force_delete

  dynamic "vcs_repo" {
    for_each = each.value.vcs_repo == null ? [] : [each.value.vcs_repo]
    content {
      identifier = vcs_repo.value.identifier
      branch     = vcs_repo.value.branch
      # Keep variable sensitive in HCP while avoiding sensitivity-only diffs on import.
      github_app_installation_id = nonsensitive(var.github_app_installation_id)
    }
  }

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = each.value.vcs_repo == null || var.github_app_installation_id != ""
      error_message = "github_app_installation_id must be set in HCP Terraform when any workspace has vcs_repo configured."
    }
  }
}

resource "tfe_workspace_settings" "managed" {
  for_each = var.workspaces

  workspace_id   = tfe_workspace.managed[each.key].id
  execution_mode = each.value.execution_mode
}

resource "tfe_team_project_access" "managed" {
  for_each = var.team_project_access

  team_id    = tfe_team.managed[each.value.team_key].id
  project_id = tfe_project.managed[each.value.project_key].id
  access     = each.value.access
}

resource "tfe_variable" "non_sensitive" {
  for_each = var.non_sensitive_variables

  workspace_id = tfe_workspace.managed[each.value.workspace_key].id
  key          = each.value.key
  value        = each.value.value
  category     = each.value.category
  hcl          = each.value.hcl
  sensitive    = false
  description  = each.value.description
}

output "project_keys" {
  description = "Stable inventory keys for HCP Terraform projects managed by this root."
  value       = sort(concat(keys(var.projects), tfe_project.platform[*].name))
}

output "workspace_keys" {
  description = "Names of HCP Terraform workspaces managed by this root."
  value       = sort(concat(keys(var.workspaces), keys(tfe_workspace.platform)))
}

output "team_keys" {
  description = "Stable inventory keys for HCP Terraform teams managed by this root."
  value       = sort(keys(var.teams))
}
