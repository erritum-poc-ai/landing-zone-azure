mock_provider "tfe" {
  override_during = plan
}

run "disabled_by_default" {
  command = plan
  assert {
    condition     = length(tfe_project.platform) + length(tfe_workspace.platform) + length(tfe_workspace_settings.platform) == 0
    error_message = "The feature must be opt-in."
  }
}

run "isolate_administration" {
  state_key = "isolated"
  command   = apply
  variables {
    enable_platform_admin_workspaces = true
    projects                         = { pilot = {} }
    workspaces                       = { app = { project_key = "pilot" } }
  }
  assert {
    condition = (
      length(tfe_project.platform) == 1 &&
      tfe_project.platform[0].name == "platform-administration" &&
      tolist(keys(tfe_workspace.platform)) == tolist(["cloudflare-credentials", "github-admin"]) &&
      alltrue([for key, w in tfe_workspace.platform :
        w.name == key && w.working_directory == "terraform/${key}" &&
        w.project_id == tfe_project.platform[0].id &&
        w.terraform_version == "1.17.3" && length(w.vcs_repo) == 0 &&
        !w.auto_apply && !w.auto_apply_run_trigger && !w.speculative_enabled &&
        !w.queue_all_runs && !w.file_triggers_enabled && !w.allow_destroy_plan && !w.force_delete
      ])
    )
    error_message = "Both workspaces must be isolated, API-driven and manually applied."
  }
  assert {
    condition = (
      length(tfe_workspace_settings.platform) == 2 &&
      alltrue([for key, s in tfe_workspace_settings.platform :
        s.workspace_id == tfe_workspace.platform[key].id && s.execution_mode == "remote" &&
        !s.global_remote_state && !s.project_remote_state && length(s.remote_state_consumer_ids) == 0
      ]) &&
      length(tfe_workspace.managed) == 1 && tfe_workspace.managed["app"].project_id == tfe_project.managed["pilot"].id &&
      length(tfe_team_project_access.managed) == 0 && length(tfe_variable.non_sensitive) == 0
    )
    error_message = "Do not share state, grant team access, create variables or move workloads."
  }
}

run "reject_duplicate_workspace" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    projects                         = { pilot = {} }
    workspaces                       = { github-admin = { project_key = "pilot" } }
  }
  expect_failures = [var.enable_platform_admin_workspaces]
}

run "reject_duplicate_project" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    projects                         = { platform-administration = {} }
  }
  expect_failures = [var.enable_platform_admin_workspaces]
}
