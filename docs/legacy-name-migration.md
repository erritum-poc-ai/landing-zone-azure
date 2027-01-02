# Retire legacy landing zone names safely

## Migration status · 2 January 2027

**71 of 122 checks verified.** Checks differ in risk and effort. Keep the project
switch on hold until the owner joins and the required evidence is complete.

| Area | Verified | Open |
| --- | ---: | ---: |
| 1. Baseline | 4 | 2 |
| 2. Repository and smoke | 10 | 3 |
| 3A. Project and identity | 10 | 13 |
| 3B. Labels and budgets | 11 | 2 |
| 3C. Monitoring | 23 | 16 |
| 3D. Recovery | 7 | 5 |
| 3E. Governance | 5 | 5 |
| 4. Retirement | 1 | 5 |
| **Total** | **71** | **51** |

Each tick records one observed result for this deployment. An open box
needs evidence or a decision. Recheck time-sensitive results before acting.
For another deployment, clear all boxes. The letter and number headings
preserve the private journal references. Record exceptions there.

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

- [x] Scan tracked content and paths across the connected repositories.
- [x] Classify active routing dependencies separately from labels, historical mappings and archived material.
- [x] Verify the affected workspaces use manual apply and check lock status at inventory time.
- [x] Reconcile visible shared and backup resources across the available inventory views.
- [ ] Complete the private object inventory below, including restricted scopes and service-managed children.
- [ ] Recheck rollback access, concurrency and fresh plans immediately before each live wave.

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

