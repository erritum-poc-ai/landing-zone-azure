# Initial subscription placement: preflight, move, and import

Keep subscription placement separate from policy rollout. Use an operator with
existing Azure access for this one-time move, then adopt the verified placement
in Terraform. Do not give the HCP workload identity standing permission to
write or delete Azure role assignments to perform the move.

## 1. Read-only preflight

- Resolve **Initial non-production** using the reviewed governance input
  `initial_management_group_id`. Match it to the applied management group's
  name and Azure ID before using it as a scope. Display names can be ambiguous.
- Verify the current parent and the full destination ancestry in Azure. Compare
  the initial subscription's effective role assignments with the roles it will
  inherit at **Initial non-production**. Include group membership, role conditions, and deny
  assignments. Review inherited Owner grants to automation identities explicitly:
  a management-group grant can extend to the subscription after the move.
- Compare policy and initiative assignments, definition effects and assignment
  parameters, enforcement mode, exclusions, and exemptions at the current scope
  and along the destination ancestry. Confirm that new controls won't block
  approved workloads or their management. A denied or incomplete inventory is a
  blocker, not evidence that there are no controls.
- Verify the operator's effective permissions against Microsoft's
  [subscription move requirements](https://learn.microsoft.com/en-us/azure/governance/management-groups/manage#move-management-groups-and-subscriptions).
  Check the subscription, destination, and current parent separately. The
  Tenant Root Group exception applies to the parent check at Tenant Root Group;
  it doesn't waive destination permissions. Direct subscription Owner alone is
  not enough. Check that an authorized operator could reverse the move if needed.

## 2. Move and verify in Azure

- Record the scope, approval, expected inheritance changes, and rollback plan
  privately before the move. Use the approved operator, not a new HCP grant.
- After the move, confirm the direct parent in Azure and recheck effective
  access and policy. Allow for management-group cache propagation; don't repeat
  the move on stale evidence. Stop if placement or inherited controls differ
  from the preflight. A reverse move is a separate live operation and needs the
  permissions applicable at that time.

## 3. Adopt placement in Terraform

- Verify that Azure reports the expected subscription under **Initial non-production** and that
  the governance workspace does not already manage the association. Prepare a
  reviewed, one-time Terraform `import` block targeting the
  [initial subscription association](../terraform/governance/main.tf#L200-L212).
  Check that its name uses `var.subscription_id` and its parent is the
  initial management group. Derive the Azure resource ID
  from the configured destination and private `subscription_id` workspace
  input; do not commit a resolved ID.
- Verify the HCP plan shows only the intended import, with no creates, updates,
  replacements or deletes. If Terraform proposes a write or the remote object
  cannot be read, stop and reconcile before proceeding. Keep auto-apply off and
  leave the apply to the owner. Do not use a failed placement run as a retry.
- After apply, verify the managed association and Azure parent. Remove the
  one-time import block in a reviewed change and verify a no-op plan. Only then
  proceed with the separate Audit / `DoNotEnforce` rollout.

Keep tenant and subscription IDs, live role and policy inventories, state,
credentials, and raw plan output out of this public repository.

## Successor cutover for an already managed subscription

Use this procedure only when the [initial subscription association](../terraform/governance/main.tf#L200-L212)
already has a verified state binding. Record its exact Terraform address in
the private journal. The initial adoption instructions above assume an
unmanaged association. The [current configuration](../terraform/governance/main.tf)
still points to the original group. **Hold the move** until a separate reviewed
change can represent the successor association and its reversal.

1. **Baseline.** Freeze concurrent placement and policy changes. Verify the
   existing direct parent, the single state binding, serial, lineage, recovery
   copy and clean plan. Rehearse both directions on an empty sandbox. Verify
   the operator's permissions at both parents and the subscription in each
   direction. Keep an independent administrator available for recovery.
2. **Stage without moving.** Reconcile [the sibling and policies](../terraform/governance/successor.tf)
   with Azure. Keep `stage_isolated_successor` enabled once staged. Verify
   the shared parent, no descendants and equivalent effective policies,
   exemptions, exclusions, enforcement, inherited RBAC, conditions and denies.
   Stop on incomplete reads, differences or unexpected creator privileges.

   Check descendant management groups and subscription associations separately.
   A descendant query can return zero for a group known to contain a subscription.
   Use an authorized reader at both scopes, follow all pages and cross-check
   the expanded parent hierarchy. Confirm the subscription list returns the
   expected subscription under the original group. Require zero groups and
   zero subscriptions under the successor. An omitted children field, a
   filtered portal view or a denied read cannot establish emptiness. Repeat
   these checks immediately before the move.

   If assignment counts differ, compare inherited assignment IDs first.
   For each extra direct grant, check the principal and role definition IDs,
   role permissions, conditions, delegation and any applicable denies. Record
   whether a parent already grants the same access on both branches. Keep
   any removal separate from the move and verify the original grant can be
   restored. A policy author role alone does not prove placement rights.
3. **Review creator access while empty.** If the exact direct governance
   Owner assignment remains, review the [guarded removal](../terraform/governance/owner_removal.tf)
   separately. Verify inherited Policy Author and recovery access. Require
   only the intended assignment action, then verify removal. Reset
   `remove_successor_owner` to false and review action-record cleanup only.
   Clearing the switch cannot restore a grant. Only an authorized administrator
   can restore access. Do not replay the action if the grant is absent.
4. **Prepare state reconciliation before moving.** Review the forward and
   reverse configurations, exact association IDs and a non-destructive
   handoff in the sandbox. Require a state-only release of the old binding
   and import of the verified new association without any Azure write from
   Terraform. A `moved` block alone cannot change the remote parent. Reject
   replacement, destroy, duplicate ownership or any unrelated action.
   Keep auto-apply off and block unattended runs throughout the handoff.
5. **Move one subscription.** Record the exact approved change, window and
   rollback owner privately. Only the authorized operator moves it. Wait for
   propagation and confirm the direct parent independently before reconciling
   the binding through the reviewed procedure. Stop on any conflicting read.
   Verify one association in state and a zero-change follow-up plan.
6. **Accept or reverse.** Recheck ancestry, effective roles, policy compliance,
   allowed and denied operations, both OIDC phases, workload health, diagnostic
   delivery and backups. If checks fail, freeze runs, verify the actual parent
   and invoke the approved reverse move if needed. Reconcile the original
   binding against Azure and repeat all checks. Never blindly replay a move
   or restore stale state. Retain both groups until separate retirement review.
