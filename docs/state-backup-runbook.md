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

## 1. Open temporary read access

The backup storage account denies all public access except the job subnet, and
the job identity has add-only access (`blobs/add/action`). For a drill or
restore, grant yourself the minimum temporary read access:

1. Record the planned access in the private operations journal.
2. Assign `Storage Blob Data Reader` to your signed-in user on the
   `tfstate-backups` container scope only.
3. Add your current public IPv4 address (`/32`) to the backup storage
   account's network rules.

## 2. Download and verify a backup run

1. Download the run record for the target timestamp:
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`.
   (A `runs/` file is written **only** when every workspace state copy and
   every settings export section succeeded.)
2. For each entry in `workspaces`:
   - Download the blob at `blob`.
   - Parse it as JSON.
   - Verify the computed SHA-256 matches `sha256`.
   - Verify `serial` and `lineage` match the JSON fields in the state file.
3. Download `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`, parse it as JSON, and
   confirm it contains only the expected sections (`azureRbac`, `entra`, `hcp`)
   with no secrets, tokens, or private keys.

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
5. Use `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json` as reference when rebuilding
   Entra apps, Azure RBAC assignments, or HCP workspace settings that state does
   not store.

## 4. Clean up temporary access and local files

Always perform cleanup in a `finally` step (even if verification fails):

1. Delete the local temporary directory containing the downloaded `.tfstate`
   and `settings/` files.
2. Remove your temporary `/32` IP rule from the backup storage account.
3. Remove the temporary `Storage Blob Data Reader` role assignment from the
   `tfstate-backups` container.
4. Verify:
   - Storage account `ipRules` count is `0`.
   - No leftover operator role assignment exists on `tfstate-backups`.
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
