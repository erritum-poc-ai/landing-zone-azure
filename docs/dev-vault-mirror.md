# Stock Compare dev vault audit mirror

The management input `mirror_stock_compare_dev_vault` defaults to false.
Keep the existing vault setting, staged monitoring and dev environment mirror.
The additional setting copies only AuditEvent to the staged audit workspace.
It does not activate alerts or redirect consumers.

## Before enabling

- Confirm the full dev environment observation window, event parity, cap headroom,
  incremental billable bytes and acceptable cost. Check late events and partial
  errors. Do not treat an empty time range as delivery evidence.
- Verify the existing vault setting and destination, an available setting slot,
  a unique name and a distinct destination. Verify access to write settings on
  this vault and link only the isolated audit destination. Stop if a grant is needed.
- Review a refreshed plan from main with a one-run true input. Require one
  creation, no other changes and no output changes. Recheck state and health
  before applying. Keep auto-apply off.

## Verify and reverse

Persist the true input after successful creation. Compare both destinations
by vault ID, operation, timestamp and correlation ID including multiplicities,
ingestion delay and billable bytes. Use aggregates only. Monitor cap and alert
health, run a zero-change plan and check the organization workspaces.
For rollback, verify original delivery first. Require approval of a plan that
removes only the new setting with the input false. After rollback persist false,
verify the original stream again and require a zero-change plan.
