# Stage protected backup diagnostics

The state-backup input `backup_log_mirrors` defaults to an empty set.
An entry creates a second diagnostic setting on the existing source.
The only destination is the staged protected workspace in the approved
platform subscription. The original settings, freshness rules, backup
job, schedules and storage stay in place.

Before any live change, verify the protected destination against the
management output and Azure. Confirm cap headroom, ingestion cost, access
isolation and a recent successful backup. Check each live source for a free
slot, the existing route and no duplicate name or destination. Verify the
apply identity has source write and destination link access. Obtain separate
approval for changes to permissions, backup or subscription logging.

The `job` key covers `FunctionAppLogs` from the rollback Function. A stopped
Function may have no new events. Verify the [scheduled jobs](#container-apps-jobs)
separately. Neither route proves that a state copy is recoverable.

Use cumulative sets. Start with `["blob"]`, then add `job`, `vault`,
`packages`, `coordination` and finally `activity`, one at a time.
Keep every approved key when adding the next one. Review a fresh plan
requiring one new setting and zero other changes. Check the exact parent,
logs, metrics and destination. A combined inventory preview is for review only.

After each approved change, persist the set, verify both settings and
require a zero-change plan. Compare complete event windows, duplicate
counts, late arrivals and billable bytes. Use request IDs for storage,
invocation IDs for the Function when active, correlation IDs for vault
events and event IDs for Activity Log. Check freshness on both streams
through a scheduled backup cycle. Keep all evidence private and aggregate.

If verification fails, pause. Confirm original delivery before requesting
rollback. Remove only the affected key from the proposed set and check
that the plan deletes exactly the new setting. Require approval, then
verify original delivery and a clean default plan again.

## Container Apps jobs

The [operator](../jobs/state-backup/CONTAINER.md) owns the environment and
both schedules. The [optional setting](../terraform/state-backup/environment_diagnostics.tf)
only routes console and system logs to dedicated tables in the staged
protected workspace. It defaults off. The job names and workspace names in
logs are restricted operational data.

1. Verify the exact environment in the backup group, its Azure Monitor mode
   and every attached workload. The setting covers the entire environment.
   Check the category list, available slots, existing destinations and setting
   names. Stop if a duplicate, unknown workload or conflicting owner exists.
2. Review logging for secrets, confirm protected access and retention, and
   estimate ingestion cost and daily cap headroom. Verify source write and
   destination link permissions. Stop if new rights are needed. Never retrieve
   workspace keys for a test.
3. Confirm the default plan is empty. Preview `enable_backup_environment_logs = true`
   with a run-only input. Expect exactly one create at
   `azapi_resource.backup_environment_logs[0]` on `cae-lz-backup-aue`.
   Reject changes to the environment, jobs, Function, existing routes,
   identities, alerts or outputs. Obtain approval for the exact actionable plan.
4. After an approved apply, persist the true value and verify a clean plan.
   Inspect the next platform and workload executions in Azure. Match execution
   names and timestamps against the dedicated console and system tables.
   Check ingestion delay, errors, unexpected duplicates and billable bytes.
   Compare each result with the [backup evidence](state-backup-runbook.md).
   Retain only aggregate evidence privately. Leave the schedules untouched.
5. On disclosure, delivery or cost issues, preserve Blob monitoring and the
   Function settings. Review a rollback with the flag set to false. Require
   approval for removal of only the new setting, persist false after removal
   and verify both schedules and the default plan again. Retain existing logs
   through their retention and hold periods.

### Adopt an operator-created environment setting

If Azure denies the linked workspace operation, stop. Leave both inputs
false and confirm the original plan is clean. Do not grant Terraform
workspace key access. Follow the [one-shot operator prerequisites](../terraform/state-backup/README.md)
and complete the environment, isolation, access and cost checks above.

1. With separate operator authorization, create only
   `diag-recovery-environment-to-protected` on `cae-lz-backup-aue`.
   Use the approved protected workspace, resource-specific tables and only
   `ContainerAppConsoleLogs` and `ContainerAppSystemLogs`. Do not retrieve keys.
   Verify the Azure resource ID, destination, categories, metrics and table
   mode independently. Remove temporary access and complete the denial,
   rotation and delivery checks in the prerequisites.
2. In a manual plan set both `enable_backup_environment_logs` and
   `adopt_backup_environment_logs` to true as run-only inputs. Require one
   import at `azapi_resource.backup_environment_logs[0]` and zero creates,
   updates, replacements, deletions or output changes. Stop on any difference,
   including an update during import. Reconcile with the operator first.
3. If Azure reports a null table selector and disabled AllMetrics, preview
   with `use_backup_environment_service_defaults = true` as a third run-only
   input. A null selector alone cannot establish table routing. Require
   independent evidence from both dedicated tables for the scheduled jobs
   in the protected workspace before accepting this representation. Never
   use this option for new settings. Keep the same import-only gate.
4. Obtain approval for the exact import plan. After successful adoption,
   persist `enable_backup_environment_logs = true` and the verified service
   defaults input if used. Leave adoption false. Reset the service defaults
   input alongside enablement for any separately approved rollback. Verify a clean plan and complete the scheduled execution checks
   above. If import fails, inspect both state and Azure before retrying.
   Do not remove the live setting to retry an import.
