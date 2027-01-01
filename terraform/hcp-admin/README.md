# HCP Terraform control-plane root (`hcp-admin`)

See [platform administration backup rollout and verification](../../docs/platform-backups.md).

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

## Isolated administration workspaces

Set `enable_platform_admin_workspaces = true` in the private, API-driven
`hcp-admin` workspace to manage these resources alongside the existing maps.

| Workspace | Working directory in its own reviewed configuration archive |
| --- | --- |
| `cloudflare-credentials` | `terraform/cloudflare-credentials` |
| `github-admin` | `terraform/github-admin` |

Both use the dedicated `platform-administration` project. The root owns
workspace settings and optional workspace access. No provider credentials, repository links, project
grants or target configurations are installed by this switch. Keep repository
identifiers in the private operations inventory. Do not duplicate these names
in the general input maps. Once created, leave the switch enabled.
Deletion protection rejects accidental removal.

1. Reconcile the private inventory against live metadata. Remove obsolete
   `vcs_repo` entries for already disconnected applications and supply the
   verified private `trusted_cloudflare_repository` for the platform link.
   Do not disconnect or reconnect live repositories in this operation.
2. Follow the immutable bundle and short-lived identity procedure above.
   Use the existing reviewed root and lock file. First request a plan-only
   run with the switch enabled. Verify the only additions are
   `tfe_project.platform[0]`, two `tfe_workspace.platform` instances and
   two `tfe_workspace_settings.platform` instances. The project and workspace
   name outputs should include the additions. Stop on any other resource
   changes, imports or drift.
3. Before a standard run, persist the verified private inputs, including the
   switch. Use a short-lived provider identity authorized to create the project
   and its workspaces and read existing managed resources. Permission to queue
   an HCP run alone does not grant those provider permissions. Review the
   saved plan again before manual approval.
4. Verify both workspaces use remote execution, have no state consumers and
   have automatic applies and speculative execution disabled. Review inherited
   organization access, variable sets and backup access before adding any
   privileged credentials. Commission the two workspaces separately. Keep
   credential delivery in a single workspace to avoid sharing token state.

### Dashboard staging handoff

The [Cloudflare credential root](https://github.com/erritum-poc-ai/landing-zone-cloudflare/tree/main/terraform/cloudflare-credentials)
runs in `cloudflare-credentials`. It issues a grant for the existing dashboard
staging Worker and publishes it through a separate owner-approved plan.
Keep both operations there. Neither `hcp-admin` nor `github-admin` needs
the issued token, its state or a copy of the provider credentials.
Follow the linked runbook for rotation and verify the [staging workflow](https://github.com/erritum-poc-ai/app-status-dashboard/actions/workflows/deploy-staging.yml)
after cutover.

[Cloudflare PR #9](https://github.com/erritum-poc-ai/landing-zone-cloudflare/pull/9) extended `cloudflare-credentials` to manage
the exact dashboard staging Access application, Service Auth policy and
90-day service token. The [HCP Terraform apply](https://app.terraform.io/app/erritum-poc-ai/workspaces/cloudflare-credentials/runs/run-PFHgmFZZVTLLibbK) also published two staging secrets and
`STAGING_URL`. The shared wildcard and owner Allow policy remain in
`cloudflare-apps`. Keep `staging_smoke_enabled` in the credentials workspace.
The [staging run](https://github.com/erritum-poc-ai/app-status-dashboard/actions/runs/52853464137) for `5812514` passed four signed-out and five authenticated
checks on 30 December 2026 UTC. See the [verification checklist](https://github.com/erritum-poc-ai/app-status-dashboard/blob/main/docs/operations/deploy-runbook.md#staging-verification).

### Optional workspace Write access

In a separate run after provisioning, verify the existing team in the HCP
organization and set `platform_writer_team_id` as a sensitive Terraform
variable in `hcp-admin`. Leave HCL parsing disabled. The default grants
nothing. The team ID will be present in restricted administrative state.

Expect exactly two `tfe_team_access.platform_writer` additions, one for
`cloudflare-credentials` and one for `github-admin`. Stop on any unrelated
change. If either grant already exists, import it before applying. Verify
the resulting access with the team identity. Write includes the ability to
queue applies, edit variables and access state. Treat team membership and
configuration uploads as privileged. Removing the input plans revocation of
both grants. No project role or team membership is managed by this option.

## Staging a name change

Keys in `projects` and `teams` identify Terraform instances. An optional
`name` changes the remote name while preserving the instance key. Omitting
it keeps the existing key as the name. Reference keys in workspace and access
maps, including during a rename. The key outputs continue to return keys.

Before an approved rename, check the full organization for collisions, including
objects outside this root. Compare the saved plan with the approved name list
and stop on replacement, grant changes, workspace reassignment or other drift.
Coordinate project renames with federated subjects and backup bindings. Keep
the previous subject available through validation. Roll back by restoring the
prior name on the same ID. Review any later key moves separately.
