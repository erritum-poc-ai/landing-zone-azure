# Azure platform operations runbook

Concise day-two procedures for the `erritum-poc-ai` Azure landing zone
(originally bootstrapped as a pilot; tracking
[#1](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1)). As of
2026-12-25, the landing zone is retained long-term and is **not** scheduled for
retirement; `azure-pilot` stays in use as the internal HCP project name, Entra
app prefix, and backup path. Existing procedures are linked rather than
duplicated:

- Initial workspace and Entra OIDC setup: [pilot-bootstrap.md](pilot-bootstrap.md)
- Management group placement: [pilot-subscription-placement.md](pilot-subscription-placement.md)
- State backup recovery and restore drill: [state-backup-runbook.md](state-backup-runbook.md)
- Foundation design and ADRs: [pilot-foundation-design.md](pilot-foundation-design.md), [adr/](adr/)
- Incident-derived permission checks and their limits: [permission-regressions.md](permission-regressions.md)

## Subscription onboarding

1. Confirm the subscription is active, approved by the owner, and recorded in
   the private operations journal (never commit tenant or subscription IDs to
   this repository).
2. Apply [ADR-0008](adr/0008-subscription-and-resource-group-placement.md).
   Use `lz-platform` for platform services and review the appropriate workload
   branch under `lz-landing-zones` based on isolation and classification.
   Retain existing pilot placements until a separate move is approved.
3. Follow [pilot-subscription-placement.md](pilot-subscription-placement.md) to
   place it via `terraform/governance/` with a reviewed PR, temporary
   least-privilege placement grants, and owner-confirmed HCP apply.
4. Route Activity Logs to the protected platform Log Analytics workspace
   (`log-lz-pilot-platform-aue`), keep workload diagnostics in a separately
   capped workload workspace, and configure a monthly budget alert (alerts do
   not stop spend).
5. Create phase-specific Entra OIDC `plan` and `apply` identities bound to the
   target HCP workspace, keeping `auto-apply` off.
6. Remove any temporary bootstrap or placement grants immediately after
   verification and update the private operations journal.

## Subscription offboarding

1. Record the offboarding plan in the private operations journal before making
   changes.
2. Run the read-only pre-offboarding check against the workload workspace:
   ```console
   python scripts/offboard_preflight.py --organization <org> --workspace <workspace> --token-file <private-token-file>
   ```
   Confirm the workspace is unlocked, `auto-apply` is off, no active or errored
   run is present, and review the managed resource count.
3. Confirm no required platform resources, active backup containers, or
   long-lived audit dependencies remain in the subscription.
4. Decommission workload resources through a reviewed Terraform plan (never a
   blanket `terraform destroy` on shared platform roots).
5. Review retained logs and immutability locks (for example, the backup storage
   account's locked 90-day policy cannot be shortened or removed until versions
   expire).
6. Remove workspace-scoped Entra OIDC identities, custom roles, and role
   assignments that are no longer used.
7. Only after reviewing inherited policies and RBAC, move the subscription out
   of its management group via a reviewed `terraform/governance/` PR and update
   the private operations journal.

## Retire the entire pilot

**Status (2026-12-25): Inactive / contingency reference only.** Platform
retirement was cancelled so the Azure landing zone can be kept long-term. Do not
execute this procedure unless the owner explicitly decides to retire the
platform again.

Use this procedure if retiring the platform as well as its workloads. A
subscription offboarding procedure alone does not cover shared backup and audit
dependencies. Keep the private operations journal current; this runbook does
not authorize an apply, data deletion, or subscription cancellation.

1. **Inventory and scope.** Reconcile live Azure resources, management-group
   placements, policy and RBAC assignments, HCP workspace state and VCS links,
   scheduled jobs, monitoring, and retained data. A retired registry entry or
   an absent workspace does not prove that live resources were removed. Record
   ownership and shared dependencies before proposing a teardown.
2. **Preserve workloads that are not Azure-hosted.** Do not delete their live
   resources, HCP workspaces, or current state as part of Azure retirement. If
   their HCP project is also being retired, move the existing workspace before
   retiring the old project; verify state continuity, VCS triggers, team access,
   backup coverage, and that auto-apply is still off. Do not re-import resources.
3. **Cut over the independent state backup.** Keep the Azure job, storage, its
   identity, and protected platform Log Analytics and alerting in service until
   the replacement has captured all retained workspaces, including non-Azure ones.
   Verify encrypted and independently access-controlled retention, writer
   isolation, daily coverage, failure/missed-run notifications, and a
   non-destructive restore within the recovery targets. Run both backups until
   these checks pass. Export the final Azure state and required audit evidence
   before dismantling the associated identities or log sinks.
4. **Retire in dependency order.** Offboard Azure-only workloads and smoke
   resources first. After backup cutover, stop the old backup writer and retire
   its compute and alerting only when no longer needed. Preserve access to
   retained logs and immutable backups. Review changes to management groups,
   policy inheritance, role assignments, and Entra trust before removing them;
   preserve whatever the retained archive still needs. Use a separate reviewed
   PR and exact, owner-confirmed HCP plan for each live change. Never apply a
   blanket destroy to a shared root.
5. **Close out only after verification.** Confirm which backup versions are
   still protected and when they can be removed. Do not shorten the locked
   90-day retention or cancel the subscription holding the archive during that
   period. Verify application reachability, replacement backup coverage, access
   cleanup, and remaining charges. Retire Azure-only HCP workspaces and archive
   Git only after preserving the required recovery evidence. Subscription
   cancellation is a separate owner decision.

## Read-only HCP run triage

Use `scripts/hcp_run_triage.py` with an existing read-only HCP token file to
check one workspace (`--workspace`) or auto-discover every visible workspace in
an HCP project (`--project`) without queuing or modifying runs:

```console
python scripts/hcp_run_triage.py --organization <org> --project <project> --token-file <private-token-file>
```

The script reports the lock, auto-apply setting, current run status, and, when
available, the plan's add/change/destroy summary. It never prints workspace,
run or plan identifiers, tokens, state, raw plans, or signed URLs. Exit code
`0` means no lock, enabled auto-apply, or errored/overridden current run was
observed; `1` signals one of those conditions; and `2` means the check could not
complete reliably. Even a `0` is **not** evidence that a plan is safe, that a
backup succeeded, or that all HCP runs are visible. Counts for a discarded or
applied run describe that historical run, not a new plan. Review the exact
full plan privately before any owner-confirmed apply.

The check uses only GET requests and a locally supplied token. It does not
install a schedule or place credentials in GitHub Actions. If integrating it
into monitoring, use an approved private runner and least-privilege read-only
token, treat unknowns as alerts, and handle stale or missing checks. Do not
use this script to auto-confirm or automatically discard runs. Pending HCP runs
can hold a workspace lock and interfere with state backups; investigate and
resolve them before the backup window through the approved process.

## Drift detection and remediation

1. **Git and static checks:** Scheduled CI validates formatting, mocked
   Terraform tests, lint, and static security scans. Scheduled failures open a
   generic issue for review.
2. **HCP Terraform plans:** Exclude the API-only hcp-admin root. A merge for a VCS-connected target triggers a plan
   automatically (`auto-apply` stays off). Review the plan directly in HCP
   Terraform (never paste raw plan output into public issues or PRs).
3. **Resolving drift:**
   - Prefer updating the Terraform configuration through a reviewed PR when
     Azure normalizes a field (for example, casing or default log categories)
     so subsequent plans report no changes.
   - If live state drifted unintentionally, revert it through a reviewed HCP
     plan after confirming the cause in Activity Logs / CloudTrail-equivalent
     audit logs and recording any manual action in the private operations
     journal.
4. **State backup checks:** Verify the daily `state-backup` job writes both
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-platform.json` and
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z-workload.json`. The aggregate alert fires
   if either scope is incomplete; the separate workspace alert fires when any
   expected workspace lacks a successful result for 26 hours.

## Safe rollback

Rollback uses a **reviewed Terraform plan**, never a blanket
`terraform destroy`:

1. Revert the change in Git (for example, `git revert <commit>`), open a PR,
   and pass all CI checks.
2. Before reversing a **subscription move** or **policy assignment**, review:
   - **Inheritance:** which policies and role assignments will stop or start
     applying at the target scope.
   - **Remediation side effects:** whether any existing resources become
     non-compliant or need manual cleanup.
   - **Permissions:** whether temporary least-privilege grants are needed for
     the rollback and how they will be removed immediately after.
   - **Retained logs and locks:** diagnostic settings, soft delete, purge
     protection, and locked immutability policies remain subject to their
     retention rules.
3. Let the owner review and confirm the exact HCP rollback plan (`auto-apply`
   off).
4. Verify the outcome directly in Azure and update the private operations
   journal with UTC times, evidence links (Git PR/commit, HCP run ID, no
   secrets or state), and cleanup verification.

## Evidence hygiene

Public repository PRs and issues link only to non-sensitive references (PR
numbers, commit SHAs, HCP run IDs, and docs). Tenant/subscription IDs,
credentials, tokens, state contents, signed URLs, raw plan output, storage
account names, owner tag values, and operational inventory stay in HCP
Terraform or the private operations journal.

## Log isolation rollout

1. Keep Stock Compare in Container Apps `azure-monitor` mode without a workspace
   ID. Set `enable_stock_compare_dev_diagnostics = true` only in the platform
   management workspace, import the operator-created
   `diag-stock-dev-logs-to-workload-law`, and stop if the next plan proposes to
   create or replace it. Review the exact import command in
   [the management root README](../terraform/management/README.md).
2. Before either Stock Compare plan or apply, remove historical key-retrieval
   grants and run the `stock-compare-log-isolation` preflight. Require denied
   effective `sharedKeys/action` for both workload identities across shared,
   platform, backup and audit workspaces. Do not require metadata read denial.
   Only the platform management identity may have the reviewed source-write and
   destination-link permissions needed for this diagnostic setting.
3. Review the management plan for the exact managed-environment source,
   `log-lz-pilot-aue` destination, dedicated-table destination type, and only
   `ContainerAppConsoleLogs` plus `ContainerAppSystemLogs`. This application
   route is platform-owned but shares workload capacity; the separately gated
   `workload-smoke` and baseline routes remain distinct platform-controlled
   diagnostics on the same workspace.
4. Give each alert identity Log Analytics Reader on its own workspace. Check
   subscription activity and policy delivery on the protected platform
   workspace, and verify vault `AuditEvent` arrival on
   `log-lz-stock-audit-aue` if enabled. Set state-backup's private
   `log_analytics_workspace_id` from management's
   `platform_log_analytics_workspace_id`, then verify backup health and alert
   delivery after its separately approved apply.
5. After removing every historical workload assignment, regenerate both primary
   and secondary keys of `log-lz-pilot-aue` without listing them. Verify both
   previous keys are rejected and confirm platform-owned smoke, baseline and
   Stock Compare diagnostics still arrive. Keep import, preflight, rotation and
   delivery evidence in the private operations journal.
