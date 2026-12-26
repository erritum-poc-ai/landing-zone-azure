mock_provider "tfe" {
  override_during = plan
}

run "empty_defaults_manage_nothing" {
  command = plan

  assert {
    condition = (
      length(tfe_project.managed) == 0 &&
      length(tfe_team.managed) == 0 &&
      length(tfe_workspace.managed) == 0 &&
      length(tfe_workspace_settings.managed) == 0 &&
      length(tfe_team_project_access.managed) == 0 &&
      length(tfe_variable.non_sensitive) == 0
    )
    error_message = "Empty defaults must produce zero HCP Terraform resources."
  }
}

run "configures_projects_teams_and_workspaces" {
  command = plan

  variables {
    organization               = "example-org"
    github_app_installation_id = "ghain-Example123456"
    projects = {
      platform-pilot = {
        description = "Example platform project"
      }
    }
    teams = {
      backup-readonly = {
        visibility = "secret"
      }
    }
    workspaces = {
      example-vcs-app = {
        project_key       = "platform-pilot"
        working_directory = "infra/dev"
        trigger_prefixes  = ["infra/dev"]
        vcs_repo = {
          identifier = "example-org/example-app"
          branch     = "main"
        }
      }
      example-api-smoke = {
        project_key       = "platform-pilot"
        working_directory = "terraform/smoke"
      }
    }
    team_project_access = {
      backup-read = {
        team_key    = "backup-readonly"
        project_key = "platform-pilot"
        access      = "read"
      }
    }
    non_sensitive_variables = {
      example-env = {
        workspace_key = "example-vcs-app"
        key           = "environment_tag"
        value         = "dev"
      }
    }
  }

  assert {
    condition = (
      length(output.project_keys) == 1 &&
      length(output.workspace_keys) == 2 &&
      length(output.team_keys) == 1 &&
      tfe_workspace.managed["example-vcs-app"].auto_apply == false &&
      tfe_workspace.managed["example-vcs-app"].terraform_version == "1.17.3" &&
      tfe_workspace.managed["example-vcs-app"].speculative_enabled == false &&
      tfe_workspace.managed["example-vcs-app"].queue_all_runs == false &&
      tfe_workspace_settings.managed["example-vcs-app"].execution_mode == "remote" &&
      tfe_team_project_access.managed["backup-read"].access == "read" &&
      tfe_variable.non_sensitive["example-env"].sensitive == false
    )
    error_message = "Projects, teams, workspaces, settings, access grants, and non-sensitive variables must plan cleanly."
  }
}

run "reject_auto_apply_enabled" {
  command = plan

  variables {
    projects = {
      platform-pilot = {}
    }
    workspaces = {
      bad-workspace = {
        project_key = "platform-pilot"
        auto_apply  = true
      }
    }
  }

  expect_failures = [var.workspaces]
}

run "reject_unknown_project_key" {
  command = plan

  variables {
    workspaces = {
      orphan-workspace = {
        project_key = "does-not-exist"
      }
    }
  }

  expect_failures = [var.workspaces]
}

run "reject_vcs_workspace_without_github_app_installation_id" {
  command = plan

  variables {
    projects = {
      platform-pilot = {}
    }
    workspaces = {
      vcs-missing-app = {
        project_key = "platform-pilot"
        vcs_repo = {
          identifier = "example-org/example-app"
        }
      }
    }
  }

  expect_failures = [tfe_workspace.managed]
}

run "reject_secret_named_non_sensitive_variable" {
  command = plan

  variables {
    projects = {
      platform-pilot = {}
    }
    workspaces = {
      example-ws = {
        project_key = "platform-pilot"
      }
    }
    non_sensitive_variables = {
      leaked-token = {
        workspace_key = "example-ws"
        key           = "CLOUDFLARE_API_TOKEN"
        value         = "never-put-secrets-here"
        category      = "env"
      }
    }
  }

  expect_failures = [var.non_sensitive_variables]
}

run "reject_both_trigger_prefixes_and_patterns" {
  command = plan

  variables {
    projects = {
      platform-pilot = {}
    }
    workspaces = {
      both-triggers = {
        project_key      = "platform-pilot"
        trigger_prefixes = ["infra/dev"]
        trigger_patterns = ["infra/dev/**"]
      }
    }
  }

  expect_failures = [var.workspaces]
}

run "wires_variable_driven_import_blocks" {
  command = plan

  variables {
    organization               = "example-org"
    github_app_installation_id = "ghain-Example123456"
    projects = {
      platform-pilot = {}
    }
    teams = {
      backup-readonly = {
        visibility                    = "secret"
        allow_member_token_management = false
      }
    }
    workspaces = {
      example-ws = {
        project_key       = "platform-pilot"
        working_directory = "terraform/example"
        trigger_patterns  = ["terraform/example/**"]
      }
    }
    team_project_access = {
      backup-read = {
        team_key    = "backup-readonly"
        project_key = "platform-pilot"
        access      = "read"
      }
    }
    import_project_ids = {
      platform-pilot = "prj-Example123456"
    }
    import_team_ids = {
      backup-readonly = "team-Example123456"
    }
    import_team_project_access_ids = {
      backup-read = "tprj-Example123456"
    }
    import_workspace_ids = {
      example-ws = "ws-Example123456"
    }
  }

  override_resource {
    target = tfe_project.managed["platform-pilot"]
  }

  override_resource {
    target = tfe_team.managed["backup-readonly"]
  }

  override_resource {
    target = tfe_team_project_access.managed["backup-read"]
  }

  override_resource {
    target = tfe_workspace.managed["example-ws"]
  }

  override_resource {
    target = tfe_workspace_settings.managed["example-ws"]
  }

  assert {
    condition = (
      length(output.project_keys) == 1 &&
      length(output.team_keys) == 1 &&
      length(output.workspace_keys) == 1
    )
    error_message = "Variable-driven import blocks must plan cleanly when all IDs match declared keys."
  }
}

run "reject_invalid_import_id_format" {
  command = plan

  variables {
    projects = {
      platform-pilot = {}
    }
    import_project_ids = {
      platform-pilot = "invalid-id"
    }
  }

  expect_failures = [var.import_project_ids]
}
