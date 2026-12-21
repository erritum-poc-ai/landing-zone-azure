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
  HCP["HCP Terraform (azure-pilot workspaces)"] -->|Read-only Team API token| Worker["Scheduled Backup Job (private runner / Azure Container Apps Job)"]
  Worker -->|Entra ID RBAC (no shared keys)| Blob["Azure Blob Storage (australiaeast, private, versioned, soft-delete, immutability)"]
  Blob -->|Diagnostic logs| LAW["Central Log Analytics (log-lz-pilot-aue)"]
```

### Target Azure Storage Account posture

| Control | Setting |
| --- | --- |
| Region | `australiaeast` |
| Resource group | `rg-lz-pilot-management-aue` (or dedicated backup RG) |
| Redundancy | `Standard_ZRS` (or `Standard_LRS` during initial pilot if cost-capped) |
| Network access | `publicNetworkAccess = "Disabled"` (private endpoint / trusted Azure service access) |
| Authentication | `allowSharedKeyAccess = false` (Entra ID RBAC only; no storage account keys or SAS tokens) |
| Transport security | `supportsHttpsTrafficOnly = true`, `minimumTlsVersion = "TLS1_2"` |
| Data protection | Blob versioning enabled, container & blob soft delete (30 days), time-based immutability policy (append/version-level WORM) |
| Observability | Storage Blob diagnostic settings routed to `log-lz-pilot-aue` |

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
2. **Azure side:** Entra Managed Identity (if run inside Azure Container Apps
   Jobs / Automation) or Entra OIDC identity assigned **Storage Blob Data
   Contributor** scoped strictly to the backup container, combined with a
   version-level immutability policy so the backup identity cannot delete or
   tamper with prior snapshots.
3. **Zero public exposure:** Do not run state-export jobs in public GitHub
   Actions workflows where logs or artifacts could be misconfigured. Prefer a
   private Azure-hosted scheduled job (for example, an Azure Container Apps Job
   on a daily cron) or a private runner with Key Vault secret injection.

## Verification and restore drill

1. Verify a scheduled backup creates a new versioned blob for each workspace
   (`governance`, `management`) and logs `StorageWrite` events in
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
3. Deploy the scheduled backup job using the read-only HCP Team API token stored
   in Azure Key Vault and run the first dry-run restore verification.
