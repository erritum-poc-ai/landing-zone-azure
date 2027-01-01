# Retire legacy landing zone names safely

**Scope.** The platform owner can stop after phase 2. At that point
the repository can be free of the old prefix while Azure resources keep
their existing names, IDs and history. The deployed names will still exist in
private configuration, Terraform state and Azure. Removing them from active
Azure resources requires separate decisions for each service in phase 3.

Follow [ADR-0007](adr/0007-azure-platform-naming.md) and the
[HCP review procedure](platform-operations.md#review-and-apply). This document
authorizes no live changes. The inventory below describes source code. Verify
actual deployments before scheduling work.

## 1. Establish a baseline

The pre-migration source review found 60 occurrences across 13 tracked files. Reproduce
the count from the repository root using the initial management group ID
from the approved inventory as `LEGACY_GROUP_ID`. Keep its value out of Git.

```bash
: "${LEGACY_GROUP_ID:?Set the verified initial management group ID}"
git grep -inF -- "$LEGACY_GROUP_ID"
git grep -ioF -- "$LEGACY_GROUP_ID" | wc -l
git ls-files | grep -iF -- "$LEGACY_GROUP_ID"
```

| Owner and scope | Dependencies to capture privately |
| --- | --- |
| Governance · [main.tf](../terraform/governance/main.tf) | Initial group ID, parent, subscription placement, policy definitions and assignments, exemptions, inherited RBAC, conditions and deny assignments |
| Management · [main.tf](../terraform/management/main.tf) | Resource group, workload and platform Log Analytics workspaces, monthly budget, child resources, action groups, diagnostic sources, cap alerts, query consumers and role scopes |
| Backup · [main.tf](../terraform/state-backup/main.tf) and [legacy alert](../terraform/state-backup/legacy_alert.tf) | Backup group, protected platform destination, retained workload alert scope, platform alert import ID, identity and adoption status, storage, vault, network and scheduler dependencies |
| Workloads · [smoke](../terraform/workload-smoke/main.tf) and [baseline](../terraform/workload-baseline/main.tf) | Smoke group and enabled state, allowed workload destination, protected destination exclusion, module versions and callers |
| CI and workload owners | Five roots' mocked tests, both security workflows, generated plans, external checks and private HCP variables |

1. Record the owner, deployed commit, Terraform/provider versions, workspace
   ID, state serial and lineage, Terraform address, ARM ID, consumers and
   recovery path for each object in the private operations journal. Check
   Azure against applied HCP outputs and state. Resolve discrepancies first.
2. Check Stock Compare's `infra/dev/review_ingestion.py` and
   `review_monitor.py` and their tests. Both scripts build the old destination
   ID. Record the separate description-only references in ABS Explorer staging,
   Pucca Avatar Studio dev and Sunset Run dev. Confirm other consumers with
   their owners before changing any ID.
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

Stage private inputs before deploying the corresponding code. Keep the
previous revision available through verification. For this rollout the four
roots share a coordinated change because the monitoring IDs must agree.

### Required HCP Terraform inputs

| Root | Values to preserve |
| --- | --- |
| Governance | `initial_management_group_id` is the short group ID. Keep the deployed display name and policy labels unchanged. |
| Management | `management_resource_group_name`, `workload_workspace_name`, `platform_workspace_name`, `monthly_budget_name` and the existing `cost_centre_tag` |
| State backup | `backup_resource_group_name`, `approved_log_workspace_ids`, the existing `log_analytics_workspace_id`, `hcp_projects`, `cost_centre_tag` and the [backup inventory settings](../terraform/state-backup/README.md) |
| Workload smoke | `workload_resource_group_name`, `approved_log_workspace_ids` and the existing `log_analytics_workspace_id`. Keep disabled environments disabled. |
| Workload baseline | Callers that provide a diagnostic destination must also supply the [approved workspace IDs](../terraform/workload-baseline/README.md). Update callers before changing their module pin. |

Set `approved_log_workspace_ids` as a sensitive HCL object. Use the full
management output `workload_log_analytics_workspace_id` for `workload` and
`platform_log_analytics_workspace_id` for `platform`. Only the platform team
should control these values. Never build the approved pair from a requested
destination. The original workload ID also scopes the retained backup rule.

### Rollout checks

1. **Introduce explicit inputs.** In governance, management, backup and smoke,
   add typed inputs for the exact existing group IDs or names, workspace names
   and budget name from phase 1. Keep existing values on the deployed revision while staging
   the required inputs. Populate each workspace with verified values through
   the approved private configuration process. Check variable-set precedence.
   Keep resource labels, map keys, parent IDs, provider versions and outputs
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
3. **Preserve alert identity.** Replace the backup rule's name substitution
   with the exact original workload workspace ID for rollback. Construct the
   existing import ID from the verified backup group name, keeping the API
   version and import condition. Compare the full ID with state and Azure.
   Never import an already managed object at a second address. Keep the
   retained rule's enabled state unchanged.
4. **Switch fixtures and remove defaults.** Give all five mocked suites and
   both security workflows consistent synthetic names and distinct IDs.
   Test swapped destinations, mixed case, wrong subscription or group,
   missing required inputs, disabled smoke, retained alert scope and exact
   adoption ID. Make deployed names required once all callers are ready.
   Remove literal defaults and obsolete examples. Run the scan again.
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

## 3. Optional retirement of live names

Start only if the owner requires new physical names. Approve the target
inventory, overlap cost, observation period, recovery time and acceptable
data loss for each wave. Rehearse rollback first. Skip a wave if continuity
cannot be demonstrated. Never remove `prevent_destroy` to force a rename.
Terraform `moved` blocks track address changes only. They cannot rename Azure
objects. Keep existing and replacement objects at distinct addresses during
overlap and review retirement in a separate plan.

### A. Smoke resources and budget

If smoke is disabled, keep it disabled. Otherwise verify that storage is
disposable and has no consumers before testing a separate group and uniquely
named account. Prove private access restrictions and workload log delivery.
Keep the original route available for rollback. For the monthly budget,
verify subscription scope, thresholds, period, recipients and forecast
notifications on a replacement before retiring the original. Coordinate
duplicate notifications. Revert to the original budget if coverage differs.

### B. Management and log routing

Create a new Azure resource group for management resources.
Inventory every child, including Stock Compare audit resources. Build separate
workload and protected workspaces with equivalent region, retention, caps,
RBAC and alerts. Update external review scripts to accept the explicitly
approved destinations for the transition. Verify each route separately.

- Test workload and platform events, dedicated tables, cap alerts, query
  access and denial of workload access to protected logs. Check subscription
  Activity Logs, smoke, workers, Stock Compare, storage and vault diagnostics.
- Use parallel diagnostic settings only where supported and within quotas.
  Otherwise rehearse a reversible switch and prove continuous collection
  before proceeding. If a gap cannot be excluded, retain the current route.
- Build replacement scheduled query rules for new scopes. Confirm managed
  identity permissions, action groups and delivery before switching alerts.
  Keep the original rollback rule bound to its original workspace.
- On missing events, unexpected access or alert failure, restore the prior
  diagnostic destinations and alert configuration. Keep both histories
  queryable through retention and any legal hold. Do not assume logs move.

### C. Backup resource group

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

### D. Governance and subscription placement

Handle last because inherited permissions affect every other wave. Assess
the existing non-production group against [placement rules](adr/0008-subscription-and-resource-group-placement.md).
Do not extend initial policies to unrelated subscriptions. If necessary,
create a dedicated successor under the same landing zones parent. Recreate
scoped definitions, assignments and exemptions with matching effects. Compare
effective access and policy at both scopes, including shared rules. Verify
the operator can reverse the move from either scope.

Follow the [placement runbook](subscription-placement.md) for one approved
subscription at a time. Reconcile Terraform ownership without deleting the
subscription. After propagation, verify ancestry, policy compliance, allowed
and denied operations, OIDC access, workloads, logs and backups. On unexpected
access or denial, return the subscription to the original parent, reconcile
state and repeat the checks. Retain the old group and policies until empty
and free of dependencies.

## Sign-off for each live wave

Record the exact plan, commit, owner approval, change window, rollback owner,
before/after IDs, evidence and outstanding retention dates privately. Reject
unplanned replacements, permission expansion or monitoring gaps. Require a
clean follow-up plan and service-owner acceptance before continuing. Retire
old resources only after rollback windows and holds expire, all consumers
have switched and a separate deletion review confirms the full child list.
Keep historical state, audit records and immutable backups intact.
