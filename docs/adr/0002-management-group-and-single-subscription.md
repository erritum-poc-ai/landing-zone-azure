# ADR-0002: Management group hierarchy and single-subscription rollout

**Status:** Accepted  
**Date:** 2026-12-21

## Context

Microsoft Cloud Adoption Framework (CAF) recommends separating platform services
(Management, Connectivity, Identity) and workloads into distinct subscriptions
organized under an intermediate management group hierarchy. Currently, only one
active non-production subscription is available for the deployment.

## Decision

1. Create a lightweight CAF intermediate management group hierarchy now:
   `Tenant Root Group` → `lz-root` → `lz-platform` and `lz-landing-zones` →
   **Initial non-production**.
2. Place the single approved non-production subscription under **Initial non-production** for
   Phase 1, hosting the minimal management resources (Log Analytics, budget) and
   the private test workload in separate resource groups with separate HCP
   workspaces and RBAC scopes.
3. Keep all baseline policies off the Tenant Root Group.
4. Defer creating a dedicated Management subscription, Connectivity
   subscription, and automated subscription vending until Phase 1 guardrails and
   observability are verified and billing requirements are confirmed.

## Consequences

- **Positive:** Proves the real CAF management group inheritance and policy
  model immediately without blocking on billing agreement changes or extra
  subscriptions.
- **Negative:** Platform monitoring and the initial test workload share one
  subscription boundary temporarily, requiring strict resource-group-level RBAC
  isolation between `management` and `workload-smoke`.
- **Reversibility:** When a second subscription is added, it can be placed under
  `lz-platform` and `management` resources migrated with no changes to the
  management group tree.
