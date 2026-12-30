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
  `auto_apply = true` or `speculative_enabled = true`. Only ordinary managed targets may use VCS. Plans for
  merged commits on the protected branch remain available for review.
- **Secrets stay out of Git and state:** `non_sensitive_variables` rejects
  secret-like variable names (`TOKEN`, `SECRET`, `PASSWORD`, `CREDENTIAL`, etc.).
  Manage sensitive variables (cloud credentials, tokens, tenant/subscription IDs)
  out-of-band in each target workspace.
- **Deletion protection:** `tfe_project`, `tfe_team`, and `tfe_workspace` set
  `prevent_destroy = true`.

## One-time bootstrap & adoption workflow

1. Keep the administrative workspace API-driven with no VCS connection,
   automatic applies, speculative runs, inherited write tokens or standing
   admin variables. Disconnect existing links and revoke historical credentials
   at their issuer. Inspect run history before resuming operations.
2. Use a narrow read-only identity for refresh. Approve the exact commit and
   locked provider hashes offline. Reject new modules, provider binaries,
   provisioners and external programs. Upload only that verified snapshot to
   an isolated runner with egress restricted to HCP and approved providers.
   Authorize one operation at a time with a short-lived scoped credential.
   Keep project/workspace lifecycle and team-access changes in separate runs
   with separate identities and approvals. Reject plans outside the approved
   resource set. Revoke each credential immediately even on failure. Never
   expose an administrative token to a VCS-triggered plan.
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
