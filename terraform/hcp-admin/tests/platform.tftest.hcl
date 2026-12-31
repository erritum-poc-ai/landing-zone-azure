mock_provider "tfe" {
  override_during = plan
}

run "disabled_by_default" {
  command = plan
  assert {
    condition     = length(tfe_project.platform) + length(tfe_workspace.platform) + length(tfe_workspace_settings.platform) + length(tfe_team_access.backup_reader) + length(tfe_team_project_access.backup_inventory) == 0
    error_message = "The feature must be opt-in."
  }
}

run "isolate_administration" {
  state_key = "isolated"
  command   = apply
  variables {
    enable_platform_admin_workspaces = true
    projects                         = { azure-platform = {} }
    workspaces                       = { app = { project_key = "azure-platform" } }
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
      length(tfe_workspace.managed) == 1 && tfe_workspace.managed["app"].project_id == tfe_project.managed["azure-platform"].id &&
      length(tfe_team_project_access.managed) == 0 && length(tfe_variable.non_sensitive) == 0 &&
      length(tfe_team_access.platform_writer) == 0
    )
    error_message = "Do not share state, grant team access, create variables or move workloads."
  }
}

run "reject_duplicate_workspace" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    projects                         = { azure-platform = {} }
    workspaces                       = { github-admin = { project_key = "azure-platform" } }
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

run "grant_existing_team_only_two_workspace_writes" {
  command   = apply
  state_key = "writer"
  override_resource {
    target = tfe_workspace.platform["cloudflare-credentials"]
    values = { id = "ws-ExampleCloud1234" }
  }
  override_resource {
    target = tfe_workspace.platform["github-admin"]
    values = { id = "ws-ExampleGithub123" }
  }
  variables {
    enable_platform_admin_workspaces = true
    platform_writer_team_id          = "team-ExampleWriter123"
    projects                         = { azure-platform = {} }
    workspaces                       = { app = { project_key = "azure-platform" } }
  }
  assert {
    condition = (
      toset(keys(tfe_team_access.platform_writer)) == toset(["cloudflare-credentials", "github-admin"]) &&
      alltrue([for name, grant in tfe_team_access.platform_writer :
        grant.access == "write" && grant.team_id == var.platform_writer_team_id &&
        grant.workspace_id == tfe_workspace.platform[name].id
      ]) &&
      length(tfe_team.managed) == 0 && length(tfe_team_project_access.managed) == 0
    )
    error_message = "Grant Write to the existing team on exactly the two requested workspaces."
  }
}

run "reject_writer_without_platform" {
  command = plan
  variables {
    platform_writer_team_id = "team-ExampleWriter123"
  }
  expect_failures = [var.platform_writer_team_id]
}

run "reject_non_team_identifier" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    platform_writer_team_id          = "ws-ExampleWorkspace"
  }
  expect_failures = [var.platform_writer_team_id]
}

run "backup_readers" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    platform_backup_team_id          = "team-TestReader"
  }
  assert {
    condition = (
      toset(keys(tfe_team_access.backup_reader)) == toset(["github-admin", "cloudflare-credentials"]) &&
      alltrue([for grant in tfe_team_access.backup_reader :
        grant.permissions[0].state_versions == "read" && grant.permissions[0].variables == "read" &&
        grant.permissions[0].runs == "read" && !grant.permissions[0].workspace_locking && !grant.permissions[0].run_tasks
      ]) &&
      tfe_team_project_access.backup_inventory[0].workspace_access[0].state_versions == "none" &&
      tfe_team_project_access.backup_inventory[0].workspace_access[0].variables == "none"
    )
    error_message = "Limit backup reads to the two reviewed workspaces."
  }
}

run "reject_shared_backup_writer" {
  command = plan
  variables {
    enable_platform_admin_workspaces = true
    platform_backup_team_id          = "team-TestWriter"
    platform_writer_team_id          = "team-TestWriter"
  }
  expect_failures = [var.platform_backup_team_id]
}
