# ADR-0005: Self-service workload onboarding

**Status:** Proposed, not implemented or approved
**Date:** 2026-12-22

## Context

Application teams need a self-service way to request onboarding without
bypassing the landing zone's security and approval boundaries. Prior onboarding
required many sequential platform steps. Another rollout exposed an apply-capable
HCP token to a pull-request job, so a later environment gate alone could not
protect that token.

## Proposed direction

- Start an intake through the landing-zone repository for a public workload,
  or a separately approved private intake for a private workload. The offline
  generator creates candidate files only; it provisions nothing and cannot
  verify a repository's visibility.
- Let the app repository own workload Terraform while the platform controls
  scopes, guardrails and workspace provisioning. The implementation must
  preserve [ADR-0001](0001-hcp-terraform-and-oidc-execution.md): **every live
  apply needs owner approval of the exact reviewed plan**, auto-apply is off,
  and automatic speculative PR plans remain disabled for credentialed
  workspaces. A merged PR is not apply approval.
- Evaluate native HCP VCS integration and separate Entra OIDC plan/apply
  identities per environment, avoiding HCP apply tokens in app CI. VCS run
  behavior, permissions and exact-run artifact deployment correlation require
  isolated verification before use; an OIDC integration is not itself proof of
  a safe workflow.
- Consider a shared non-production subscription with RG-scoped identities for
  eligible low-sensitivity dev workloads and dedicated subscriptions for
  production or sensitive workloads. This is **not an approved placement
  decision**. Staging isolation is undecided. Review quotas, blast radius,
  billing, and inherited policy and RBAC for each target. Policies currently
  scoped to **Initial non-production** do not automatically apply to subscriptions placed
  directly under `lz-landing-zones`.
- Consider versioned least-privilege role profiles for workload archetypes,
  central external-integration ownership and automatic monitoring, budget and
  backup enrollment. **None of those capabilities are implemented or
  pre-approved by this scaffold.** Define, test and separately approve them
  before use, including real permission prerequisites and recovery.
- If GitHub-to-Azure OIDC for artifact deploys is later approved, an
  environment-based subject identifies an environment, not a branch. Configure
  and verify environment deployment-branch restrictions and any required
  reviewers independently, plus narrow deploy-only Azure access. Do not assume
  this is covered by the existing HCP-only execution model.

## Alternatives and trade-offs

Dedicated subscriptions improve isolation but add billing and onboarding
work. Shared non-production subscriptions reduce provisioning overhead but
share quotas and a broader blast radius. HCP VCS avoids an HCP token in app
Actions, but an exact-run artifact-deploy gate still needs an independently
reviewed design. Subscription vending and private networking require separate
billing, permission and cost decisions.

## Status and next gates

The intake form and generator are offline scaffolds, not an onboarding service
or evidence that any app is live. Before a rollout, decide the private inventory,
subscription and policy scope, role definitions, identity and VCS model, access
preflight, artifact deployment, monitoring, state-backup coverage, cost and
rollback. Implement and test them through reviewed changes; obtain separate
approval for each live plan and verify the result.
