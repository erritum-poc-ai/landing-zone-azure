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
      azure-platform = {
        description = "Example platform project"
      }
    }
    teams = {
      backup-readonly = {
        visibility = "secret"
      }
    }
    workspaces = {
      management = {
        project_key       = "azure-platform"
        working_directory = "terraform/management"
        trigger_prefixes  = ["terraform/management"]
        vcs_repo = {
          identifier = "erritum-poc-ai/landing-zone-azure"
          branch     = "main"
        }
      }
      example-api-smoke = {
        project_key       = "azure-platform"
        working_directory = "terraform/smoke"
      }
    }
    team_project_access = {
      backup-read = {
        team_key    = "backup-readonly"
        project_key = "azure-platform"
        access      = "read"
      }
    }
    non_sensitive_variables = {
      example-env = {
        workspace_key = "management"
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
      tfe_workspace.managed["management"].auto_apply == false &&
      tfe_workspace.managed["management"].terraform_version == "1.17.3" &&
      tfe_workspace.managed["management"].speculative_enabled == false &&
      tfe_workspace.managed["management"].queue_all_runs == false &&
      tfe_workspace_settings.managed["management"].execution_mode == "remote" &&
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
      azure-platform = {}
    }
    workspaces = {
      bad-workspace = {
        project_key = "azure-platform"
        auto_apply  = true
      }
    }
  }

  expect_failures = [var.workspaces]
}

run "reject_speculative_runs_enabled" {
  command = plan

  variables {
    projects = {
      azure-platform = {}
    }
    workspaces = {
      bad-workspace = {
        project_key         = "azure-platform"
        speculative_enabled = true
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
      azure-platform = {}
    }
    workspaces = {
      management = {
        working_directory = "terraform/management"
        project_key       = "azure-platform"
        vcs_repo = {
          identifier = "erritum-poc-ai/landing-zone-azure"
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
      azure-platform = {}
    }
    workspaces = {
      example-ws = {
        project_key = "azure-platform"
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
      azure-platform = {}
    }
    workspaces = {
      both-triggers = {
        project_key      = "azure-platform"
        trigger_prefixes = ["terraform/management"]
        trigger_patterns = ["infra/dev/**"]
      }
    }
  }

  expect_failures = [var.workspaces]
}

run "deny_vcs_admin" {
  command = plan
  variables {
    projects = { azure-platform = {} }
    workspaces = {
      hcp-admin = {
        project_key = "azure-platform"
        vcs_repo    = { identifier = "sample/config" }
      }
    }
  }
  expect_failures = [var.workspaces]
}

run "deny_application_vcs_even_with_speculation_disabled" {
  command = plan
  variables {
    projects = { azure-platform = {} }
    workspaces = {
      stock-compare-dev = {
        project_key       = "azure-platform"
        working_directory = "infra/dev"
        vcs_repo          = { identifier = "erritum-poc-ai/stock-compare" }
      }
    }
  }
  expect_failures = [var.workspaces]
}
