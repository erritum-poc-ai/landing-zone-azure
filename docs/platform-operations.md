# Azure platform review checklist

Use this checklist with the [CAF design areas](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-areas).
The table describes repository decisions. Record observations separately in
the private operations journal with UTC time, scope, reviewer, evidence and
any access limits. Assign a named reviewer for each relevant role at intake.
The platform owner (`@erritum`) is accountable for workspace changes, backups and monitoring. Workload owners verify their applications. See [Workspace handoff](#workspace-handoff).

| Design area | Review lead | Decision and source | What to verify and when |
| --- | --- | --- | --- |
| Billing and tenant | Billing owner | [Management](../terraform/management/) defines a monthly budget alert. | At intake and monthly, reconcile spend to the cost centre and confirm recipients. A budget alert cannot cap spend. |
| Identity and access | Identity administrator | [Bootstrap](pilot-bootstrap.md) separates plan and apply identities. | Before provisioning and after role changes, inspect both trust subjects, inherited grants and deny assignments. |
| Resource organization | Platform owner | [ADR-0008](adr/0008-subscription-and-resource-group-placement.md) defaults to a resource group per app and environment. | At intake or move, verify actual ancestry, isolation and dependencies. Review staging individually. |
| Network topology | Workload owner | [Network design](operating-model-review.md#caf-alignment) leaves connectivity with workloads. | Before exposing a service or adding a dependency, review ingress, egress, private access and DNS with the platform owner. |
| Security | Security reviewer | [Source checks](security-testing.md) cover code and dependencies. | Each PR needs passing checks. Before release, verify runtime permissions and record the owner and expiry of exceptions. |
| Management | Operations lead | [Backup design](state-backup-design.md) separates recovery from the workload. | Check daily markers, review alert delivery after routing changes and drill recovery quarterly. |
| Governance | Platform owner | [Policy code](../terraform/governance/policy.tf) defines shared and pilot assignments. | Before placement or policy changes, compare inherited effects, exemptions and actual compliance at the destination. |
| Platform automation and DevOps | Workspace administrator | [HCP administration](../terraform/hcp-admin/main.tf) rejects auto-apply. | At workspace creation and after repository changes, verify branch protection, path filters, run linkage and manual confirmation. |

## Review and apply

1. Map each changed root and shared module to its consumer workspaces. Check
   the repository, branch, working directory and Terraform version against
   the intended commit. For VCS workspaces enable file triggers and use
   either prefixes or patterns for additional dependencies. Test that a
   relevant PR triggers the expected plans and unrelated changes do not.
   Investigate missing runs before proceeding.
2. On GitHub inspect branch protection and rulesets. Compare enforced checks
   with the actual [Terraform](../.github/workflows/terraform-ci.yml) and
   [security](../.github/workflows/security-ci.yml) jobs. Record enforcement
   gaps even when the latest run is green.
3. Review the PR diff and any speculative plan. After merge, match the HCP
   run to the merged SHA, workspace and state. Inspect all proposed creates,
   changes, replacements and destroys. Stop on unexpected scope, stale
   plans, drift or a missing approval.
4. Keep auto-apply off. Only confirm the exact HCP plan the owner approved.
   A replacement plan needs fresh review. Record the result privately,
   then verify access, monitoring and workload health. Follow the
   [operations runbook](pilot-operations-runbook.md) if checks fail.

## Environment acceptance

Promote one [registry stage](../registry/README.md) at a time. Keep the
previous stage while evidence is missing.

| Stage | Evidence to retain privately |
| --- | --- |
| planned | Candidate, classification, exposure, dependencies and recovery needs. |
| registered | Owner approval, team membership, placement rationale, cost centre and escalation contact. |
| provisioned | Actual resource group and subscription ancestry, distinct state, workspace settings, OIDC subjects and scoped role assignments. |
| validated | Applicable policy results, smoke test, received diagnostics, alert routing, budget and confirmed backup enrollment with recovery evidence. |
| live | Approved deployment run, service health check and operational handover. |
| retired | [Offboarding](pilot-operations-runbook.md) completed with dependent services checked, access removed, retention recorded and registry reconciled. |

## Backup verification

Use the [job alert query](../terraform/state-backup/job.tf) in the central
workspace with the intended account filter. Zero successful marker writes in
26 hours warrants investigation. Check job failures, diagnostic ingestion
and alert delivery. The [recovery objective](state-backup-runbook.md) is
24 hours, so investigate overdue backups even before the alert fires.

For each expected workspace compare the private target inventory with the
latest successful run and the backed-up state version. Verify the corresponding
objects and integrity using the [restore runbook](state-backup-runbook.md).
Record the latest drill date and outcome. If listing is denied, record the
gap and obtain evidence from the authorized restore operator. A marker count
alone cannot establish coverage or recoverability.

## Workspace handoff

Record the following evidence in the private operations journal for every
workspace addition, material change or retirement. The platform owner
(`@erritum`) tracks exceptions until resolved.

- [ ] Platform owner reconciles HCP project, workspace, execution mode,
  working directory, approved revision, access and plan/apply trust.
  Verify manual approval and whether a configuration upload is needed.
- [ ] Compare the workspace inventory with the expected backup roster and
  platform schedule. Check access separately for privileged workspaces.
  Record any intentional exclusion, recovery path and next review date.
  Never broaden backup access automatically.
- [ ] Verify a fresh successful per-workspace manifest and alert routing.
  Check daily markers, retest recipients after changes and record the
  quarterly restore result. Investigate missing coverage even if the job passed.
- [ ] Workload owner records application health, sign-in, expected access
  restrictions and rollback readiness after deployment.
- [ ] Before retirement the workload owner confirms traffic and dependencies
  have moved. The platform owner verifies final recovery evidence and
  retention, removes obsolete trust and updates backup and alert inventories.
