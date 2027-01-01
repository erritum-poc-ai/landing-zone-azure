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

Use cumulative sets. Start with `["blob"]`, then add `job`, `vault`,
`packages`, `coordination` and finally `activity`, one at a time.
Keep every approved key when adding the next one. Review a fresh plan
requiring one new setting and zero other changes. Check the exact parent,
logs, metrics and destination. A combined inventory preview is for review only.

After each approved change, persist the set, verify both settings and
require a zero-change plan. Compare complete event windows, duplicate
counts, late arrivals and billable bytes. Use request IDs for storage,
execution identifiers for jobs, operation and correlation IDs for vault
events and event IDs for Activity Log. Check freshness on both streams
through a scheduled backup cycle. Keep all evidence private and aggregate.

If verification fails, pause. Confirm original delivery before requesting
rollback. Remove only the affected key from the proposed set and check
that the plan deletes exactly the new setting. Require approval, then
verify original delivery and a clean default plan again.
