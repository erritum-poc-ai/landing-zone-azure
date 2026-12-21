# Pilot governance: management group hierarchy and subscription placement

This governance root manages the four Phase 1 management groups (`lz-root`,
`lz-platform`, `lz-landing-zones`, `lz-pilot`) and places the approved pilot
subscription under `lz-pilot`, as defined in the
[pilot design](../../docs/pilot-foundation-design.md). It does not yet assign
Azure Policy, change tenant hierarchy settings, register providers, or create
regional resources. The Tenant Root Group is referenced as the parent of
`lz-root`, not managed by Terraform.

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

Subscription placement is a separate change. Before proposing it, compare
inherited policy and access at both scopes. Pilot policy assignments are another
separate, non-enforcing rollout before any deny enforcement.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/governance fmt -check -recursive
terraform -chdir=terraform/governance init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/governance validate
terraform -chdir=terraform/governance test
tflint --chdir=terraform/governance
```
