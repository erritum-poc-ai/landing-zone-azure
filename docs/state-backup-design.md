# Encrypted HCP Terraform state backup to Azure Blob Storage

**Status:** Proposed (tracks [#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).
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
  principal that can only write new blob versions (no delete or overwrite of
  existing snapshots).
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
  HCP["HCP Terraform (azure-pilot workspaces)"] -->|Read-only Team API token| Worker["Scheduled backup job (Azure)"]
  Worker -->|Entra ID RBAC (no shared keys)| Blob["Azure Blob Storage (australiaeast, private, versioned, soft-delete, immutability)"]
  Blob -->|Diagnostic logs| LAW["Central Log Analytics (log-lz-pilot-aue)"]
```

### Target Azure Storage Account posture

| Control | Setting |
| --- | --- |
| Subscription | Dedicated backup subscription, separate from the pilot subscription |
| Region | `australiaeast` |
| Resource group | `rg-lz-pilot-state-backup-aue` |
| Redundancy | `Standard_LRS` for the pilot (`Standard_ZRS` supported) |
| Network access | `publicNetworkAccess = "Disabled"` (private endpoint / trusted Azure service access) |
| Authentication | `allowSharedKeyAccess = false` (Entra ID RBAC only; no storage account keys or SAS tokens) |
| Transport security | `supportsHttpsTrafficOnly = true`, `minimumTlsVersion = "TLS1_2"` |
| Data protection | Blob versioning enabled, container & blob soft delete (30 days), version-level time-based retention of 90 days, unlocked (see below) |
| Observability | Storage Blob diagnostic settings routed to `log-lz-pilot-aue` |

### Retention and isolation

The security standard is the
[ASD Essentials](https://www.cyber.gov.au/essentials) (cloud chapter). It asks
for backups on a defined schedule to storage protected by encryption and
immutable or equivalent controls, isolation from production with independent
access control, restore testing against recovery objectives, and central log
storage with sufficient retention. It sets no retention period.

- **Immutability: 90 days (owner's choice), unlocked.** An administrator can
  still shorten or remove the policy. Locking it cannot be undone, so it needs
  separate approval after a successful restore test.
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
  never sensitive values).

Terraform code is in Git and is not copied again.

### Known gaps against ASD Essentials for cloud

| Expectation | Position |
| --- | --- |
| Defined schedule, unchangeable storage | Storage deployed; scheduled copy not yet built |
| Backups isolated with independent access control | Partly met: separate subscription, but the same Entra tenant and owner |
| Restore tested against targets | Not done |

### Object layout and encryption

- Blob path convention: `<project>/<workspace>/<YYYY>/<MM>/<DD>/<state-version-id>.tfstate.enc`
- Encryption in transit: TLS 1.2+ to both HCP Terraform API and Azure Blob Storage.
- Encryption at rest: Azure Storage Service Encryption (SSE) enabled by default,
  with optional client-side envelope encryption (Azure Key Vault key wrap) before
  upload if defense-in-depth beyond storage-layer SSE is required.

### Identity and least privilege

1. **HCP Terraform side:** Dedicated read-only Team API token scoped to project
   `azure-pilot` (`can-read-state-versions: true`, `can-queue-run: false`,
   `can-queue-apply: false`, `can-update: false`, `can-destroy: false`).
2. **Azure side:** a managed identity that can only add new blobs in the backup
   container (a custom role with the `blobs/add/action` data action, so no read,
   overwrite or delete). Verify this live before relying on it. Version-level
   immutability protects existing snapshots as a second control.
3. **Zero public exposure:** Do not run state-export jobs in public GitHub
   Actions workflows where logs or artifacts could be misconfigured. Run a
   scheduled Azure job that reads the HCP token from Azure Key Vault.

### Scheduled job hosting (open decision)

The storage account accepts no network connection today, so the job needs one.
Figures are Australia East list prices in AUD, checked on 2026-12-22.

| Option | Network access | Cost and trade-off |
| --- | --- | --- |
| Azure Functions (Flex Consumption), virtual network and service endpoints | Storage and Key Vault allow only the job's subnet | No endpoint charge. Python code with tests; needs its own host storage and a code deployment step |
| Azure Functions with private endpoints (preferred by the Cloud Adoption Framework) | No public endpoint access | About 11 a month for each endpoint, plus DNS zones; two or more endpoints exceed the backup budget of 10 |
| Logic Apps (Consumption) workflow | Storage allows one named workflow; Key Vault allows Microsoft's shared Logic Apps addresses | No code to host and near zero cost; harder to test, and no built-in checksum |

Ruled out: Azure Container Apps jobs (a custom virtual network adds a billed
load balancer and public IP) and Azure Automation cloud jobs (cannot reach
firewalled storage).

## Verification and restore drill

1. Verify a scheduled backup creates a new blob for each workspace in the
   project and logs `StorageWrite` events in
   `log-lz-pilot-aue`.
2. Confirm an attempt to delete or overwrite a protected snapshot blob is denied
   by the immutability policy.
3. Perform a non-destructive dry-run inspection: download one snapshot into an
   ephemeral private environment, verify SHA-256 digest and Terraform state
   serial/lineage metadata, and delete the local copy immediately without
   pushing state or running `terraform apply`.

## Rollout sequence

1. Complete Phase 1 `management` workspace (`log-lz-pilot-aue` and budget alert)
   so diagnostics and cost guardrails are active first.
2. Add the backup Storage Account Terraform configuration (private, Entra RBAC
   only, versioned, immutable) in a reviewed PR with mocked tests.
3. Create the dedicated backup subscription (owner), grant the backup identities
   access to it, and apply the storage configuration after plan review.
4. Deploy the scheduled backup job using the read-only HCP Team API token stored
   in Azure Key Vault and run the first dry-run restore verification.
