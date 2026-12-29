# Encrypted HCP Terraform state backup to Azure Blob Storage

**Status:** The pilot backup was deployed and an initial restore drill was
completed in December 2026 (see [#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).
Use the [operations runbook](pilot-operations-runbook.md) to check current job
and alert health; the deployment and drill do not prove a recent backup.
This document does not authorize provisioning, role assignments, or a Terraform apply.

## Context

HCP Terraform stores and versions remote state for every workspace in the
`azure-pilot` project (`governance`, `management`, and future workload
workspaces). Maintaining an independent, encrypted backup copy of each
workspace's latest state version in Azure Blob Storage provides cloud-native
disaster recovery, portability, and protection against accidental workspace
deletion or SaaS unavailability.

## Goals and non-goals

### Goals

- Store immutable, versioned, encrypted snapshots of HCP Terraform state files
  for all `azure-pilot` workspaces in a dedicated Azure Storage Account in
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
  HCP["HCP Terraform (azure-pilot workspaces)"] -->|Read-only team token| Job["Daily Azure Function (own virtual network)"]
  Vault["Key Vault"] -->|HCP token| Job
  Settings["Microsoft Graph and Azure Resource Manager"] -->|Read-only settings| Job
  Job -->|Managed identity, add only| Blob["Backup storage (australiaeast, versioned, immutable)"]
  Blob -->|Diagnostic logs| LAW["Protected platform Log Analytics (log-lz-pilot-platform-aue)"]
```

### Target Azure Storage Account posture

| Control | Setting |
| --- | --- |
| Subscription | Dedicated backup subscription, separate from the pilot subscription |
| Region | `australiaeast` |
| Resource group | `rg-lz-pilot-state-backup-aue` |
| Redundancy | `Standard_LRS` for the pilot (`Standard_ZRS` supported) |
| Network access | Deny by default; only the job's subnet is allowed |
| Authentication | `allowSharedKeyAccess = false` (Entra ID RBAC only; no storage account keys or SAS tokens) |
| Transport security | `supportsHttpsTrafficOnly = true`, `minimumTlsVersion = "TLS1_2"` |
| Data protection | Blob versioning enabled, container & blob soft delete (30 days), version-level time-based retention of 90 days, locked (see below) |
| Observability | Storage Blob diagnostic settings routed to protected `log-lz-pilot-platform-aue` |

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
  assignments. It shares the Entra tenant with the pilot, so tenant-level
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

State does not record everything needed to rebuild the pilot. The daily run also
saves, without any secret or sensitive value:

- Entra app registrations, service principals, federated credentials and app
  role assignments used by the pilot.
- Azure role assignments and custom role definitions for the pilot and backup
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

- State: `<project>/<workspace>/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<state-version-id>.tfstate`,
  stored exactly as HCP returns it.
- Settings export: `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`.
- Success record: `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`, written only when the
  whole run succeeds.
- Encryption in transit: TLS 1.2 or later.
- Encryption at rest: Azure Storage service-side encryption. There is no extra
  client-side encryption, because a restore would then also depend on keeping
  that key.

### Identity and least privilege

1. **HCP Terraform:** a token for a dedicated team with read access to the
   `azure-pilot` project only. It cannot queue or apply runs or write state.
2. **Azure:** one user-assigned managed identity for the job, with:
   - add-only access to the backup container (a custom role with the
     `blobs/add/action` data action, so no read, overwrite or delete). Verify
     this live before relying on it. Immutability is the second control.
   - read access to the token secret in Key Vault.
   - data access to the function's own host storage, which the platform needs.
     It holds no backups.
   - read access to role assignments and definitions in the pilot and backup
     subscriptions.
3. **Microsoft Graph:** `Application.Read.All`, for the settings export. This
   reads every app registration in the tenant and needs owner consent.
4. **No GitHub Actions:** the job never runs in public workflows, and GitHub
   holds no Azure credentials.

### Scheduled job hosting

The job is a Python Azure Function on the Flex Consumption plan, joined to its
own virtual network. Storage and Key Vault allow only that subnet, through
service endpoints. The timer starts a fresh Python subprocess for each
workspace and enforces a 120-second wall timeout, so the parent can
continue after a crash or timeout within the shared ten-minute timer. Any failure
still suppresses the run's success records.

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

1. Verify a scheduled run creates a new blob for each workspace in the project,
   writes its success record and logs `StorageWrite` events in
   `log-lz-pilot-platform-aue`.
2. Confirm that the job identity cannot read, overwrite or delete a blob, and
   that immutability refuses deletion of a protected snapshot.
3. Perform a non-destructive dry-run inspection: download one snapshot into an
   ephemeral private environment, verify the SHA-256 digest and Terraform state
   serial and lineage, and delete the local copy immediately without pushing
   state or running `terraform apply`. This needs temporary network and read
   access, removed afterwards.

An email alert fires when no success record has been written in 26 hours, so it
covers both a failed run and a run that never started.

## Rollout sequence

1. Complete the Phase 1 `management` platform workspace
   (`log-lz-pilot-platform-aue` and its cap alert) so protected diagnostics and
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
