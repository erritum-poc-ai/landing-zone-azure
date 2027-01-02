# State backup restore runbook

Step-by-step guide for verifying or restoring an HCP Terraform state backup
from the `tfstate-backups` container. See
[state-backup-design.md](state-backup-design.md) for the architecture and
targets (tracking [#7](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7)).

## When to use this runbook

- **Quarterly restore drill** (and after major changes to the backup job,
  storage, or retention policy).
- **Recovery** when an HCP Terraform workspace state is lost, corrupted, or
  needs to be rebuilt from the independent Azure copy.

## Targets

| Metric | Target |
| --- | --- |
| RPO | 24 hours (daily overnight Sydney-time run) |
| RTO | One working day |
| Retention | 90 days (version-level immutability, **locked** after the 2026-12-22 restore drill) |

## Prerequisites

- Owner sign-in via Azure CLI on the backup subscription.
- A private operations-journal entry recorded **before** granting temporary
  access to the backup storage account.
- A clean, temporary local directory outside any Git repository.
- An independently approved inventory of the workspace IDs and lineages,
  including the administration workspaces. Keep it separate from the backup
  being checked. Never paste state, binding maps or credentials into a ticket.

### Choose a recovery host

Use an approved, disposable Linux VM on a trusted network. Prefer an existing
private path to the backup container. For a one-off local drill, an isolated
VM on an operator network with a stable, dedicated public IPv4 address can
use the temporary access procedure below. Keep state out of shared folders,
cloud sync and terminal output. Use encrypted temporary storage and encrypted
or disabled swap. Check the Terraform version against the backed-up workspaces.

[Standard Cloud Shell](https://learn.microsoft.com/en-us/azure/cloud-shell/vnet/overview)
runs in a separate Microsoft network. A successful control-plane read of the
storage account does not prove access to blobs. Use Cloud Shell for metadata
checks. A private Cloud Shell session would need a separately approved network
path, isolation and cleanup controls, and an independently verified toolchain
before it could handle state. Never allowlist a shared Cloud Shell outbound IP.

## 1. Open temporary read access

The backup storage account denies network access by default. Keep the
backup job's add-only permission (`blobs/add/action`) unchanged. Check network
reachability and the operator's data-plane role independently. If either is
missing, obtain approval for the specific exception before proceeding.

1. Record the baseline, approved operator, window and cleanup owner privately.
2. If required, assign temporary `Storage Blob Data Reader` to the approved
   user on the `tfstate-backups` container only.
3. If required for an approved external host, allow only its dedicated
   public IPv4 address (`/32`). [Storage firewall limitations](https://learn.microsoft.com/en-us/azure/storage/common/storage-network-security-limitations)
   apply to same-region Azure clients. For an Azure VM, use an approved
   storage service endpoint and subnet rule or a private endpoint with DNS.
4. Verify container access using Entra authentication before downloading
   any data. Stop if the identity or network path is unexpected.

## 2. Download and verify a backup run

For [platform administration](platform-backups.md), an `awaiting-first-state`
entry has no restore point. Only `copied` entries are recoverable.

1. For a complete daily recovery point, download both
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-platform.json` and
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-workload.json`. Each file is written
   **only** when its isolated scope succeeded; the platform record also
   requires every settings export section to succeed.
2. For a targeted workspace recovery or an incomplete run, download
   `state-runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json`. Check `scope`,
   `complete`, and `failures`, then use only `workspaces` entries whose status
   is `copied`.
   The matching independent record is
   `workspace-runs/<project>/<workspace>/<workspace-id>/copied/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`.
3. For each selected `copied` entry:
   - Download the blob at `blob`.
   - Parse it as JSON.
   - Verify the computed SHA-256 matches `sha256`.
   - Verify `serial` and `lineage` match the JSON fields in the state file.
4. Download `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json` at the matching scope
   timestamp, parse it as JSON, and confirm it contains only the expected
   sections (platform `azureRbac`, `entra`, `hcp` and workload `hcp` only) with no secrets, tokens, or private
   keys.

## Migration to isolated schedules

1. Before applying the infrastructure change, compare `expected_workspaces`
   with the current HCP inventory and classify only platform-owned names in
   `platform_workspaces`. Every other approved name routes to the workload run.
2. Apply the Terraform alert and app-setting changes, deploy the matching job
   package, and grant both scheduled-query identities `Log Analytics Reader`
   on the protected workspace as one coordinated change.
3. Expect both alerts to remain active until the first new platform and
   workload invocations finish. Legacy unsuffixed `runs/` records are retained
   but deliberately do not satisfy the new aggregate query.
4. Confirm the 16:30 UTC platform record exists before the 17:00 UTC workload
   invocation, then confirm every expected workspace has a `copied` result and both alerts resolve.
5. Keep all legacy immutable records. Restore tooling may continue listing the
   same top-level prefixes, but must recognize the new scope suffix and status
   directory before selecting a recovery point.

## 3. Restore a workspace state (recovery only)

Do **not** push state into a live workspace during a routine drill.

For an actual recovery:

1. Confirm which workspace and backup timestamp to restore.
2. Review the state version and check whether any live Azure changes happened
   after the backup timestamp.
3. In HCP Terraform, upload the verified `.tfstate` file to the target
   workspace (keeping `auto-apply` off).
4. Queue a speculative or normal **plan** to verify the restored state matches
   live Azure resources before allowing any apply.
5. Use `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json` as reference when rebuilding
   Entra apps, Azure RBAC assignments, or HCP workspace settings that state does
   not store.

## 4. Clean up temporary access and local files

Always perform cleanup in a `finally` step (even if verification fails):

1. Delete the local temporary directory containing the downloaded `.tfstate`
   and `settings/` files.
2. Revert only the network exception created for this drill.
3. Remove only the temporary `Storage Blob Data Reader` assignment created
   for this drill. Dispose of the temporary host and any associated disks.
4. Verify:
   - Network rules match the recorded baseline, normally zero IP exceptions.
   - No temporary operator assignment remains on `tfstate-backups`.
   - The local temporary directory no longer exists.
5. Update the private operations-journal record with the UTC times, checksum
   verification outcome, and cleanup confirmation.

## 5. Immutability lock (already locked)

The 90-day time-based immutability policy on the backup storage account was
**locked** after the 2026-12-22 restore drill passed (see
`terraform/state-backup/main.tf`). Locking is **irreversible**: the retention
period cannot be shortened or removed until protected versions expire. For any
new backup storage account or container, keep the policy unlocked until a
restore drill has passed and the owner gives separate, explicit approval.

## Restore and reconcile identity

Match project, name, immutable workspace ID and approved lineage against the
private inventory before accepting a manifest. Check the ID segment on both
the state and result URI, then verify the serial and SHA-256 against the
retrieved bytes. Never select by name alone. A replacement workspace, a
changed lineage or absent state requires owner reconciliation with historical
records before changing the binding. Quarantine unrecognized names. New
workspaces must establish their first state before enrollment. Retain old
evidence under the original ID. During migration verify legacy records using
independent historical inventory and exclude them from freshness checks.

Each timer exports HCP metadata only for its own bound workspace IDs.
The platform settings file includes Entra and Azure RBAC. Use the matching
workload settings file for application recovery. Verify both scope markers
independently. Reject missing state or mismatched lineage before blob creation.
