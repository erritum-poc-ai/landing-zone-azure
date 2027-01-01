# Platform governance: management group hierarchy and subscription placement

This governance root defines six baseline management groups (`lz-root`,
`lz-platform`, `lz-landing-zones`, **Initial non-production**, `lz-nonprod`, `lz-prod`) and
places the approved initial subscription under **Initial non-production**, as defined in the
[foundation design](../../docs/foundation-design.md) and
[ADR-0006](../../docs/adr/0006-governance-policy-and-finops.md). It defines and
assigns baseline Azure Policy at **Initial non-production** (all four Phase 1 rules promoted in
place from Audit to Deny after compliance verification, plus two extended-tag
Audit rules) and defines all six shared rules in Deny mode at `lz-landing-zones` so
`lz-nonprod` and `lz-prod` inherit guardrails before any new subscriptions are
placed under them. Applying the `lz-landing-zones` definitions and assignments
requires policy definition/assignment write on `lz-landing-zones` for the
apply identity (keep plan read-only and never grant policy write at Tenant Root
Group). It does not change tenant hierarchy
settings, register providers, or create regional resources. The Tenant Root
Group is referenced as the parent of `lz-root`, not managed by Terraform.

Use the existing AzAPI provider pin to send an explicit parent in each
management-group request. Each group has `prevent_destroy` while its resource
block remains in the configuration. This guard does not replace state access
controls, review, or an approved retirement procedure.

## Subscription move sandbox

`lz-move-a` and `lz-move-b` are temporary siblings under `lz-landing-zones`.
The setup plan must create only these two groups. It neither provisions nor
moves a subscription. Confirm inherited policies and access on both groups
after creation, including any grants Azure gives the creator. Keep real
subscription IDs and operator evidence in the private journal.

Follow the [placement preflight](../../docs/subscription-placement.md)
before separately approving each direction of the drill. Use only a dedicated
empty sandbox. Verify both groups are empty before a separate cleanup PR.
Keep protection on all baseline groups and placements.

## Prerequisites for a live plan

- Verify the tenant root exists and inventory the target names, existing
  management groups, role assignments, and policies. If a target name already
  exists, stop; do not adopt, move, or overwrite the group without separate
  review. Confirm the subscription is still at its existing scope.
- Review Microsoft's [management group creation permissions and defaults](https://learn.microsoft.com/en-us/azure/governance/management-groups/create-management-group).
  Verify required permissions at the parent scope and review any access granted
  to the creator by Azure. Do not grant persistent tenant-root write access to
  the HCP apply identity. If creating `lz-root` requires broader access than the
  deployment can justify, stop and design a separate bootstrap and reviewed import.
- In the approved `governance` HCP Terraform workspace, use separate plan and
  apply Entra workload identities. Configure the verified `tenant_id` and
  `subscription_id` as sensitive workspace inputs, not repository values. The
  subscription input configures the provider; it is not a placement target.
  Disable auto-apply and speculative PR plans. Never run a live local test.
- Reject a saved plan unless the only non-no-op managed changes are the four
  expected group creates under the verified parents. Stop before apply. After
  an owner-approved apply, verify the hierarchy, confirm the subscription has
  not moved, and verify any temporary access was removed.

For subscription placement, follow the separate
[placement runbook](../../docs/subscription-placement.md). For a policy
rollout on the existing foundation, use the acceptance criteria below instead
of the initial bootstrap plan criteria above.

## Policy rollout

- Verify the subscription association is already managed by Terraform under
  **Initial non-production**. Inventory inherited policies, exemptions, and deny assignments.
  Verify `Microsoft.PolicyInsights` registration for the initial subscription
  before rollout so compliance can be checked after apply.
- The four custom definitions and assignments cover Australia East placement,
  missing or empty resource and resource-group tags, and storage public access.
  The location rule skips resources without a location, permits `global`
  only for Activity Log diagnostic settings, Monitor action groups, and budgets,
  and permits
  `Microsoft.Web/staticSites` only in `eastasia` (Static Web Apps does not
  support `australiaeast` or `global` as its ARM control-plane location).
  Storage is checked for
  blob public access explicitly false and public network access explicitly
  disabled. These rules do not remediate resources.
- Verify the plan identity can read policies and that the apply identity has
  policy definition and assignment read/write at **Initial non-production** only, in addition
  to its existing governance rights. Do not restore Owner or grant policy
  write at Tenant Root Group to unblock an apply.
- On first Audit rollout, accept only four **Initial non-production** definition creates and
  four matching assignment creates, with no hierarchy, subscription placement,
  or inherited policy changes. Every initial rule uses effect `audit` and
  `DoNotEnforce` with no remediation identity.
- After compliance verification, promote only verified assignments in place to
  `deny` and `Default` enforcement (keeping resource keys and ARM names
  unchanged to preserve policy history and avoid requiring delete permissions).
  Location, resource tags, and resource-group tags were promoted first
  (`+0 ~6 -0`); after `workload-smoke` verified `lz-audit-storage-public`
  compliant, promote it in place as well (expected `+0 ~2 -0`). Keep
  auto-apply off and leave approval to the owner.
- After apply, verify the assignments, note Azure Policy propagation delays
  (~15–30 minutes), and run negative enforcement tests during `workload-smoke`.
  Individual assignments can be reverted to `DoNotEnforce` in a reviewed PR
  without deleting definitions or losing compliance history.

## Backup storage audit

The dedicated backup subscription sits under `lz-platform`, outside both
landing-zone storage assignments. When `backup_subscription_id` is configured,
`lz-backup-storage-audit` defines and assigns one custom policy directly in
that subscription. With no backup placement the audit is absent. No other
platform subscription inherits it.

The audit flags storage accounts that allow anonymous blob access or shared
keys. Unless public network access is disabled, it also flags a firewall that
allows access by default, any bypass or any IP rule. This accommodates the
backup job's service endpoints. A temporary recovery IP rule can generate a
finding. Check the private journal and verify cleanup. Review subnet membership,
HTTPS and minimum TLS separately. The audit does not block requests or change
the accounts.

1. Confirm the backup placement, existing assignments and exemptions,
   Policy Insights registration, Storage policy aliases and scope-specific
   permissions. Keep the plan identity read-only and auto-apply off. No role
   changes are part of this rollout.
2. Review a separate saved governance plan. Expect exactly two creates in
   the backup subscription, one definition with effect `audit` and one
   assignment with `Default` enforcement, no exclusions or remediation
   identity. Reject any other changes. Require owner approval before apply.
3. After an approved rollout, wait for fresh evaluation of the state, function
   and package storage accounts. Check each result against live settings.
   Missing evaluations leave coverage unverified. Verify the next backup cycle.
   For rollback, review removal of just this assignment and definition in
   that order. Keep the subscription placement and storage configuration intact.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/governance fmt -check -recursive
terraform -chdir=terraform/governance init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/governance validate
terraform -chdir=terraform/governance test
tflint --chdir=terraform/governance
```
