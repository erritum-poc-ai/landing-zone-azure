# ADR-0007: Azure platform naming and migration

**Status:** Accepted architecture direction; any live rename requires separate approval
**Date:** 2026-12-27
**Issue:** [#76](https://github.com/erritum-poc-ai/landing-zone-azure/issues/76)

## Context

The landing zone has grown beyond its original pilot scope, but “pilot” remains
in user-facing documentation and in HCP, Entra, Azure, and backup identifiers.
Some identifiers are already part of OIDC subjects, Terraform state, resource
names, or object paths. A global text replacement or an in-place rename could
break authentication, workspace associations, monitoring, recovery, or state
ownership.

## Decision

Use **Azure platform** as the ongoing product and architecture term and
`azure-platform` as the target HCP Terraform project name. Use **platform**,
**non-production**, and **production** for ongoing management-group and
workload concepts.

Treat “pilot” as historical language for the bootstrap phase. Keep the existing
project, management-group, app-registration, resource, workspace, and backup
identifiers unchanged until each dependency has a reviewed migration plan.
This ADR does not authorize a live rename.

## Migration rules

1. Update new user-facing documentation and new-resource naming first. Retain
   “pilot” in historical documents where it accurately describes the original
   phase, and add links to the current operating model.
2. Inventory the exact dependencies for each candidate identifier:
   HCP workspace/project settings, VCS connections, Entra app registrations and
   federated subjects, Terraform state addresses, Azure management-group
   ancestry and policy assignments, monitoring, backup prefixes, and external
   references.
3. Classify each identifier as:
   - **Rename in place** only when the service supports it and all consumers can
     be updated atomically or safely overlapped.
   - **Compatibility identifier** when changing it provides little value or
     risks breaking state, recovery, or identity.
   - **Parallel replacement** when the old identifier cannot be renamed safely;
     migrate consumers, validate the new path, retain rollback access, then
     retire the old object only after retention and dependency checks.
4. Preserve old and new OIDC trust only for a bounded migration window. Verify
   the exact issuer, subject, audience, and phase for both plan and apply
   identities before switching a workspace.
5. For Terraform-managed changes, preserve addresses with reviewed `moved {}`
   or import steps where appropriate. Require a fresh plan and explicit owner
   approval; never infer that a PR merge authorizes apply.
6. Keep backup object paths and historical monitoring readable. Do not rewrite
   immutable or retained backup data solely to remove old wording.

## Alternatives considered

| Option | Reason |
| --- | --- |
| Replace every “pilot” string immediately | Rejected: mixes historical text with live identifiers and can break OIDC, state, monitoring, or recovery. |
| Keep “pilot” as the ongoing product name | Rejected as the long-term direction because the platform now supports more than a pilot. Existing identifiers may still be retained for compatibility. |
| Rename all live objects in one coordinated change | Rejected: blast radius is too large and rollback is difficult to prove across independent control planes. |

## Consequences and next gates

- The owner approved the target terminology and project name. This does not
  authorize renaming the live HCP project or any Azure/Entra identifiers.
- Before a live migration, complete the private read-only dependency inventory
  and publish a separate, single-purpose implementation PR.
- Every live action requires a separately reviewed exact plan, explicit owner
  approval, the private operational journal process, and a verified rollback
  or safe follow-up.
- Existing Azure and HCP resources remain unchanged until those gates pass.

## References

- [CAF resource organization](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/resource-org)
- [Operating-model review](../operating-model-review.md)
