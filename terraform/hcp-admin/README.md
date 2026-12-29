# HCP Terraform control-plane root (`hcp-admin`)

Minimal, data-driven `hashicorp/tfe` root for managing HCP Terraform projects,
teams, workspaces, workspace execution settings, team-to-project access, and
non-secret workspace variables as code.

## Guardrails and boundaries

- **Inert by default:** All input maps default to `{}` so offline CI (`fmt`,
  `validate`, `tflint`, mocked `terraform test`) runs without HCP credentials.
- **Public-repo privacy boundary:** Never commit private repository names,
  real HCP project/team/installation IDs, or tokens to this repository. Supply
  the live workspace map and `github_app_installation_id` only through HCP
  Terraform workspace variables (or an approved private repository).
- **Hard execution guardrails:** Input validation rejects any workspace with
  `auto_apply = true` or `speculative_enabled = true`. VCS-triggered plans for
  merged commits on the protected branch remain available for review.
- **Secrets stay out of Git and state:** `non_sensitive_variables` rejects
  secret-like variable names (`TOKEN`, `SECRET`, `PASSWORD`, `CREDENTIAL`, etc.).
  Manage sensitive variables (cloud credentials, tokens, tenant/subscription IDs)
  out-of-band in each target workspace.
- **Deletion protection:** `tfe_project`, `tfe_team`, and `tfe_workspace` set
  `prevent_destroy = true`.

## One-time bootstrap & adoption workflow

1. **Seed workspace (manual, once):** Create a dedicated `hcp-admin` workspace
   in HCP Terraform (`auto-apply: false`, `speculative-enabled: false`,
   Terraform `1.17.3`, working directory `terraform/hcp-admin`).
2. **Scoped admin credential:** Supply a short-lived/rotated HCP admin token as
   a sensitive environment variable `TFE_TOKEN` (note: attaching a GitHub App
   VCS repo requires a GitHub-linked user token rather than an org token, and
   new private repos must be added to the Terraform Cloud GitHub App
   installation once in GitHub).
3. **Adopt existing resources without writes:** Record the plan in the private
   operations journal first. Adopt existing projects, teams, and workspaces
   using temporary `import {}` blocks in a private branch/override, verify an
   import-only plan (`+0 ~0 -0`, zero destroys or replacements) before owner
   confirmation, and remove the `import {}` blocks in a follow-up change.

## Local checks (no HCP credentials)

```sh
terraform -chdir=terraform/hcp-admin fmt -check -recursive
terraform -chdir=terraform/hcp-admin init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/hcp-admin validate
terraform -chdir=terraform/hcp-admin test
tflint --chdir=terraform/hcp-admin
```
