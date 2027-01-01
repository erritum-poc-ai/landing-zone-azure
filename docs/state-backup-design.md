# Encrypted HCP Terraform state backup to Azure Blob Storage

**Status:** The initial backup was deployed and an initial restore drill was
completed in December 2026 (see [#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).
Use the [operations runbook](operations-runbook.md) to check current job
and alert health; the deployment and drill do not prove a recent backup.
This document does not authorize provisioning, role assignments, or a Terraform apply.

## Context

The optional [platform administration inventory](platform-backups.md) adds
`cloudflare-credentials` and `github-admin` to the platform job only.

HCP Terraform stores and versions remote state for every workspace in the
configured Azure platform project. Platform-owned workspaces and lower-trust application
workspaces share that project but are backed up by separate scheduled
invocations. Maintaining an independent, encrypted backup copy of each
workspace's latest state version in Azure Blob Storage provides cloud-native
disaster recovery, portability, and protection against accidental workspace
deletion or SaaS unavailability.

## Goals and non-goals

### Goals

- Store immutable, versioned, encrypted snapshots of HCP Terraform state files
  for all configured workspaces in a dedicated Azure Storage Account in
  `australiaeast`.
- Enforce least privilege: a read-only HCP Terraform Team API token (zero apply
  or state-write permissions) paired with an Entra OIDC or Managed Identity
  principal that can only add new blobs (no delete or overwrite of existing
  snapshots).
- Keep all state contents, signed download URLs, and credentials strictly out of
  public GitHub repositories and GitHub Actions logs.
- Define a repeatable, non-destructive dry-run restore verification procedure.

### Non-goals

- Replacing HCP Terraform as the primary remote state backend or locking engine.
- Storing state backups in a public repository or unencrypted local directory.
- Automating live state pushes or `terraform apply` from backup jobs.

## Architecture

```mermaid
flowchart LR
  HCP["HCP Terraform (platform and application workspaces)"] -->|Read-only team token| Platform["16:30 platform invocation"]
  HCP -->|Read-only team token| Workload["17:00 workload invocation"]
  Vault["Key Vault"] -->|HCP token| Platform
  Vault -->|HCP token| Workload
  Settings["Microsoft Graph and Azure Resource Manager"] -->|Read-only settings| Platform
  Platform -->|Managed identity, add only| Blob["Backup storage (australiaeast, versioned, immutable)"]
  Workload -->|Managed identity, add only| Blob
  Blob -->|Diagnostic logs| LAW["Protected platform Log Analytics"]
```

### Target Azure Storage Account posture

| Control | Setting |
| --- | --- |
| Subscription | Dedicated backup subscription, separate from the initial subscription |
| Region | `australiaeast` |
| Resource group | `backup_resource_group_name` |
| Redundancy | `Standard_LRS` for the deployment (`Standard_ZRS` supported) |
| Network access | Deny by default; only the job's subnet is allowed |
| Authentication | `allowSharedKeyAccess = false` (Entra ID RBAC only; no storage account keys or SAS tokens) |
| Transport security | `supportsHttpsTrafficOnly = true`, `minimumTlsVersion = "TLS1_2"` |
| Data protection | Blob versioning enabled, container & blob soft delete (30 days), version-level time-based retention of 90 days, locked (see below) |
| Observability | Storage Blob diagnostic settings routed to protected `platform_log_analytics_workspace_id` |

### Retention and isolation

The security standard is the
[ASD Essentials](https://www.cyber.gov.au/essentials) (cloud chapter). It asks
for backups on a defined schedule to storage protected by encryption and
immutable or equivalent controls, isolation from production with independent
access control, restore testing against recovery objectives, and central log
storage with sufficient retention. It sets no retention period.

- **Immutability: 90 days (owner's choice), locked.** Locking cannot be
  undone and prevents shortening or removing the retention policy. Approved by
  the owner after the 2026-12-22 restore drill passed.
- **Isolation:** backups live in their own subscription with their own role
  assignments. It shares the Entra tenant with the deployment, so tenant-level
  administrators can still reach both.

### Backup targets

The owner approved these on 2026-12-22. ASD Essentials asks for defined targets
but sets no numbers, so the values are this project's choices.

| Target | Value |
| --- | --- |
| Schedule | Daily, overnight Sydney time |
| Recovery point objective (most data lost) | 24 hours |
| Recovery time objective (time to restore) | One working day |
| Restore test | Every three months, and after major changes |
| Alerting | Alert the owner if a backup fails or does not run |

### Settings export

State does not record everything needed to rebuild the deployment. The daily run also
saves, without any secret or sensitive value:

- Entra app registrations, service principals, federated credentials and app
  role assignments used by the deployment.
- Azure role assignments and custom role definitions for the primary and backup
  scopes.
- HCP Terraform project, team, workspace and variable settings (names and flags;
  never variable values).

HCP shows a team token only what its own team may see, so the team settings in
the export can be incomplete. A token that sees every team can also change
settings, so the job does not use one.

Terraform code is in Git and is not copied again.

### Known gaps against ASD Essentials for cloud

| Expectation | Position |
| --- | --- |
| Defined schedule, unchangeable storage | Daily job and locked storage deployed; check the latest success record and alert health |
| Backups isolated with independent access control | Partly met: separate subscription, but the same Entra tenant and owner |
| Restore tested against targets | Initial drill completed in December 2026; repeat quarterly and after major changes |

### Object layout and encryption

- State: `<project>/<workspace>/<workspace-id>/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<state-version-id>.tfstate`,
  stored exactly as HCP returns it.
- Workspace result:
  `workspace-runs/<project>/<workspace>/<workspace-id>/<status>/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`,
  written after every attempt with a `copied` or sanitized
  `failed` status.
- State-run manifest: `state-runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json`,
  written for complete and partial scope runs with explicit failures.
- Settings export: `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json`.
- Complete scope record: `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json`, written
  only when that scope succeeds. A daily cycle is complete only when both
  `platform` and `workload` records exist.
- Encryption in transit: TLS 1.2 or later.
- Encryption at rest: Azure Storage service-side encryption. There is no extra
  client-side encryption, because a restore would then also depend on keeping
  that key.

### Identity and least privilege

1. **HCP Terraform:** a token for a dedicated team with read access to the
   configured project only. It cannot queue or apply runs or write state.
2. **Azure:** one user-assigned managed identity for the job, with:
   - add-only access to the backup container (a custom role with the
     `blobs/add/action` data action, so no read, overwrite or delete). Verify
     this live before relying on it. Immutability is the second control.
   - read access to the token secret in Key Vault.
   - data access to the function's own host storage, which the platform needs.
     It holds no backups.
   - read access to role assignments and definitions in the primary and backup
     subscriptions.
3. **Microsoft Graph:** `Application.Read.All`, for the settings export. This
   reads every app registration in the tenant and needs owner consent.
4. **No GitHub Actions:** the job never runs in public workflows, and GitHub
   holds no Azure credentials.

### Scheduled job hosting

The job is a Python Azure Function on the Flex Consumption plan, joined to its
own virtual network. Storage and Key Vault allow only that subnet, through
service endpoints. The platform timer runs first with an explicit allowlist;
the later workload timer processes every other approved workspace. Each timer
starts a fresh Python subprocess per selected workspace and enforces a
120-second wall timeout. Each outcome is recorded independently, and a partial
state-run manifest retains successful sibling metadata. Any failure suppresses
only its scope's complete record and raises an error.

State downloads are capped at 64 MiB and streamed into an anonymous `0600`
temporary file while SHA-256 and Content-MD5 are calculated. A bounded parser
reads serial and lineage through a read-only mapping without constructing the
state's JSON object graph. The same rewindable file is uploaded with an
explicit content length, Content-MD5 and create-only precondition, then closed
on every success or failure path.

The Cloud Adoption Framework prefers private endpoints. Those cost about AUD 11 a
month each (Australia East list price, checked 2026-12-22), and two or more
exceed the backup budget of AUD 10. The accepted difference: storage and Key
Vault keep a public address that refuses every other network.

Also ruled out: Logic Apps (harder to test, and Key Vault would have to allow
Microsoft's shared addresses), Container Apps jobs (a custom virtual network adds
a billed load balancer and public IP) and Azure Automation cloud jobs (cannot
reach firewalled storage).

## Verification and restore drill

1. Verify the two scheduled invocations cover every expected workspace, create
   both scope records, and log successful `copied` result writes
   in `platform_log_analytics_workspace_id`.
2. Confirm that the job identity cannot read, overwrite or delete a blob, and
   that immutability refuses deletion of a protected snapshot.
3. Perform a non-destructive dry-run inspection: download one snapshot into an
   ephemeral private environment, verify the SHA-256 digest and Terraform state
   serial and lineage, and delete the local copy immediately without pushing
   state or running `terraform apply`. This needs temporary network and read
   access, removed afterwards.

One email alert requires complete records from both scopes within 26 hours. A
separate inventory-backed alert reports any expected workspace without a
successful `copied` result, including a workspace omitted from
HCP discovery entirely.

## Rollout sequence

1. Complete the Phase 1 `management` platform workspace
   (`platform_log_analytics_workspace_id` and its cap alert) so protected diagnostics and
   cost guardrails are active first.
2. Add the backup Storage Account Terraform configuration (private, Entra RBAC
   only, versioned, immutable) in a reviewed PR with mocked tests.
3. Create the dedicated backup subscription (owner), grant the backup identities
   access to it, and apply the storage configuration after plan review.
4. Add the job code with tests (no deployment).
5. Add the job infrastructure in a reviewed PR with mocked tests; the owner
   applies it.
6. Grant the job its access, store the HCP token in Key Vault, deploy the code
   from `main`, then run the first backup and restore test.

Each timer exports HCP metadata only for its own bound workspace IDs.
The platform settings file includes Entra and Azure RBAC. Use the matching
workload settings file for application recovery. Verify both scope markers
independently. Reject missing state or mismatched lineage before blob creation.
