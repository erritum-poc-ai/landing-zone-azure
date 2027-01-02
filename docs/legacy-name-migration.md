# Retire legacy landing zone names safely

## Migration status · 2 January 2027

Six checks are complete across sections 2 and 3. The remaining boxes include
work in progress. A checked box records a verified step for this deployment.
When using this runbook elsewhere, start with all boxes clear.

| Area | Verified | Still open |
| --- | --- | --- |
| Repository and governance | [State address moves](https://github.com/erritum-poc-ai/landing-zone-azure/pull/141), [tag migration cleanup](https://github.com/erritum-poc-ai/landing-zone-azure/pull/143) and [display names](https://github.com/erritum-poc-ai/landing-zone-azure/pull/144) | Keep migration mappings until older states and recovery paths are covered. Verify controls before changing placement. |
| Project and identity | Same-ID rename preview and offline rollback rehearsal | Complete access and recovery checks before the live switch. |
| Monitoring | Separate destinations and a full day of matching development events | Verify vault routing, access boundaries and alert delivery. |
| Recovery | First scheduled cycle and an isolated state restore | Verify a second consecutive scheduled cycle, copy intervals and corrected exports. |

## How to use this checklist

Use **Azure platform** for new work. The owner can stop after phase 2 and
keep deployed names, Terraform addresses and history. Phase 3 covers optional
live changes. Skip a wave when the owner accepts the current identifiers.
Record the reason, dependencies and next review date privately.

Follow [ADR-0007](adr/0007-azure-platform-naming.md) and the
[HCP review procedure](platform-operations.md#review-and-apply). Copy the
checklist into the private operations journal. Mark each item verified,
blocked or retained with evidence, UTC time and owner. Reconcile what is
already live before enabling any switch. Never repeat a one-time action
based on a default value in Git. Keep auto-apply off. A merge does not
authorize an apply, rename, access change, move or deletion.

| Order | Lead | Evidence needed to continue |
| --- | --- | --- |
| 1. Baseline | Platform owner | Inventory, clean plans, recovery drill and rollback access |
| 2. Repository and smoke | Workspace administrator | Stable IDs and destinations, retired workspace empty |
| 3A. HCP and Entra | Identity administrator | Unchanged grants, working phase identities and backup coverage |
| 3B. Costs | Billing owner | Verified tags and replacement budget delivery |
| 3C. Monitoring | Operations and workload owners | Parallel ingestion, isolated access and working alerts |
| 3D. Recovery | Backup operator | Two successful daily cycles and isolated restore before switching recovery |
| 3E. Placement | Governance owner | Equivalent inheritance, reversible placement and reconciled state |
| 4. Retirement | Platform owner | Expired holds and rollback windows, separate deletion approval |

## 1. Establish a baseline

Scan tracked content and paths for the exact initial management group ID
from the private inventory. Check exit codes. A Git error is inconclusive.
Review remaining generic terms separately, including state addresses,
historical documentation, display labels and validation rules. Never use
a global replacement.

```bash
: "${LEGACY_GROUP_ID:?Set the verified initial management group ID}"
git grep -ilF -- "$LEGACY_GROUP_ID"
git ls-files | grep -iF -- "$LEGACY_GROUP_ID"
```

| Owner and scope | Dependencies to capture privately |
| --- | --- |
| Governance · [main.tf](../terraform/governance/main.tf) | Initial group ID, parent, subscription placement, policy definitions and assignments, exemptions, inherited RBAC, conditions and deny assignments |
| Management · [main.tf](../terraform/management/main.tf) | Resource group, workload and platform Log Analytics workspaces, monthly budget, child resources, action groups, diagnostic sources, cap alerts, query consumers and role scopes |
| Backup · [main.tf](../terraform/state-backup/main.tf) and [legacy alert](../terraform/state-backup/legacy_alert.tf) | Backup group, protected platform destination, retained workload alert scope, platform alert import ID, identity and adoption status, storage, vault, network and scheduler dependencies |
| Workloads · [smoke](../terraform/workload-smoke/main.tf) and [baseline](../terraform/workload-baseline/main.tf) | Retired workspace and backup history, allowed workload destination, protected destination exclusion, module versions and callers |
| CI and workload owners | Affected roots’ mocked tests, both security workflows, generated plans, external checks and private HCP variables |

1. Record the owner, deployed commit, Terraform/provider versions, workspace
   ID, state serial and lineage, Terraform address, ARM ID, consumers and
   recovery path for each object in the private operations journal. Check
   Azure against applied HCP outputs and state. Resolve discrepancies first.
2. Check [Stock Compare's destination selector](https://github.com/erritum-poc-ai/stock-compare/blob/main/infra/dev/review_destination.py)
   and both review scripts against the deployed revision. Check references
   in ABS Explorer staging, Pucca Avatar Studio dev and Sunset Run dev.
   Distinguish descriptions from active routing, alert and query consumers.
3. Isolate the earlier project naming changes. Compare deployed HCP projects,
   workspace inventories, bindings, Entra export prefixes and cost-centre tags
   with the [backup settings](../terraform/state-backup/README.md). Pin the
   deployed values before planning if defaults differ. Preserve OIDC subjects,
   backup paths and scheduler settings. Resolve any drift separately.
4. Require a fresh no-change plan at the deployed revision for every affected
   workspace, manual apply, a recent verified backup and a successful
   [isolated restore drill](state-backup-runbook.md). Capture normal ingestion,
   alert health and backup freshness. Pause concurrent changes during each
   cutover. Leave backups and monitoring running.

## 2. Remove repository literals with zero resource changes

The roots already accept explicit names. Verify the deployed revision and
variable-set precedence in each workspace before adopting new code. Keep
the previous revision available through verification.

### Required HCP Terraform inputs

| Root | Values to preserve |
| --- | --- |
| Governance | `initial_management_group_id` is the short group ID. Keep the deployed display name and policy labels unchanged. |
| Management | `management_resource_group_name`, `workload_workspace_name`, `platform_workspace_name`, `monthly_budget_name` and the existing `cost_centre_tag` |
| State backup | `backup_resource_group_name`, `approved_log_workspace_ids`, the existing `log_analytics_workspace_id`, `hcp_projects`, `cost_centre_tag` and the [backup inventory settings](../terraform/state-backup/README.md) |
| Workload smoke | `workload_resource_group_name`, `approved_log_workspace_ids` and the existing `log_analytics_workspace_id`. Keep the workspace retired. |
| Workload baseline | Callers that provide a diagnostic destination must also supply the [approved workspace IDs](../terraform/workload-baseline/README.md). Update callers before changing their module pin. |

Set `approved_log_workspace_ids` as a sensitive HCL object. Use the full
management output `workload_log_analytics_workspace_id` for `workload` and
`platform_log_analytics_workspace_id` for `platform`. Only the platform team
should control these values. Never build the approved pair from a requested
destination. The original workload ID also scopes the retained backup rule.

### Rollout checks

1. **Verify inputs.** Match the effective inputs above to phase 1. Keep
   resource labels, map keys, parent IDs, provider versions and outputs
   stable. Never derive deployed names from mutable tags.
2. **Protect log routing.** Obtain both full workspace ARM IDs from the applied
   management outputs. Supply them as independently controlled platform
   configuration. Require distinct IDs and valid ARM paths. Compare IDs
   case-insensitively while preserving the original configured spelling.
   Backup must match the approved platform destination, smoke the workload
   destination. Baseline workers must reject protected destinations even
   when the caller controls the requested ID. Keep optional logging for
   other archetypes. Update module callers before requiring new inputs.
   Do not let a workload override the trusted list.
3. **Preserve alert identity.** Verify the retained backup rule still uses
   the exact original workload workspace ID for rollback. Construct the
   existing import ID from the verified backup group name, keeping the API
   version and import condition. Compare the full ID with state and Azure.
   Never import an already managed object at a second address. Keep the
   retained rule's enabled state unchanged.
4. **Check fixtures.** Verify all affected mocked suites and
   both security workflows use consistent synthetic names and distinct IDs.
   Test swapped destinations, mixed case, wrong subscription or group,
   missing required inputs, disabled smoke, retained alert scope and exact
   adoption ID. Run the scan again.
5. **Prove equivalence.** Run [Terraform CI](../.github/workflows/terraform-ci.yml)
   and both security workflows. Review fresh HCP plans for the exact candidate
   commit across all affected workspaces, including downstream callers.
   Require **0 add, 0 change, 0 destroy**, unchanged outputs, no pending
   imports, no state moves and no unknown destination IDs. Compare resolved
   scopes with the private inventory. A clean mock suite alone cannot prove
   equivalence.

**Stop and rollback** if a required value is unavailable, a check weakens,
or a plan differs. Discard affected pending runs and restore the previous revision. Keep
compatible overrides for existing variables. Remove only newly introduced
inputs once the previous revision is active, then re-plan. No resource apply is needed for
this phase. Verify zero tracked content and filename matches, unchanged
diagnostic routing and the next scheduled backup before closing it.

### Verify the retired smoke workspace

- [x] Follow the [retired root procedure](../terraform/workload-smoke/README.md).
  Require empty state and outputs, an empty plan and disabled activation.
  Stop if objects remain. Never apply a removal plan to achieve this check.
- [x] Verify `TFC_AZURE_PROVIDER_AUTH=false` only for this retired workspace
  after adoption. Preserve masked inputs and backup history, confirm the
  follow-up plan is empty and exclude it from new Entra trusts. Keep the
  standalone example separate.

## 3. Optional live changes

Approve the target inventory, overlap cost, observation period, recovery
time and acceptable data loss for each wave. Rehearse rollback first.
Skip a wave if continuity cannot be demonstrated. Never remove
`prevent_destroy` to force a rename. Terraform `moved` blocks track
address changes only. Keep existing and replacement objects at distinct
addresses during overlap and review retirement in a separate plan.

### A. HCP project, teams and Entra trust

- [ ] Inventory project and team IDs, direct tags, memberships, grants, VCS
  links, variable sets and workspaces. Check organization-wide name collisions.
  Follow [HCP administration](../terraform/hcp-admin/README.md#staging-a-name-change).
  Keep map keys stable. Set only approved names and the exact verified
  `rename_tags` map for a project, including an empty map only if confirmed.
  Reject replacement, access, tag or workspace assignment changes.
- [ ] Prepare a bounded trust overlap with an expiry and rollback owner.
  For each active Azure workspace verify issuer, audience, exact old and new
  subjects and distinct plan/apply identities against [bootstrap](bootstrap.md).
  Check other project-scoped integrations too. Stage new trusts before the
  project switch. Never give the plan principal apply permissions.
- [ ] Coordinate the name change with [backup configuration](../terraform/state-backup/README.md).
  Reconcile `hcp_projects`, `expected_workspaces`, `platform_workspaces`,
  `workspace_bindings` and `export_app_name_prefixes`. Preserve workspace
  IDs, lineages, administration bindings and access to historical paths.
  Recheck the [operator-managed inventory](platform-backups.md), job image,
  alert filters and both schedules. Hold the rename if the backup job or
  its deployment identity cannot function across the switch.
- [ ] After the separately approved change, verify both identity phases with
  reviewed runs, team access, exports and fresh copies for every workspace.
  Keep old trust until validation, then remove it under separate approval
  within the agreed window. On failure restore the prior name on the same
  ID, bindings and trust, then reconcile missed copies and recheck plans.

### B. Cost centres, labels and budget

- [x] Check actual billing tags before proposing any merge. If still needed,
  follow the [backup tag procedure](backup-tag-migration.md) before staging
  recovery or additional alerts. Require exactly 15 tag-only actions, verify
  network and identity settings, persist the verified value and review
  action-record cleanup separately. Do not replay it on an expanded inventory.
- [x] Review environment and owner labels separately from cost centres.
  Check the deployed environment and confirm that each owner tag is populated.
- [ ] Compare the live tags with the approved environment and owner inputs.
  Verify masked owner values privately before signing off on the comparison.
  Both platform roots default to `prod`. Set the environment explicitly for
  other deployments. Before upgrading, confirm no label merge actions remain
  in state and require a clean plan. Remove any one-time owner override and
  leave `stage_platform_labels` disabled. Review future tag changes separately,
  preserve unrelated tags and retain a rollback snapshot of affected scopes.
- [ ] Follow the [parallel budget procedure](../terraform/management/README.md).
  Separate the original budget's address move from phase 2. Verify zero Azure
  actions for that move. Keep `parallel_monthly_budget` fixed once created.
  Check subscription, amount, period, recipients and all four notifications.
  Coordinate duplicates. Keep `retire_original_monthly_budget` false until
  delivery is confirmed and a separate plan removes only the original.
  If coverage differs retain the original and review removal of the copy.

### C. Monitoring and consumers

- [x] Reconcile or stage the [parallel monitoring resources](../terraform/management/README.md#phase-3b-monitoring-preview).
  Keep `stage_parallel_monitoring` enabled after creation. Verify the
  workload, protected and vault audit destinations separately. Staging alone
  does not establish vault ingestion or alert delivery.
- [x] Follow the [Stock Compare dev mirror procedure](../terraform/management/README.md).
  Check configuration with `infra/dev/review_monitor.py` once for each
  `REVIEW_STAGED_WORKLOAD` value (`false`, then `true`). For ingestion set
  `VERIFY_INGESTION=true` and require single-workspace attribution for both
  streams. On ambiguous results hold cutover and compare workspace-scoped
  evidence. Check the same nonempty UTC window, event parity, late arrivals,
  duplicate counts and cost before the [vault audit mirror](dev-vault-mirror.md).
- [ ] Follow the [backup mirror sequence](backup-log-mirrors.md) one source
  at a time. Check ownership before adopting an existing Activity Log setting.
  Review shared and production Activity Logs independently.
- [ ] Verify the [active job environment](backup-log-mirrors.md#container-apps-jobs)
  separately from the rollback Function. Reconcile each scheduled execution
  with its own logs, completion marker and per-workspace results.
- [ ] Stage both freshness rules with `stage_protected_backup_alerts`. Keep
  originals active. Verify the Blob mirror, fresh writes, scoped readers,
  query rights and notification delivery before separately approving
  `enable_protected_backup_alerts`. Check aggregate and per-workspace coverage.
  Revert activation to false if verification fails. Test staged cap alerts
  individually before adding them to `active_parallel_cap_alerts`.
- [ ] Test workload and platform events, dedicated tables, cap alerts, query
  access and denial of workload access to protected logs. Check subscription
  Activity Logs, workers, Stock Compare, storage and vault diagnostics.
- [ ] Use parallel diagnostic settings only where supported and within quotas.
  Otherwise rehearse a reversible switch and prove continuous collection
  before proceeding. If a gap cannot be excluded, retain the current route.
- [ ] Build replacement scheduled query rules for new scopes. Confirm managed
  identity permissions, action groups and delivery before switching alerts.
  Keep the original rollback rule bound to its original workspace.
- [ ] On missing events, unexpected access or alert failure, restore the prior
  diagnostic destinations and alert configuration. Keep both histories
  queryable through retention and any legal hold. Do not assume logs move.

### D. Backup recovery and optional resource group replacement

- [ ] Verify two consecutive successful daily cycles across both trust scopes,
  fresh copies against each bound state version, exports, both alert paths
  and an [isolated restore](state-backup-runbook.md). Check the 24-hour
  recovery objective independently of the 26-hour alert. Record evidence
  even if the group stays in place.

Treat the backup group as a separate recovery project. Prefer retaining it
if the only benefit is cosmetic. Validate each service's move support and
dependencies. For a replacement, provision protected storage, vault, network,
identity, job and alerts in parallel with the new scheduler disabled.
Verify firewall rules, private access, credentials, role scopes, package
integrity and locked retention before testing an isolated restore.

Follow the [job cutover procedure](../jobs/state-backup/CONTAINER.md). Stop
the old scheduler and confirm no active run before enabling the new one.
Never run both. Require two consecutive successful daily cycles, both trust
scopes, a fresh copied result for every bound workspace, verified exports,
healthy aggregate and per-workspace alerts and a restore from the new path.
On failure stop the new scheduler, verify it is idle, resume the previous
one and reconcile missed copies before the 26-hour alert threshold.
Preserve old immutable blobs, keys and access for at least the locked
90-day period measured from the last protected write and any longer holds.

### E. Governance and subscription placement

Handle last because inherited permissions affect every other wave.
Assess the [placement rules](adr/0008-subscription-and-resource-group-placement.md)
and keep the current group if replacement has no operational benefit.

- [ ] Follow the [successor procedure](subscription-placement.md#successor-cutover-for-an-already-managed-subscription).
  Require an empty successor, equivalent controls, no unexpected inherited
  access and proven reverse permissions. Do not reuse the initial import.
- [ ] Verify the new parent and a clean governance plan before releasing
  dependent runs. Keep the old group and policies until every dependency
  and rollback obligation has cleared.

## 4. Sign-off for each live wave and final retirement

Record the exact plan, commit, owner approval, change window, rollback owner,
before/after IDs, evidence and outstanding retention dates privately. Reject
unplanned replacements, permission expansion or monitoring gaps. Require a
clean follow-up plan and service-owner acceptance before continuing. Retire
old resources only after rollback windows and holds expire, all consumers
have switched and a separate deletion review confirms the full child list.
Keep historical state, audit records and immutable backups intact.
