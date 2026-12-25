# State backup job

A daily Azure Function that copies HCP Terraform state into the backup storage
account. The design is in
[docs/state-backup-design.md](../../docs/state-backup-design.md).

The job was deployed as part of the pilot. Deployment history is not evidence
of a recent successful run: check the current success record and alert health
using the [operations runbook](../../docs/pilot-operations-runbook.md).

## What one run does

1. Reads the HCP team token from Key Vault using the job's managed identity.
2. Copies the current state of every workspace in the project.
3. Saves the settings that state does not record (Entra apps, Azure roles and
   HCP workspace settings), without secrets or variable values.
4. Writes `runs/<date>/<time>.json` **only if every step succeeded**. The alert
   watches for this file, so a missing file means a failed or missed run.

A failure in one workspace or export section does not stop the others. The run
then ends with an error that names what failed.

## Files written

| Path in the container | Content |
| --- | --- |
| `<project>/<workspace>/<YYYY>/<MM>/<DD>/<HHMMSS>Z-<state-version-id>.tfstate` | State exactly as HCP returned it |
| `settings/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json` | Settings export |
| `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json` | Success record with serial, lineage and SHA-256 of each state |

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
| `HCP_PROJECT` | HCP project name |
| `EXPORT_SUBSCRIPTION_IDS` | Comma-separated subscriptions whose roles are exported |
| `EXPORT_APP_NAME_PREFIX` | Name prefix of the pilot's app registrations |

`IDENTITY_ENDPOINT` and `IDENTITY_HEADER` are supplied by Azure. No app setting
holds a secret.

## Limits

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
