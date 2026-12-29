# HCP Terraform adoption mapping (planning only — do not apply directly)

This document maps the currently-live HCP Terraform workspaces visible to the
read-only/backup token into `terraform/hcp-admin/` inputs. It is a planning
artifact only: it contains no IDs, tokens, or private repository secrets, and
must not be used to apply changes without a fresh import-only plan review and
explicit owner confirmation.

Required post-adoption inventory, derived from the current live workspaces (all
Terraform `1.17.3`, `execution_mode = remote`, `auto_apply = false`,
`queue_all_runs = false`):

| Workspace | Working directory | VCS | Notes mapped into `hcp-admin` inputs |
| --- | --- | --- | --- |
| `governance` | `terraform/governance` | `landing-zone-azure` (`main`) | `project_key = azure-pilot`, `speculative_enabled = false` |
| `management` | `terraform/management` | `landing-zone-azure` (`main`) | `project_key = azure-pilot`, `speculative_enabled = false` |
| `state-backup` | `terraform/state-backup` | `landing-zone-azure` (`main`) | `project_key = azure-pilot`, `speculative_enabled = false` |
| `workload-smoke` | `terraform/workload-smoke` | `landing-zone-azure` (`main`) | `project_key = azure-pilot`, `speculative_enabled = false` |
| `tag-smoke` | `terraform/pilot-smoke` | (none) | `project_key = azure-pilot`, no `vcs_repo` |
| `cloudflare-apps` | `terraform/cloudflare-apps` | Private repo (`main`) | `project_key = azure-pilot`, `speculative_enabled = false` |
| `pucca-avatar-studio` | `infra/dev` | `pucca-avatar-studio` (`main`) | `project_key = azure-pilot`, `trigger_prefixes = []` |
| `stock-compare-dev` | `infra/dev` | `stock-compare` (`main`) | `project_key = azure-pilot`, `trigger_prefixes = [infra/dev]` |
| `abs-explorer-staging` | `infra/staging` | `abs-explorer` (`main`) | `project_key = azure-pilot`, `trigger_prefixes = [infra/staging]` |
| `abs-explorer-prod` | `infra/prod` | `abs-explorer` (`main`) | `project_key = azure-pilot`, `trigger_prefixes = [infra/prod]` |

## Private-input template (apply in HCP, never commit)

Set these as sensitive HCP workspace variables in the `hcp-admin` workspace
(`input` is HCL where noted). The GitHub App installation ID is provided via
`github_app_installation_id` (sensitive) so the map itself carries no ID.

```hcl
# projects (terraform, HCL)
{
  azure-pilot = { description = "Azure landing-zone pilot" }
}

# github_app_installation_id (terraform, sensitive, non-HCL)
# ghain-<id-from-HCP-UI>

# workspaces (terraform, HCL) — replace owner/repo with the approved values
{
  governance = {
    project_key       = "azure-pilot"
    working_directory = "terraform/governance"
    vcs_repo = { identifier = "erritum-poc-ai/landing-zone-azure", branch = "main" }
  }
  management = {
    project_key       = "azure-pilot"
    working_directory = "terraform/management"
    vcs_repo = { identifier = "erritum-poc-ai/landing-zone-azure", branch = "main" }
  }
  state-backup = {
    project_key       = "azure-pilot"
    working_directory = "terraform/state-backup"
    vcs_repo = { identifier = "erritum-poc-ai/landing-zone-azure", branch = "main" }
  }
  workload-smoke = {
    project_key       = "azure-pilot"
    working_directory = "terraform/workload-smoke"
    vcs_repo = { identifier = "erritum-poc-ai/landing-zone-azure", branch = "main" }
  }
  tag-smoke = {
    project_key       = "azure-pilot"
    working_directory = "terraform/pilot-smoke"
  }
  cloudflare-apps = {
    project_key           = "azure-pilot"
    working_directory     = "terraform/cloudflare-apps"
    speculative_enabled   = false
    vcs_repo = { identifier = "erritum-poc-ai/<private-repo>", branch = "main" }
  }
  pucca-avatar-studio = {
    project_key       = "azure-pilot"
    working_directory = "infra/dev"
    vcs_repo = { identifier = "erritum-poc-ai/pucca-avatar-studio", branch = "main" }
  }
  stock-compare-dev = {
    project_key       = "azure-pilot"
    working_directory = "infra/dev"
    trigger_prefixes  = ["infra/dev"]
    vcs_repo = { identifier = "erritum-poc-ai/stock-compare", branch = "main" }
  }
  abs-explorer-staging = {
    project_key       = "azure-pilot"
    working_directory = "infra/staging"
    trigger_prefixes  = ["infra/staging"]
    vcs_repo = { identifier = "erritum-poc-ai/abs-explorer", branch = "main" }
  }
  abs-explorer-prod = {
    project_key       = "azure-pilot"
    working_directory = "infra/prod"
    trigger_prefixes  = ["infra/prod"]
    vcs_repo = { identifier = "erritum-poc-ai/abs-explorer", branch = "main" }
  }
}
```

## Adoption sequence

1. Before importing `cloudflare-apps`, disable its automatic speculative runs
   in HCP Terraform, rotate `CLOUDFLARE_API_TOKEN`, and review HCP Terraform and
   Cloudflare audit history for unexpected plan-time code or token use. Confirm
   the live workspace now has `speculative_enabled = false`.
2. Record the adoption plan in the private operations journal.
3. Create the `hcp-admin` seed workspace manually (see `README.md`).
4. In a private override, add temporary `import {}` blocks for the existing
   project, teams, and workspaces (resolving HCP object IDs through private
   channels only), then verify an import-only plan (`+0 ~0 -0`) before owner
   confirmation.
5. Remove the `import {}` blocks in a follow-up reviewed change. Never disable
   `prevent_destroy` or enable `auto_apply` to force a clean plan.
