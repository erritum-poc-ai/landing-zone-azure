# Azure landing zone operating-model review

**Status:** Assessment and proposed direction; not an implementation or apply
approval.
**Issue:** [#76](https://github.com/erritum-poc-ai/landing-zone-azure/issues/76)
**Repository evidence reviewed:** `origin/main` at `c992f0f` (2026-12-27).

## Executive recommendation

Keep HCP Terraform as the sole Terraform execution and state boundary for Azure
and HCP resources. Use GitHub Actions for source validation, tests, security
checks, and carefully scoped read-only automation. Limit VCS execution to approved platform roots. Require owner-reviewed API uploads for workloads. Do not add an independent
GitHub Actions-to-Azure apply path.

Adopt Microsoft's Cloud Adoption Framework (CAF) Azure landing-zone design
areas as the architecture and governance framework. Keep Google developer
documentation practices for clarity, task orientation, and maintainability
where they do not conflict with CAF.

Organize Azure by **platform versus workload**, then by **environment and
isolation need**. Keep one workload resource group per app/environment as the
default lifecycle and cost boundary. A shared non-production subscription can
be a cost-conscious starting point for low-risk workloads only when inherited
policy, access, quota, and blast-radius requirements are verified. Production
and sensitive workloads should use dedicated subscriptions. Do not move
resources or rename live identifiers as part of this review.

Treat this as a target-state review, not proof of current live posture. The
repository does not establish current Azure effective permissions, subscription
parents, resource inventory, HCP backup coverage, or latest run health. Verify
those from authoritative systems before implementation.

## Current-state findings

### CAF alignment

The repo already references CAF and has substantial building blocks: management
groups, Azure Policy, central monitoring and budget controls, OIDC-separated
HCP workspaces, a backup design, and a reusable workload baseline module. The
gap is that these are documented as a “pilot” while the code and onboarding
model have started to serve multiple workloads.

| CAF design area | Evidence in this repository | Assessment / next decision |
| --- | --- | --- |
| Billing and tenant | Subscription-scoped budgets and an Australia East default appear in the management and backup roots. | Keep budget ownership, subscription vending prerequisites, and billing constraints in a platform decision record. Budgets alert; they do not cap spend. |
| Identity and access | HCP workspaces use separate plan/apply Entra OIDC identities; HCP access is managed in `terraform/hcp-admin`. | Preserve phase-specific, least-privilege trust. Add a repeatable review of effective inherited RBAC and policy-deny scope for every new subscription. |
| Resource organization | `terraform/governance` models `lz-root`, `lz-platform`, `lz-landing-zones`, `lz-pilot`, `lz-nonprod`, and `lz-prod`. | The code has a scalable shape, but the policy and migration story for existing and new subscriptions must be made explicit and verified. |
| Network topology | The repo defines no general hub/spoke or connectivity platform. Individual workload roots make network choices. | Keep centralized networking out of scope until private connectivity, egress control, and app-to-app requirements justify a platform landing zone. Record workload-specific exceptions. |
| Security | Policies cover location, tags, and storage exposure; security CI runs workflow, IaC/dependency, and secret checks. | Add explicit control ownership, exception expiry, identity review, and evidence criteria. Static checks are not evidence of live policy/RBAC enforcement. |
| Management | Capacity-isolated platform and workload Log Analytics, budgets, diagnostics, and independent state backup are defined. | Add service ownership and SLO/alert runbooks. Confirm current backup coverage and alert delivery from live evidence; a design or historical restore drill alone is insufficient. |
| Governance | Policy roots and a seven-tag workload baseline exist. `policy.tf` assigns shared `lz-land-*` policies at `lz-landing-zones`; the older `lz-pilot` assignments remain in code. | Reconcile old and shared policy scopes and effects against live Azure. Policy names and comments still say “pilot” in places, which makes current enforcement hard to understand. |
| Platform automation and DevOps | Workloads use API-driven execution and `auto_apply = false`; two workflows perform offline checks. | Make this the documented single path: app PR → checks → reviewed API plan → human review of exact plan → explicit apply confirmation. Define onboarding automation separately. |

Sources: [CAF landing-zone design areas](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-areas), [resource organization](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/resource-org), [governance](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/governance), and [platform automation and DevOps](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/platform-automation-devops).

### GitHub, HCP Terraform, and scripts

Current automation is not simply “too many scripts”: the scripts are small,
tested utilities, while HCP Terraform already owns remote runs and Azure
credentials. Moving every operation into CI would increase credentials and
workflow permissions in a public repository without necessarily reducing
complexity.

| Component | Current role | Recommendation |
| --- | --- | --- |
| `.github/workflows/terraform-ci.yml` | Terraform format/init/validate/TFLint/mock tests and registry/job unit tests; no cloud credentials. | Retain as required PR and main-branch checks. Split or matrix jobs only if measured runtime or ownership warrants it. |
| `.github/workflows/security-ci.yml` | actionlint/zizmor, Trivy, Gitleaks; scheduled failure creates a generic issue. | Retain. Keep least-privilege permissions job-scoped and ensure security findings never leak into public logs. |
| `scripts/onboard_workload.py` | Generates candidate app-repo marker, root(s), and checklist; does not provision resources. | Keep the deterministic generator for now. Longer term, add a GitHub issue-to-PR workflow only for public, schema-validated, allowlisted inputs; require normal review and never auto-apply. Keep private intake outside this public repo. |
| Registry validator/catalogue scripts | Validate the public-safe registry and render its catalogue; covered by CI. | Retain as deterministic build tooling. Consider consolidating shared parsing/validation code before adding more scripts. |
| `scripts/hcp_run_triage.py` and consistency checker | Read-only HCP workspace/run summaries and public registry comparison. | Keep read-only and fail-closed. Consider scheduled Actions only after token scope, secret exposure, output redaction, and private-workload exclusion are reviewed. Do not put HCP tokens in PR jobs. |
| `scripts/offboard_preflight.py` and `permission_preflight.py` | Operator preflight/report helpers, not cloud mutations. | Keep as human-invoked safety checks until their inputs and live read permissions can be safely automated. Do not convert a preflight result into approval. |
| `jobs/state-backup/` | Deployed backup service implementation. | Keep as application code, not as a GitHub workflow. HCP read-only and Azure add-only boundaries remain separate from CI. |
| HCP Terraform VCS integration | Associates workspace working directories and branches with runs and commit status. | Restrict triggers to approved platform roots. Make path filters explicit for each workspace; keep `auto-apply` off and require the owner to confirm every exact apply plan. |

The target automation boundary is:

```text
Application/platform PR
  └─ GitHub Actions: offline validation, tests, scans, safe metadata checks
       └─ merge to protected main
            └─ HCP Terraform GitHub App/VCS: workspace-specific remote plan
                 └─ owner reviews exact plan and confirms apply in HCP
```

Do not create an Actions job that runs `terraform apply` against Azure or
confirms HCP runs. Do not use a merged PR or green speculative status as apply
authorization. If read-only scheduled checks move to Actions, use a dedicated
read-only credential, `workflow_dispatch` for recovery, strict output
sanitization, and no access to private app inventory in this public repo.

### Naming

“Pilot” remains widespread in current documentation and identifiers, including
the HCP project, Entra app display-name prefix, management group, Log Analytics
workspace, tags, state-backup paths, Terraform addresses, and runbooks. Some are
historical labels; others may be live names or state keys. A text replacement
would be unsafe.

Approved direction: use **Azure platform** for the ongoing platform/HCP project
concept, with `azure-platform` as the target HCP project name. Use
**non-production**, **production**, and **platform** for workload and
management-group scopes. Keep “pilot” only when describing the historical
bootstrap phase.

Use a staged, reversible approach:

1. Update conceptual language, docs, issue templates, and new-resource naming
   first; do not change deployed identifiers.
2. Inventory every HCP project/workspace, OIDC subject, app registration,
   backup path, policy assignment, resource group, monitor, workflow, and
   external reference tied to old names.
3. Decide per identifier whether it can be renamed in place, should remain as a
   compatibility alias, or needs a parallel replacement and migration.
4. For HCP project/workspace or OIDC changes, preserve old trust until new
   bindings are verified and tested. For immutable Azure names or backup object
   paths, keep historical data readable and use a new canonical destination.
5. Move one boundary at a time with reviewed plans, state-address preservation
   or explicit imports/moved blocks, a backout window, and owner-approved apply.

No live identifier changes are authorized by this report.

### Subscription, resource-group, and app placement

The code models platform and workload management groups and the registry lists
app/environment resource-group names. The public registry uses placeholder
subscription bindings and is not authoritative proof of live placement. App
infrastructure is maintained in app repositories; this repo's
`workload-baseline` module is available but existing roots need not be migrated
just to adopt the module.

Approved placement rules:

| Workload | Target boundary | Decision rule |
| --- | --- | --- |
| Governance, HCP administration, monitoring, backup | Platform-owned HCP workspaces and platform subscription/resource groups, separated by state and role. | Keep platform lifecycle independent from app retirement. Backup storage remains isolated; do not infer coverage from project visibility. |
| Low-risk development | Shared non-production subscription may be used; one app/environment resource group and one HCP workspace/state per app/environment. | Only after effective policy, inherited RBAC, quotas, budget attribution, and recovery coverage are verified. Keep app teams scoped to their own group. |
| Production | Dedicated subscription per production boundary as the default; app/environment resource group and HCP workspace/state remain separate. | Require owner, budget, policy, identity, monitoring, and recovery approval before onboarding. |
| Confidential/restricted or high-blast-radius | Dedicated subscription and isolated network/data design. | Never rely on public registry metadata. Use private intake/inventory and stronger access/retention controls. |
| Staging/test | Not yet a universal rule. | Treat as non-production only after data classification and production-like dependencies are assessed; a label alone does not determine isolation. |

Do not share an app resource group with another workload or platform service by
default. Keep cross-app dependencies explicit and separately owned. Where a
resource must live outside the app's primary region or resource group, record
the reason, policy exception, cost owner, and lifecycle behavior.

Before moving any subscription or resource:

- read effective management-group ancestry, policy assignments/exemptions,
  deny assignments, and inherited/direct RBAC at source and destination;
- verify required providers, quotas, budget and monitoring ownership, and
  cross-resource permissions;
- determine whether the move changes resource IDs, state addresses, DNS,
  identity trust, diagnostics, or data residency;
- stage any policy promotion in audit mode where possible and validate with
  non-creating ARM validation; and
- prepare an explicit rollback/migration plan and obtain approval for the exact
  HCP plan.

### Onboarding and offboarding

Keep the application repository as the owner of app code and environment
Terraform roots. Keep the platform repository responsible for shared policy,
HCP administration, reusable modules, public-safe catalogue rules, and
platform-level operations. Keep secrets and private workload inventory out of
public Git.

Recommended onboarding contract:

1. App PR adds `.landing-zone.json`, `infra/<environment>/`, tests, and
   workload-specific documentation.
2. CI validates marker/schema, seven required tags, provider lockfiles,
   region/policy assumptions, module pinning, tests, and secret safety.
3. Platform review decides subscription/resource-group placement, classification,
   role profiles, HCP project/workspace mapping, backup/monitor enrollment,
   budgets, and exceptions.
4. HCP workspace is connected to the app repository with an explicit working
   directory and trigger path; `auto_apply` remains false.
5. Owner reviews and confirms the exact first apply in HCP; live validation
   confirms policy, access, diagnostics, budget, and backup coverage.
6. Registry state changes only after evidence supports the corresponding
   onboarding stage.

Offboarding should begin with a read-only dependency and state preflight. Stop
new runs, resolve locks, retain backups and logs according to policy, inventory
external data and identities, remove app resources only through a reviewed
plan, then retire HCP and registry entries. Shared platform roots must never be
destroyed as a shortcut.

## Prioritized roadmap

The [platform review checklist](platform-operations.md) now covers CAF review
roles, workspace triggers, the apply procedure and environment acceptance.
The table below preserves the original priorities. Naming and placement
decisions are recorded in ADRs [0007](adr/0007-azure-platform-naming.md) and
[0008](adr/0008-subscription-and-resource-group-placement.md). Live evidence
and changes to enforcement remain separate work.

| Priority | Stage | Work | Exit criteria |
| --- | --- | --- | --- |
| P0 | Decide | Owner chooses canonical Azure platform/HCP project naming, confirms the placement rules above, and confirms that HCP remains the only apply runner. | Decisions recorded in an ADR; no live change implied. |
| P0 | Verify current posture | Read-only inventory of subscriptions and management-group ancestry, effective policy and RBAC, HCP project/workspaces/auto-apply/VCS/path triggers, backup targets, and recent backup/alert results. | Timestamped evidence and coverage/permission limits recorded privately; public report contains no IDs or private names. |
| P1 | CAF documentation | Replace the README's pilot-first navigation with a CAF-first overview; add a CAF design-area mapping and update stale “proposed”/“pilot” statements where repository code or approved evidence now differs. | Every CAF design area has an owner, current decision, gap, and next review; current-state facts link to source. |
| P1 | Subscription/RG model | Apply the accepted placement ADR to new workload requests; verify live scope and exception controls before changing existing placement. | New app requests can be classified consistently; existing resources remain unchanged until exact plans are reviewed. |
| P1 | HCP/GitHub workflow | Document the end-to-end PR/HCP run/apply lifecycle and standard workspace trigger settings; verify branch protections and required status checks. | No duplicate apply runner; every workspace has path boundaries; auto-apply is false; exact human confirmation remains required. |
| P2 | Automation simplification | Measure script use and duplication; consolidate shared registry utilities; prototype a public-only issue-to-PR scaffold workflow if it reduces operator steps. | Script inventory has a named owner and disposition; automation makes a reviewed PR only and cannot apply. |
| P2 | Naming migration design | Produce an identifier dependency table and per-resource rename/replacement plan for the approved target name. | Every state, OIDC, backup, policy, monitor, and compatibility dependency has a migration/backout plan. |
| P2 | Operational acceptance | Define onboarding/offboarding acceptance gates, ownership, policy evidence, backup enrollment, restore verification, alert response, and cost review. | New environment checklist has testable evidence and does not treat static checks as live proof. |

## Owner decisions and verification still required

The owner approved these architecture defaults on 2026-12-27:

1. Use **Azure platform** as the ongoing term and `azure-platform` as the target
   HCP project name. This does not authorize an immediate live rename.
2. Allow shared non-production for low-risk development only when required
   isolation checks pass; use dedicated subscriptions by default for production
   and confidential/restricted workloads.
3. Decide staging and test placement per workload based on classification,
   dependencies, exposure, recovery, and cost rather than the environment label.

4. The platform owner (`@erritum`) is accountable for HCP workspace changes,
   backup coverage and monitoring throughout the workspace lifecycle.
   Workload owners verify their own applications. Follow the
   [handoff checklist](platform-operations.md#workspace-handoff).

Still to decide:

5. Which read-only checks may use GitHub Actions secrets, and which must remain
   operator-invoked/private?

## Acceptance criteria for this review

- [x] Current repository architecture and automation boundaries are summarized
      with file-level evidence.
- [x] Target CAF-first principles, placement rules, and onboarding/offboarding
      flow are proposed.
- [x] Naming and infrastructure migrations are staged; no live changes are
      authorized.
- [x] Roadmap priorities and unresolved owner decisions are explicit.
- [x] Owner reviewed and approved the naming and placement architecture
      defaults; live migration remains separately gated.
- [ ] Read-only live-state verification is completed privately before making
      claims about actual policy inheritance, backup coverage, run health, or
      current resource placement.

## References

- [CAF Azure landing-zone design areas](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-areas)
- [CAF resource organization](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/resource-org)
- [CAF governance](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/governance)
- [CAF platform automation and DevOps](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/platform-automation-devops)
- [CAF Azure landing-zone architecture](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/)
- [Repository issue #76](https://github.com/erritum-poc-ai/landing-zone-azure/issues/76)
