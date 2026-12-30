# ADR-0008: Subscription and resource-group placement

**Status:** Accepted architecture direction; live placement changes require separate approval
**Date:** 2026-12-27
**Issue:** [#76](https://github.com/erritum-poc-ai/landing-zone-azure/issues/76)

## Context

The management-group tree now models platform, non-production, and production
branches, while the public-safe workload registry records a resource group and
HCP workspace per app environment. Registry entries are not proof of live
placement. Effective management-group ancestry, inherited policies, deny
assignments, and RBAC must be verified before a subscription is moved or a
workload is onboarded.

The platform also has distinct lifecycle and recovery requirements: shared
management and backup services must not be destroyed with an application, while
production and sensitive workloads need stronger isolation and attribution.

## Decision

The owner approved the following default placement model. A workload-specific exception
requires an owner-reviewed rationale covering policy, access, cost, recovery,
and operational ownership.

| Scope | Default placement | Required boundary |
| --- | --- | --- |
| Governance and HCP administration | Platform-owned HCP project/workspaces and dedicated platform Terraform roots. | Independent state and narrowly scoped plan/apply identities. |
| Monitoring and shared operations | Platform subscription and platform-owned resource groups. | Separate from application lifecycle; explicit data-access and alert ownership. |
| State backup | Dedicated backup subscription and isolated storage/resource group. | Independent add-only writer and restore access; preserve immutable history. |
| Low-risk development | Shared non-production subscription may be used when required isolation checks pass. | One resource group and HCP workspace/state per app/environment; app-team access scoped to its own group. |
| Production | Dedicated production subscription by default. | One app/environment resource group and HCP workspace/state; separately reviewed budget, policies, access, monitoring, and recovery. |
| Confidential, restricted, or high-blast-radius workload | Dedicated subscription and workload-specific isolation. | Private inventory and intake; do not expose sensitive workload metadata in the public registry. |
| Staging and test | Decide per workload; do not infer placement from the environment label alone. | Assess data classification, production dependencies, public exposure, restore needs, and cost. |

Do not put unrelated apps or platform services in the same resource group by
default. A resource group is the application's lifecycle, access, and cost
attribution boundary. Cross-app dependencies should be explicit and independently
owned.

## Management-group and policy rules

1. Keep platform subscriptions under the platform branch and workload
   subscriptions under the landing-zone branch.
2. Use non-production and production child groups for workload subscriptions
   where the corresponding controls are defined, tested, and inherited.
3. Do not move a subscription into a child group based only on its name. Verify
   the actual source and destination hierarchy, policy assignments and effects,
   exemptions, deny assignments, and effective RBAC first.
4. Do not assume a policy assignment at one child group is inherited by a
   sibling or parent. Confirm the exact live scope. Start new policy scopes in
   audit mode when appropriate, evaluate real applicable resources, then promote
   in a separate reviewed change.
5. Keep region exceptions narrow, documented, and workload-specific. Record the
   policy exemption, owner, rationale, compensating control, and expiry when an
   exception is required.

## HCP Terraform and application-repository rules

- Keep one workspace and remote state per app/environment root.
- The application repository owns application code and
  `infra/<environment>/`; the platform repository owns shared policy, HCP
  administration, reusable modules, and platform operations.
- Keep cross-scope diagnostic settings and destinations platform-owned. Never
  grant an identity that executes application-controlled Terraform a workspace
  key-retrieval action. Use platform-owned diagnostic automation; if a service
  cannot support that boundary, stop and approve a different isolation design
  before onboarding it.
- Connect a workspace to the exact repository branch and working directory;
  configure file-trigger paths to avoid unrelated runs where supported.
- Keep `auto_apply = false`. An owner reviews and confirms each exact live plan
  in HCP Terraform. A merged PR or a successful speculative plan is not apply
  authorization.
- Enroll each workspace in backup, monitoring, notifications, and access reviews
  before considering onboarding complete.

## Alternatives considered

| Option | Reason |
| --- | --- |
| One subscription for every app and environment | Rejected as the general model: weakens production/sensitive isolation and makes policy, access, quota, and cost boundaries harder to reason about. |
| A dedicated subscription for every development workload | Not the default: increases subscription and operational overhead without a demonstrated isolation need for every low-risk dev workload. Reconsider when quotas, policy, access, or blast radius require it. |
| One shared resource group for multiple apps | Rejected: couples lifecycle, access, cost attribution, and destructive-change risk. |
| Move existing subscriptions/resources as part of this ADR | Rejected: a design decision alone cannot establish live policy inheritance, RBAC, or safe state migration. |

## Consequences and next gates

- Shared non-production is approved as the default option for low-risk
  development when required isolation checks pass. Production and
  confidential/restricted workloads use dedicated subscriptions by default.
- Staging and test placement is decided per workload; an environment label
  alone does not determine its isolation boundary.
- Before applying the model to existing subscriptions, complete a private,
  read-only inventory of actual placement, policy, RBAC, quotas, resource
  dependencies, and backup/monitoring coverage.
- Test policy enforcement with non-creating validation where available; static
  Terraform tests do not prove live inheritance.
- Any subscription move, resource move, or policy-scope change needs a
  single-purpose PR, exact HCP plan review, explicit owner approval, and a
  documented recovery path.

## References

- [CAF resource organization](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/resource-org)
- [CAF governance](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/governance)
- [Operating-model review](../operating-model-review.md)
