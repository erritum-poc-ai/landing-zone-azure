# Azure pilot operations runbook

Concise day-two procedures for the Azure landing-zone pilot (tracking
[#1](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1)). Existing
procedures are linked rather than duplicated:

- Initial workspace and Entra OIDC setup: [pilot-bootstrap.md](pilot-bootstrap.md)
- Management group placement: [pilot-subscription-placement.md](pilot-subscription-placement.md)
- State backup recovery and restore drill: [state-backup-runbook.md](state-backup-runbook.md)
- Foundation design and ADRs: [pilot-foundation-design.md](pilot-foundation-design.md), [adr/](adr/)
- Incident-derived permission checks and their limits: [permission-regressions.md](permission-regressions.md)

## Subscription onboarding

1. Confirm the subscription is active, approved by the owner, and recorded in
   the private operations journal (never commit tenant or subscription IDs to
   this repository).
2. Decide its management group (`lz-platform` for shared platform services,
   `lz-pilot` or a dedicated child group under `lz-landing-zones` for
   workloads).
3. Follow [pilot-subscription-placement.md](pilot-subscription-placement.md) to
   place it via `terraform/governance/` with a reviewed PR, temporary
   least-privilege placement grants, and owner-confirmed HCP apply.
4. Route Activity Logs to the central Log Analytics workspace
   (`log-lz-pilot-aue`) and configure a monthly budget alert (alerts do not stop
   spend).
5. Create phase-specific Entra OIDC `plan` and `apply` identities bound to the
   target HCP workspace, keeping `auto-apply` off.
6. Remove any temporary bootstrap or placement grants immediately after
   verification and update the private operations journal.

## Subscription offboarding

1. Record the offboarding plan in the private operations journal before making
   changes.
2. Confirm no required platform resources, active backup containers, or
   long-lived audit dependencies remain in the subscription.
3. Decommission workload resources through a reviewed Terraform plan (never a
   blanket `terraform destroy` on shared platform roots).
4. Review retained logs and immutability locks (for example, the backup storage
   account's locked 90-day policy cannot be shortened or removed until versions
   expire).
5. Remove workspace-scoped Entra OIDC identities, custom roles, and role
   assignments that are no longer used.
6. Only after reviewing inherited policies and RBAC, move the subscription out
   of its management group via a reviewed `terraform/governance/` PR and update
   the private operations journal.

## Drift detection and remediation

1. **Git and static checks:** Scheduled CI validates formatting, mocked
   Terraform tests, lint, and static security scans. Scheduled failures open a
   generic issue for review.
2. **HCP Terraform plans:** Merging a PR touching a root's path triggers a plan
   automatically (`auto-apply` stays off). Review the plan directly in HCP
   Terraform (never paste raw plan output into public issues or PRs).
3. **Resolving drift:**
   - Prefer updating the Terraform configuration through a reviewed PR when
     Azure normalizes a field (for example, casing or default log categories)
     so subsequent plans report no changes.
   - If live state drifted unintentionally, revert it through a reviewed HCP
     plan after confirming the cause in Activity Logs / CloudTrail-equivalent
     audit logs and recording any manual action in the private operations
     journal.
4. **State backup checks:** Verify the daily `state-backup` job writes
   `runs/<YYYY>/<MM>/<DD>/<HHMMSS>Z.json`. A missing-backup email alert fires
   if no successful run appears in 26 hours.

## Safe rollback

Rollback uses a **reviewed Terraform plan**, never a blanket
`terraform destroy`:

1. Revert the change in Git (for example, `git revert <commit>`), open a PR,
   and pass all CI checks.
2. Before reversing a **subscription move** or **policy assignment**, review:
   - **Inheritance:** which policies and role assignments will stop or start
     applying at the target scope.
   - **Remediation side effects:** whether any existing resources become
     non-compliant or need manual cleanup.
   - **Permissions:** whether temporary least-privilege grants are needed for
     the rollback and how they will be removed immediately after.
   - **Retained logs and locks:** diagnostic settings, soft delete, purge
     protection, and locked immutability policies remain subject to their
     retention rules.
3. Let the owner review and confirm the exact HCP rollback plan (`auto-apply`
   off).
4. Verify the outcome directly in Azure and update the private operations
   journal with UTC times, evidence links (Git PR/commit, HCP run ID, no
   secrets or state), and cleanup verification.

## Evidence hygiene

Public repository PRs and issues link only to non-sensitive references (PR
numbers, commit SHAs, HCP run IDs, and docs). Tenant/subscription IDs,
credentials, tokens, state contents, signed URLs, raw plan output, storage
account names, owner tag values, and operational inventory stay in HCP
Terraform or the private operations journal.
