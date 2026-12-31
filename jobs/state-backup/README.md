# State backup job

A daily Azure Function app with isolated platform and workload timers that
copies HCP Terraform state into the backup storage account. The design is in
[docs/state-backup-design.md](../../docs/state-backup-design.md).

The job was deployed as part of the deployment. Deployment history is not evidence
of a recent successful run: check the current success record and alert health
using the [operations runbook](../../docs/operations-runbook.md).

## What one scheduled cycle does

1. Reads the HCP team token from Key Vault using the job's managed identity.
2. At 16:30 UTC, copies only the explicitly configured platform workspaces.
3. At 17:00 UTC, copies only the other inventoried workspaces. Unknown names require reconciliation before copying.
4. Writes an immutable result for each attempted workspace and a state-run
   manifest that lists both successful and failed workspaces.
5. The platform invocation saves the settings that state does not record
   (Entra apps, Azure roles and HCP workspace settings), without secrets or
   variable values.
6. Writes `runs/<date>/<time>-<scope>.json` **only if that scope succeeded**.
   The aggregate alert requires both `platform` and `workload` records.

A timeout, crash or ordinary failure in one workspace does not stop the others.
The run still ends with an error that names what failed, but successful siblings
retain their own result records and remain listed in the partial state-run
manifest. A workload failure cannot suppress the platform scope's record.
Missing expected names and newly discovered names absent from the inventory
keep their scope incomplete until the inventory is reconciled.

## Files written

| Path in the container | Content |
| --- | --- |
| `<project>/<workspace>/<workspace-id>/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<state-version-id>.tfstate` | State exactly as HCP returned it |
| `workspace-runs/<project>/<workspace>/<workspace-id>/<status>/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json` | Independent `copied`, `awaiting-first-state` or sanitized `failed` result |
| `state-runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json` | Complete or partial scope manifest with explicit failures |
| `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json` | Settings export |
| `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<scope>.json` | Complete scope record with serial, lineage and SHA-256 of copied state |

Times are UTC. The job only creates new files; it never reads, overwrites or
deletes them.

## Settings

| App setting | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | Client ID of the job's user-assigned identity |
| `BACKUP_BLOB_ENDPOINT` | Blob endpoint of the backup storage account |
| `BACKUP_CONTAINER` | Backup container name |
| `HCP_TOKEN_SECRET_URI` | Key Vault secret URI of the HCP team token |
| `HCP_ORGANIZATION` | HCP organization name |
| `HCP_PROJECT` | Comma-separated HCP project names |
| `EXPECTED_WORKSPACES` | JSON project-to-workspace inventory used for missing-workspace detection |
| `PLATFORM_WORKSPACES` | JSON project-to-workspace map assigned to the earlier platform invocation |
| `EXPORT_SUBSCRIPTION_IDS` | Comma-separated subscriptions whose roles are exported |
| `EXPORT_APP_NAME_PREFIX` | Name prefix of the deployment's app registrations |

`IDENTITY_ENDPOINT` and `IDENTITY_HEADER` are supplied by Azure. No app setting
holds a secret.

## Limits

- State responses are capped at 64 MiB and streamed, while hashing, into an
  anonymous `0600` temporary file. Metadata parsing uses a read-only mapping,
  a 128-level JSON depth limit and 1 KiB metadata-token limit; the state is
  never materialized as a Python object graph.
- Each state copy runs in a fresh Python subprocess with a 120-second wall
  timeout. The parent kills a timed-out worker and proceeds to later
  workspaces. It records each outcome and a partial state-run manifest while
  withholding the affected scope's complete record for an incomplete run.
  Workers still share the host and run sequentially. Several slow workspaces
  can consume the ten-minute timer budget. Monitor total duration and check
  the manifests after deploying the complete job package.
- Workspace freshness counts only create-success log entries under the
  `copied` result paths. A `failed` result remains useful
  evidence but cannot satisfy the freshness alert.
- The HCP team token sees only its own team's settings, so the team lists in the
  export can be incomplete.
- Logs name workspaces and HTTP status codes only. They never contain state,
  tokens or download links.

## Test

The tests use only the Python standard library and no network:

```console
python -m unittest discover -s jobs/state-backup/tests -v
```

The function runs on Python 3.13.

Each timer exports HCP metadata only for its own bound workspace IDs.
The platform settings file includes Entra and Azure RBAC. Use the matching
workload settings file for application recovery. Verify both scope markers
independently. Reject missing state or mismatched lineage before blob creation.