- [x] Verify the required input keys are present in the four platform roots.
- [x] Verify the [label cleanup](https://github.com/erritum-poc-ai/landing-zone-azure/pull/143) and clean platform plans.
- [x] Run formatting, root validation, mocked Terraform tests and Python regression suites.
- [x] Verify the independent repository wording changes on the merged default branches.
- [x] Recheck tracked paths and identify the remaining Terraform migration sources.
- [x] Check workspace inputs, visible variable sets and environment overrides for routing and retired label controls.
- [ ] Confirm effective input precedence and full destination IDs across all downstream callers.
- [ ] Prove equivalence for each affected revision and confirm unchanged routing through the next scheduled backup.
- [ ] Remove compatibility mappings only after all affected states and recovery paths are covered.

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

#### S1 · Retired workspace

- [x] Confirm the [retired root](../terraform/workload-smoke/README.md) has no state objects or outputs.
- [x] Verify activation is disabled and the plan is empty.

Stop if objects remain. Never apply a removal plan to achieve this check.

#### S2 · Authentication

- [x] Confirm `TFC_AZURE_PROVIDER_AUTH=false` on the retired workspace after adoption.
- [x] Verify the follow-up plan is empty and the workspace is outside the active trust roster.

Preserve masked inputs and backup history. Keep the standalone example separate.

## 3. Optional live changes

Approve the target inventory, overlap cost, observation period, recovery
time and acceptable data loss for each wave. Rehearse rollback first.
Skip a wave if continuity cannot be demonstrated. Never remove
`prevent_destroy` to force a rename. Terraform `moved` blocks track
address changes only. Keep existing and replacement objects at distinct
addresses during overlap and review retirement in a separate plan.

### A. HCP project, teams and Entra trust

#### A1 · Project inventory and preview

- [x] Map the visible workspaces to their projects and identify VCS connections.
- [x] Check direct project tags and confirm both configured team names in the preview.
- [x] Verify the rename preview preserves the project ID, grants, tags and workspace assignments.
- [ ] Reconcile both team IDs, memberships and effective grants with an organization administrator.
- [x] Compare visible project and team listings with the configured access mappings and record discrepancies.
- [ ] Reconcile variable sets, integrations and organization-wide name collisions with full visibility.
- [ ] Review a fresh actionable plan against the approved inventory during the attended window.

Follow [HCP administration](../terraform/hcp-admin/README.md#staging-a-name-change).
Keep map keys stable. Use only approved names and the exact verified
`rename_tags` map, even when empty. Reject replacements or access changes.

#### A2 · Trust overlap

- [x] Match current and proposed subjects by workspace and phase in the operator inventory.
- [x] Verify distinct plan and apply identities across the active roster.
- [ ] Reconfirm issuer, audience and exact subjects against [bootstrap](bootstrap.md) before switching.
- [ ] Verify effective permissions and other project-scoped integrations. Never give plan identities apply rights.
- [x] Document the proposed trust overlap, rollback checkpoint and stop conditions.
- [ ] Record the agreed expiry and named rollback owner. Confirm reverse access before the switch.

Keep both sets of trusts available during the approved overlap. The proposed
window starts when the owner and operator confirm forward and reverse access.
Reserve the second half for rollback. At the midpoint, reverse if validation
cannot finish in time. At expiry, stop and escalate unresolved overlap.
Never delete a trust on a timer.

#### A3 · Backup readiness

- [x] Rehearse the forward and reverse project mapping offline with unchanged administration bindings.
- [x] Check the pinned job image, both schedules and the two Stock Compare export filters.
- [x] Verify the manual release produced completion and per-workspace markers.
- [ ] Reconcile the [operator inventory](platform-backups.md) with actual settings and alert filters.
- [ ] Verify stored exports include both Stock Compare phases.
- [ ] Prove the operator can release and reverse both jobs and preserve access to historical paths.

Compare `hcp_projects`, `expected_workspaces`, `platform_workspaces`,
`workspace_bindings` and `export_app_name_prefixes` with the
[backup configuration](../terraform/state-backup/README.md). Preserve IDs and
lineages. Hold the rename if the job or its deployment identity cannot operate across the switch.

#### A4 · Attended switch and verification

- [ ] Obtain separate approval and rename the project in place during the attended window.
- [ ] Reconcile project consumers and verify both authentication phases with reviewed runs.
- [ ] Confirm team access, exports and fresh copies for every workspace.
- [ ] Obtain separate approval to remove old trusts after validation within the agreed window.

On failure restore the prior name on the same ID, bindings and trust.
Reconcile missed copies and recheck plans.

### B. Cost centres, labels and budget

#### B1 · Cost centres

- [x] Verify actual management and backup billing tags against the expected cost centre.
- [x] Confirm no repeat tag merge is needed for this deployment.

If tags still need migration elsewhere, follow the [backup tag procedure](backup-tag-migration.md)
before staging recovery or additional alerts. Require exactly 15 tag-only actions,
verify network and identity settings, persist the verified value and review
action-record cleanup separately. Do not replay it on an expanded inventory.

#### B2 · Label presence

- [x] Verify deployed environment labels separately from cost centres.
- [x] Confirm each owner tag is populated.

#### B2b · Exact label values

- [ ] Compare live labels with approved inputs, including a private comparison of masked owner values.
- [x] Verify no label merge actions remain in state and require a clean upgrade plan.
- [x] Confirm any one-time owner override is removed and `stage_platform_labels` is disabled.

Both platform roots default to `prod`. Set the environment explicitly elsewhere.
Review future tag changes separately, preserve unrelated tags and retain a rollback snapshot.

#### B3 · Budget coverage

- [x] Reconcile the replacement platform budget in state and confirm the original is absent.
- [x] Verify the monthly periods and all four enabled notification thresholds on both subscriptions.
- [x] Check recipient consistency within each budget and review current and forecast spend.
- [x] Match live subscription scopes, amounts and start dates to the corresponding Terraform budget plans.
- [x] Confirm intended recipients against the approved subscription budgets.
- [ ] Obtain evidence of genuine budget notification delivery and reconcile any duplicates.

An owner can confirm the configured recipients in the read-only JSON view.
Record the scope and confirmation time privately. A successful action group
test does not establish delivery of a budget threshold email.

For a new migration follow the [parallel budget procedure](../terraform/management/README.md).
Separate the original budget address move from phase 2 and require zero Azure actions.
Keep `parallel_monthly_budget` fixed after creation. Keep `retire_original_monthly_budget`
false until delivery is confirmed and a separate plan removes only the original.
If coverage differs retain the original and review removal of the copy. Do not replay completed moves.

### C. Monitoring and consumers

#### C1 · Parallel workspaces

- [x] Verify separate workload, protected and vault audit destinations in [parallel monitoring](../terraform/management/README.md#phase-3b-monitoring-preview).
- [x] Verify each staged workspace has its expected daily cap.

Keep `stage_parallel_monitoring` enabled after creation. Staging alone does not prove ingestion or delivery.

#### C2 · Stock Compare development logs

- [x] Verify the original and staged workload routes independently.
- [x] Compare console and system events over the same nonempty 24-hour UTC window.
- [x] Check attribution, duplicate counts, late arrivals and billable volume on both routes.

Follow the [mirror procedure](../terraform/management/README.md). Run
`infra/dev/review_monitor.py` with `REVIEW_STAGED_WORKLOAD` false, then true.
Set `VERIFY_INGESTION=true` and require single-workspace attribution for both
streams. On ambiguous results hold cutover and compare workspace-scoped
evidence before the [vault audit mirror](dev-vault-mirror.md).

#### C3 · Mirror parity

- [x] Compare shared Activity Log events in the common window.
- [x] Compare production Activity Log events independently.
- [x] Match backup Activity Log events, Blob writes and diagnostics across destinations.
- [x] Bound the historical Activity Log and storage metric differences by time and check for recurrence.
- [ ] Resolve or explicitly accept those differences before retiring the original history.
- [ ] Complete the [backup mirror sequence](backup-log-mirrors.md) for every remaining source.

When event IDs repeat, compare record counts on each route by ID, timestamp,
resource, operation, status and category. Preserve repeated rows for review.
Do not deduplicate before the comparison. Record when each route began
delivering and distinguish historical gaps from ongoing divergence.

Proceed one source at a time. Check ownership before adopting an existing Activity Log setting.

#### C4 · Scheduled job logging

- [x] Verify the [active job environment](backup-log-mirrors.md#container-apps-jobs) separately from the stopped rollback Function.
- [x] Confirm the diagnostic setting was adopted once and the follow-up plan was clean.
- [x] Match the first scheduled platform execution to both dedicated tables, completion and workspace markers.
- [x] Match the first scheduled workload execution to the same evidence independently.
- [ ] Reconcile the next scheduled platform execution after the release.
- [ ] Reconcile the next scheduled workload execution after the release.

Check each execution's timestamps, ingestion delay, errors, duplicates and billable volume.
Do not count a manual release as a daily cycle.

#### C5 · Freshness rules

- [x] Stage both replacement rules with `stage_protected_backup_alerts` and verify originals remain active.
- [x] Verify fresh writes and scoped reader grants.
- [x] Run both queries on both destinations with live data, one omission and all records omitted.
- [ ] Confirm each rule identity can execute its query and deliver a notification.
- [ ] Verify individual test delivery for each cap alert, including already active rules.
- [ ] Obtain separate approval for `enable_protected_backup_alerts` and verify both coverage levels after activation.

Revert activation to false if verification fails. Query simulations do not send alerts.

#### C6 · Access and event coverage

- [x] Verify dedicated console and system table delivery for workload and platform events.
- [x] Verify the action group test was received.
- [ ] Prove workload identities cannot query protected logs and intended readers can.
- [ ] Verify event coverage across workers, Stock Compare, subscription Activity Logs, storage and vault diagnostics.

Require delivery evidence before adding new rules to `active_parallel_cap_alerts`.
Use C5 for cap delivery tests. A denial for a review identity does not establish workload isolation.

#### C7 · Vault routing

- [x] Check the source diagnostic settings and confirm the original route remains in place.
- [x] Inspect the staged audit workspace and record the absence of audit events in the review window.
- [ ] Confirm operator source write and destination link permissions, isolation, quota and cap headroom.
- [ ] Review a one-setting plan and obtain approval before adding a supported parallel route.
- [ ] Match genuine vault events on both destinations and prove continuous collection.

If parallel routing is unsupported, rehearse a reversible switch first.
Retain the current route if a gap cannot be excluded.

#### C8 · Alert switch

- [x] Compare the replacement query rules' criteria and action groups with the originals.
- [ ] Require effective managed identity permissions and end-to-end delivery from C5 before switching.
- [ ] Verify the original rollback rule remains bound to its original workspace after the switch.

When an older alert still shows as fired, compare its rule ID and original
scope with the active rules. Check the evaluation window and the last action
time. Action history alone cannot prove that a recipient got an email.

#### C9 · History and rollback

- [x] Check workspace retention for the original platform and staged destinations.
- [x] Compare table retention and archive overrides with workspace defaults on original and staged destinations.
- [ ] Confirm legal holds and last required event dates with the data owners.
- [ ] Demonstrate both histories remain queryable through the required retention window.

On missing events, unexpected access or alert failure, restore the prior
diagnostic destinations and alert configuration. Do not assume logs move.

### D. Backup recovery and optional resource group replacement

#### D1 · Recovery evidence

- [x] Verify the first scheduled cycle across both trust scopes against state versions at capture.
- [x] Reconcile later state revisions separately from the recovery point.
- [x] Verify independent workspace IDs and lineages for the [isolated restore](state-backup-runbook.md).
- [x] Read back all required objects and validate every restored state with Terraform in isolation.
- [x] Verify removal of temporary reader access and the recovery subnet exception.
- [x] Confirm teardown of the temporary environment, including the attached disk.
- [x] Test the interval calculation at and beyond 24 hours with synthetic data.
- [ ] Reconcile delayed recovery charges against the approved limit.
- [ ] Verify a second consecutive scheduled cycle against all bound versions at capture.
- [ ] Check the settings and export contents for both scopes.
- [ ] Measure each scheduled copy interval against 24 hours independently of the 26-hour alert.
- [ ] Verify both alert delivery paths using the C5 evidence.

Record evidence even if the group stays in place.

#### Optional replacement only

The following procedure applies only to an approved replacement. The drill
above tested the existing backup path.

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

#### E1 · Governance and successor readiness

- [x] Verify [state address adoption](https://github.com/erritum-poc-ai/landing-zone-azure/pull/141) preserved Azure IDs and produced a clean follow-up.
- [x] Confirm [display-name updates](https://github.com/erritum-poc-ai/landing-zone-azure/pull/144) preserved placement and policy behavior.
- [x] Compare the policy maps used by the current and successor configurations.
- [x] Verify the successor's parent and prove it has no descendant groups or subscriptions.
- [ ] Compare effective policies, exemptions, exclusions, assignments, conditions and denies.
- [x] Model forward and reverse association handoffs offline, including refusal on conflicting parent evidence.
- [ ] Prove forward and reverse permissions and rehearse both directions in an isolated Azure sandbox.

Follow the [successor procedure](subscription-placement.md#successor-cutover-for-an-already-managed-subscription).
Access denied is inconclusive. Do not reuse the initial import.

For either direction, freeze changes and require one binding matching the
observed source. The operator moves one subscription only after approval.
Independently confirm the target parent before the reviewed state-only
handoff. Require one binding and a clean follow-up plan. If validation fails,
read the actual parent again and obtain approval for the inverse sequence.
Stop on missing, conflicting or duplicate bindings. Never replay a move blindly.

#### E2 · Placement

- [ ] Obtain approval for the exact placement change and its reversal.
- [ ] Verify the new direct parent and a clean governance plan before releasing dependent runs.
- [ ] Confirm every dependency and rollback obligation has cleared before retiring the old group or policies.

## 4. Sign-off for each live wave and final retirement

- [ ] Record the exact plan, commit, owner approval, change window, rollback owner and before/after IDs privately.
- [ ] Reconcile the evidence and retention dates. Reject unplanned replacements, permission expansion or monitoring gaps.
- [ ] Require a clean follow-up plan and service-owner acceptance for each wave before continuing.
- [x] Document the dependency order and rollback conditions for retirement.
- [ ] Verify every live consumer has switched and rollback windows and holds have expired.
- [ ] Obtain separate deletion approval after reviewing every child resource.

### Retirement dependencies

| Order | Release condition | Keep available for rollback |
| --- | --- | --- |
| 1. Identity | Both phases, team access, exports and copies work under the new name. | Original subjects, project ID and settings until separately reviewed removal. |
| 2. Monitoring | Consumers use verified destinations. Resolve gaps and prove isolation and alert delivery. | Original routes, rules and both histories through retention and holds. |
| 3. Backup | If replacing the group, prove the new path with two scheduled cycles and an isolated restore. | Previous scheduler disabled, immutable copies, keys and access. Never run both schedules. |
| 4. Placement | Demonstrate equivalent controls and verify the new parent, state and workload health. | Previous parent and policies until the reversal window closes. |
| 5. Compatibility | All active and restorable states can upgrade safely. | Address mappings until that evidence is complete. |

For each retained path, calculate a provisional review date from its latest
verified write plus the applicable retention period. Move the date forward
on every later write. Check longer holds and the last required event with
the data owner. A review date never authorizes deletion.

Inventory service-managed groups separately. Check both the group's
`managedBy` reference and the owning environment's infrastructure group.
Retire them through their owning service. Never independently rename or
delete a managed group to remove a historical identifier.

Keep historical state, audit records and immutable backups intact.
