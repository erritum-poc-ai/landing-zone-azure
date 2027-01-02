# Enrol platform administration in Azure Blob backups

Merging the code leaves both options off. Record approvals, IDs, lineages,
image digests and results privately. Treat access to state as access to the
credentials it contains. Use the existing protected container and its retention
policy. Do not copy state into Git, tickets, terminal logs or workflow artifacts.

## Owner rollout

1. Check recent results for both schedules and review the last apply of each
   root. Resolve any unrelated alert retirement or drift separately. Preserve
   alert coverage and keep the legacy Function stopped. Confirm the two jobs'
   shared managed identity and Key Vault token are acceptable for this data.
   Routing limits what the workload job processes. Both jobs can use the same
   credential, so review who can modify or start either job.
2. In [hcp-admin](../terraform/hcp-admin/README.md) set the sensitive Terraform
   string `platform_backup_team_id` to the existing dedicated backup team
   behind the vault token. Check membership, inherited permissions and existing
   grants first. Use a short-lived authorized provider identity. Review the
   plan for exactly one custom project grant (settings and run reads) and two
   workspace grants (read runs, variables and state). Reject writer, admin,
   state sharing or unrelated changes. Approve separately and remove temporary
   access. Verify project visibility, workspace identity, variable listing and
   state read permission as the backup team without logging response bodies.
3. Independently verify IDs and current state lineages against trusted HCP
   records. In [state-backup](../terraform/state-backup/README.md) set
   the additional sensitive Terraform variable `administration_bindings`
   with HCL enabled. Replace the example values privately.

   ```hcl
   {
     cloudflare-credentials = { id = "ws-ExampleOne", lineage = "verified-lineage" }
     github-admin           = { id = "ws-ExampleTwo", lineage = null }
   }
   ```

   Use null only when HCP explicitly shows no current state with read
   permission. If state exists, supply its approved lineage immediately.
   Keep the original inventory and bindings intact. Have the authorized
   operator update the stopped Function and missing-workspace alert. Read
   back the Function settings using the app settings list endpoint. Compare
   the exact values to the reviewed release, without logging them. Set
   `verified_inventory_hashes` in HCP as a sensitive Terraform map with HCL
   enabled. Use these four keys and the lowercase SHA-256 hex digest of
   each live UTF-8 value with no added newline.

   - `EXPECTED_WORKSPACES`
   - `HCP_PROJECT`
   - `PLATFORM_WORKSPACES`
   - `WORKSPACE_BINDINGS`

   Run a fresh Terraform plan. Require zero pending changes before deployment.
   Do not grant the routine apply identity Function write or settings-list
   access. The site GET omits the values, so Terraform can retain old inventory
   in state. The inventory and filter exclusions keep that cache out of the release
   decision. A stored receipt proves the last check only. Recheck Azure
   directly before every deployment and replace the receipt after any change.
   Never restore inventory from the cached site body or use that body for
   unrelated site updates. Use the reviewed operator settings instead.
4. Follow the [operator release](../jobs/state-backup/CONTAINER.md) with
   the reviewed image digest. Re-render and redeploy **both** jobs because
   ARM reads the stopped Function settings at deployment. Run once in manual
   mode, verify below, then restore scheduled mode. Check the next daily
   platform (16:30 UTC) and workload (17:00 UTC) results. If rollback is
   needed, restore the prior settings, alert and job digest together, review
   removal of the new grants and record the coverage gap.

## Change Entra registration coverage after handoff

The platform job selects registrations by display-name prefix. A settings file
can be written even when an expected registration is missing. Check every
expected plan and apply subject against its approved application and principal.
Retain the existing filters. Check the incremental matches in Graph before the
release, including names that start with the full proposed display name.
Stop on any extra or missing match.

1. Confirm explicit approval, the release window, stopped Function, idle jobs,
   rollback settings, existing image digest and the four inventory values above.
   The operator owns the settings update. Keep Terraform site write and settings
   list permissions disabled. Never use a cached site body for a settings update.
2. Preserve unrelated live settings. Update only `EXPORT_APP_NAME_PREFIX` using
   the approved operator path. Read the exact value back and compare the full
   settings privately, including all four inventory hashes. Ensure the Function
   stays stopped. On mismatch, stop and restore the prior reviewed configuration.
3. Set `export_app_name_prefixes` to the matching ordered list. Set sensitive
   `verified_export_prefix_sha256` to the lowercase SHA-256 digest of the exact
   live UTF-8 comma-separated value, without a trailing newline. This supplements
   the four inventory hashes. Never generate a receipt from the proposed list.
   An unchanged filter with no prior prefix receipt remains compatible.
4. Require a fresh zero-change plan, then use the operator release above for
   both jobs. Verify actual filters, independent export contents and full state
   coverage after release. On rollback restore the previous settings, inputs,
   receipts and job configuration, then verify the plan and scheduled backups.
   Preserve old artifacts. A receipt records one verification, so recheck
   current values and matching registrations before each release.

## Verification and first state

Run this read-only query in Log Analytics after ingestion. Replace the
account and IDs privately. It matches the latest marker to a state upload
from the same invocation. Missing rows on the storage side remain visible.

```kusto
let Expected = datatable(Workspace:string, WorkspaceId:string) [
    "cloudflare-credentials", "ws-ExampleOne",
    "github-admin", "ws-ExampleTwo"
];
let Writes = StorageBlobLogs
| where TimeGenerated > ago(26h) and AccountName == "replaceaccount"
| where OperationName == "PutBlob" and toint(StatusCode) == 201
| project TimeGenerated, Path = tostring(split(Uri, "?")[0]);
let Results = Writes
| parse Path with * "/tfstate-backups/workspace-runs/platform-administration/" Workspace "/" WorkspaceId "/" Outcome "/" Stamp ".json"
| where isnotempty(Stamp)
| summarize arg_max(TimeGenerated, Outcome, Stamp) by Workspace, WorkspaceId;
let Copies = Writes
| parse Path with * "/tfstate-backups/platform-administration/" Workspace "/" WorkspaceId "/" Stamp "-sv-" Version ".tfstate"
| where isnotempty(Version)
| distinct Workspace, WorkspaceId, Stamp, Version;
Expected
| join kind=leftouter Results on Workspace, WorkspaceId
| join kind=leftouter Copies on Workspace, WorkspaceId, Stamp
| project Workspace, TimeGenerated, Outcome, Version,
    MatchedCopy = Outcome == "copied" and isnotempty(Version)
```

Require a matched copy with the expected HCP version for every initialised
workspace. Verify serial, lineage and SHA-256 using the
[recovery runbook](state-backup-runbook.md). Check both completion records,
settings exports, existing inventory and alerts. Upload logs alone cannot
prove recoverability.

Only an explicitly uninitialised `github-admin` may show
`awaiting-first-state`. This is an observation with no recoverable blob.
When the first state appears, the job fails that entry until an owner pins
the verified lineage. Repeat steps 3–4 immediately after the first apply.
Confirm the observation exception disappears from the alert and a real copy
passes verification. Missing visibility or a 404 cannot qualify as empty.
