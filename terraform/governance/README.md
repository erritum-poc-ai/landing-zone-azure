# Pilot governance: management group hierarchy and subscription placement

This governance root manages the four Phase 1 management groups (`lz-root`,
`lz-platform`, `lz-landing-zones`, `lz-pilot`) and places the approved pilot
subscription under `lz-pilot`, as defined in the
[pilot design](../../docs/pilot-foundation-design.md). It defines and assigns
Audit-only Azure Policy at `lz-pilot`. It does not change tenant hierarchy
settings, register providers, or create regional resources. The Tenant Root
Group is referenced as the parent of `lz-root`, not managed by Terraform.

Use the existing AzAPI provider pin to send an explicit parent in each
management-group request. Each group has `prevent_destroy` while its resource
block remains in the configuration. This guard does not replace state access
controls, review, or an approved retirement procedure.

## Prerequisites for a live plan

- Verify the tenant root exists and inventory the target names, existing
  management groups, role assignments, and policies. If a target name already
  exists, stop; do not adopt, move, or overwrite the group without separate
  review. Confirm the subscription is still at its existing scope.
- Review Microsoft's [management group creation permissions and defaults](https://learn.microsoft.com/en-us/azure/governance/management-groups/create-management-group).
  Verify required permissions at the parent scope and review any access granted
  to the creator by Azure. Do not grant persistent tenant-root write access to
  the HCP apply identity. If creating `lz-root` requires broader access than the
  pilot can justify, stop and design a separate bootstrap and reviewed import.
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
[placement runbook](../../docs/pilot-subscription-placement.md). For a policy
rollout on the existing foundation, use the acceptance criteria below instead
of the initial bootstrap plan criteria above.

## Audit-only policy rollout

- Verify the subscription association is already managed by Terraform under
  `lz-pilot`. Inventory inherited policies, exemptions, and deny assignments.
  Verify `Microsoft.PolicyInsights` registration for the pilot subscription
  before rollout so compliance can be checked after apply.
- The four custom definitions and assignments audit Australia East placement,
  missing or empty resource and resource-group tags, and storage public access.
  The location rule skips resources without a location and permits `global`
  only for Activity Log diagnostic settings and budgets. Storage is flagged if
  blob public access is not explicitly false or public network access is not
  explicitly disabled. These rules do not remediate resources.
- Verify the plan identity can read policies and that the apply identity has
  policy definition and assignment read/write at `lz-pilot` only, in addition
  to its existing governance rights. Do not restore Owner or grant policy
  write at Tenant Root Group to unblock an apply.
- On first rollout, accept only four `lz-pilot` definition creates and four
  matching assignment creates, with no hierarchy, subscription placement, or
  inherited policy changes. Verify every rule has effect `audit` and every
  assignment uses `DoNotEnforce` and has no remediation identity. Keep auto-apply
  off and leave approval to the owner.
- After apply, verify the assignments and check Azure Policy compliance for the
  pilot subscription. Distinguish unavailable or pending evaluation from
  compliance. Review findings and any justified exemptions before a separately
  reviewed enforcement change.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/governance fmt -check -recursive
terraform -chdir=terraform/governance init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/governance validate
terraform -chdir=terraform/governance test
tflint --chdir=terraform/governance
```
