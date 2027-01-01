# ADR-0003: Azure Policy audit-first rollout

**Status:** Accepted  
**Date:** 2026-12-21

## Context

Assigning Deny policies immediately at a management group scope can break
legitimate global ARM resources (such as Activity Log diagnostic settings or
budgets) or existing bootstrap resources if regional exceptions and tag
requirements are not validated first.

## Decision

1. Assign all Phase 1 Azure Policies at the **Initial non-production** management group scope
   (never Tenant Root Group).
2. Deploy every new policy assignment first in Audit / `DoNotEnforce` mode,
   observe Azure Policy compliance state, and verify any required global
   resource exceptions.
3. Transition verified assignments to `Default` (Deny) enforcement in a separate
   reviewed PR and separately approved HCP Terraform apply.
4. Track any policy exemption with an explicit scope, owner, rationale, and
   expiry date.

## Consequences

- **Positive:** Prevents accidental lockouts or broken deployments during policy
  rollout and builds concrete compliance evidence before enforcement.
- **Negative:** Adds a second review/apply cycle between initial policy
  deployment and active enforcement.
- **Reversibility:** Individual assignments can be reverted to `DoNotEnforce`
  through a reviewed plan without removing the policy definitions or losing
  compliance history.
