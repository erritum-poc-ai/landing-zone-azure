# Azure landing zone foundation design

**Status:** Proposed. This document and its PR do not authorize provisioning,
subscription moves, resource provider registrations, role assignments, or a
Terraform apply.

## Context

The [bootstrap smoke test](bootstrap.md) proved the core execution
boundary: HCP Terraform running against a dedicated Australia East resource
group using separate Entra OIDC plan and apply identities, manual apply
approval (`auto-apply` disabled), and reviewed cleanup.

This document defines **Phase 1 (Platform Foundation)**: establishing the
management group hierarchy, baseline Azure Policy guardrails, central Activity
Log monitoring, budget alerting, and a private-only test workload in the
existing single non-production subscription before expanding to multiple
subscriptions or production workloads.

Where Microsoft and Google guidance differ, follow Microsoft Cloud Adoption
Framework (CAF) guidance.

## Goals and non-goals

### Goals

- Establish a lightweight CAF intermediate management group hierarchy below the
  Tenant Root Group and place the approved initial subscription under the
  **Initial non-production** child group.
- Enforce baseline Azure Policy guardrails at the initial management group scope
  (never at Tenant Root Group), starting in Audit / `DoNotEnforce` mode and
  moving to Deny only after compliance verification.
- Route subscription Activity Logs to a protected platform Log Analytics
  workspace in Australia East with 90-day retention, isolate workload
  diagnostics behind a separate quota, and configure a non-blocking monthly
  Azure Consumption budget alert.
- Prove policy enforcement and diagnostic delivery with a minimal, private-only
  Storage Account in Australia East.
- Maintain strict state, workspace, and identity separation in HCP Terraform
  with manual apply approval on every workspace.

### Non-goals

- Automating subscription vending. Phase 1 uses one initial subscription; the
  later [state backup](state-backup-design.md) uses a second, manually created
  subscription.
- Deploying Hub-Spoke or Virtual WAN networking, Azure Firewall, VPN/ExpressRoute
  gateways, or shared Private DNS Zones.
- Enabling paid Microsoft Defender for Cloud plans or Microsoft Entra PIM
  licensing changes.
- Deploying to Azure from GitHub Actions. GitHub runs
  [source and security checks](security-testing.md) without Azure access.

## Architecture

### Management group hierarchy and scope

```mermaid
flowchart TB
  Root["Tenant Root Group (no baseline policies)"] --> LZRoot["lz-root (Intermediate Root)"]
  LZRoot --> Platform["lz-platform (Reserved for future Platform subscriptions)"]
  LZRoot --> LZs["lz-landing-zones"]
  LZs --> Initial["Initial non-production (initial policy scope)"]
  Initial --> Sub["Approved Non-Production Subscription"]
  Sub --> RGMon["Management resource group (Log Analytics)"]
  Sub --> RGWkld["Smoke test resource group (private storage account)"]
```

### HCP Terraform workspace separation

Each layer uses its own HCP Terraform workspace in the platform project,
its own remote state, and its own pair of Entra OIDC plan/apply service
principals (see [ADR-0001](adr/0001-hcp-terraform-and-oidc-execution.md)).

| Workspace | Working directory | Manages | Scope |
| --- | --- | --- | --- |
| `governance` | `terraform/governance` | Intermediate management groups (`lz-root`, `lz-platform`, `lz-landing-zones`, **Initial non-production**), initial subscription placement, and Azure Policy assignments | Tenant Root (one-time MG parent) & **Initial non-production** |
| `management` | `terraform/management` | Independently capped platform and workload Log Analytics workspaces (`australiaeast`, 90-day retention), platform-owned subscription and Stock Compare diagnostic settings, and monthly budget alert | Initial subscription, `management_resource_group_name`, and approved diagnostic sources |
| `workload-smoke` | `terraform/workload-smoke` | Private-only Storage Account (`australiaeast`, no public access) and storage diagnostic settings to workload Log Analytics | `workload_resource_group_name` only |

Workspaces do not share Terraform state. Only non-secret resource IDs needed
across layers (such as the Log Analytics workspace resource ID for diagnostic
settings) are passed explicitly through reviewed workspace variables.

### GitHub and HCP Terraform run visibility

To correlate GitHub commits with HCP Terraform plans and applies without leaking
sensitive plan output or credentials into this public repository (see
[ADR-0004](adr/0004-github-hcp-run-visibility.md)):

```mermaid
flowchart LR
  PR["Pull Request"] --> GHA["GitHub Actions (offline fmt/validate/test)"]
  PR -->|Merge to main| Main["main commit SHA"]
  Main -->|HCP GitHub App| HCP["HCP Terraform (plan only, auto-apply off)"]
  HCP -->|Commit status + auth link| Main
  HCP -->|Sanitized lifecycle webhook| Ops["Private operations log / alerts"]
  Owner["Owner manual approval"] --> HCP
```

- **Pre-merge (PRs):** GitHub Actions runs offline checks only (`fmt`,
  `validate`, mocked `test`) with `contents: read` and zero cloud/HCP secrets.
  Speculative plans remain disabled for untrusted/fork PRs.
- **Post-merge (`main`):** Each Phase 1 HCP workspace connects via the HCP
  Terraform GitHub App scoped to `main` (`auto-apply: false`), publishing native
  commit status checks (`pending` / `planned` / `applied` / `errored`) directly
  on the commit SHA with an authenticated link to the exact HCP run.
- **Run summaries:** HCP run notifications record commit SHA, workspace, run ID,
  status, and resource change counts (`+add / ~change / -destroy`) in the
  private operations channel — never raw plan output on public GitHub.
- **Optional extension:** If GitHub Deployments / Environments visibility is
  desired later, a `main`-only workflow using a plan-only HCP token (never an
  apply token and never triggered on PRs) can mirror sanitized run statuses into
  GitHub Deployments.

## Identity, RBAC, and bootstrap boundaries

- **Separate plan and apply identities per workspace:** Every workspace uses
  distinct Entra applications with federated credentials bound to exact
  `organization:<ORG>:project:<PROJECT>:workspace:<WS>:run_phase:plan` and
  `…:run_phase:apply` subjects. No client secrets are created.
- **Least privilege:**
  - Plan identities receive read-only roles (`Reader` / `Management Group Reader`
    as required for the workspace scope).
  - Apply identities receive narrowly scoped write roles for their layer only
    (for example, `Resource Policy Contributor` at **Initial non-production**, `Log Analytics
    Contributor` / `Monitoring Contributor` at the management resource group,
    and `Storage Account Contributor` at the workload resource group).
  - Do not grant subscription-wide `Owner` or `User Access Administrator` to
    routine Terraform workspaces.
- **One-time bootstrap prerequisites (operator-performed after separate approval):**
  1. Verify required Azure resource providers are registered in the initial
     subscription (`Microsoft.Management`, `Microsoft.Authorization`,
     `Microsoft.PolicyInsights`, `Microsoft.Insights`,
     `Microsoft.OperationalInsights`, `Microsoft.Consumption`,
     `Microsoft.Storage`).
  2. If the Tenant Root Group hierarchy is not yet initialized, an authorized
     Entra administrator elevates access temporarily to initialize management
     groups and delegate `Management Group Contributor` on the target scope,
     then removes the temporary elevation immediately.
  3. Create the workspace-scoped Entra app registrations, federated credentials,
     and HCP Terraform workspaces with `auto-apply: false` and
     `speculative-enabled: false`.

## Governance and policy rollout

Complete the [subscription placement preflight, move, and import](subscription-placement.md)
before rolling out baseline policy.

Policies are assigned at the **Initial non-production** management group scope (never Tenant
Root Group) in two gated stages (see
[ADR-0003](adr/0003-policy-audit-then-deny-rollout.md)):

1. **Stage A — Audit / `DoNotEnforce`:**
   - **Allowed locations:** `australiaeast` (and `global` only where explicitly
     documented for global ARM resources such as activity log diagnostic
     settings or budgets).
   - **Required tags on resource groups and resources:** `owner`, `environment`,
     `cost-centre`, `data-classification`.
   - **Storage public access restriction:** Audit/deny storage accounts that
     allow public blob access or public network access without an approved
     exemption.
   - Verify compliance results in Azure Policy and confirm zero unintended hits
     on existing bootstrap resources before advancing.
2. **Stage B — Deny (`Default` enforcement):**
   - Switch the verified assignments at **Initial non-production** to enforce.
   - Record Azure Policy evaluation and propagation delays (~15–30 minutes) in
     the rollout runbook.
   - Document any required exemption with scope, owner, rationale, and expiry
     date.

## Observability and cost posture

- **Capacity-isolated Log Analytics workspaces:** Platform-controlled workload
  smoke, baseline routes, and the Stock Compare managed-environment diagnostic
  setting use `workload_log_analytics_workspace_id`; platform, security, and backup-health signals
  use `platform_log_analytics_workspace_id`. Both are deployed in `australiaeast` using
  the `PerGB2018` SKU with **90-day retention** and independent 0.5 GB daily
  caps. Application-controlled identities receive no workspace-key retrieval
  access; the management root owns Stock Compare's cross-scope diagnostic route.
  The ASD Essentials set no retention period; 90 days is the owner's choice.
  Analytics tables include 31 days, so billable tables incur a small retention
  charge beyond that.
- **Activity Logs:** Subscription Activity Log diagnostic setting sends
  Administrative, Security, ServiceHealth, Alert, Policy, and Autoscale events
  to the protected platform workspace. Azure Activity Log ingestion into Log
  Analytics is free of ingestion charges.
- **Budget alerts:** Configure an Azure Consumption budget at the initial
  subscription scope with forecasted and actual threshold notifications (for
  example, 50%, 80%, 100%). Budget alerts notify owners; they do not stop
  spending.
- **Target cost:** Near **$0–$5/month** at initial scale. Paid Defender for Cloud
  plans, Azure Firewall, VPN/ExpressRoute, and VMs remain off.

## Initial workload verification (`workload-smoke`)

After `governance` (in Deny mode) and `management` are verified:

1. **Compliant deployment test:** Plan and (after explicit approval) apply
   `terraform/workload-smoke` to create a private-only Storage Account in
   `australiaeast` (`public_network_access_enabled = false`,
   `allow_nested_items_to_be_public = false`, HTTPS-only, TLS 1.2+, required
   tags applied) with diagnostic settings pointing to the workload Log Analytics
   workspace.
2. **Policy enforcement test:** Verify through a non-applied plan or controlled
   negative test that attempting to deploy a resource in a disallowed region
   (for example, `eastus`) or without required tags is denied by Azure Policy at
   **Initial non-production**.
3. **Observability test:** Confirm the deployment's Activity Log entries and
   Storage diagnostic logs appear in the workload Log Analytics workspace and
   Activity Logs appear in the protected platform workspace.
4. **Offboarding test:** Remove `workload-smoke` via a reviewed plan and confirm
   the workload resource group returns to an empty state without affecting
   `governance` or `management`.

## Alternatives and trade-offs

- **Single subscription vs. two subscriptions now:** Starting with the single
  approved subscription avoids billing-agreement blockers and speeds up
  end-to-end validation while keeping the CAF management group structure ready
  for a dedicated Management subscription later (see
  [ADR-0002](adr/0002-management-group-and-single-subscription.md)).
- **Direct AzAPI/AzureRM vs. AVM modules:** Prefer Azure Verified Modules (AVM)
  where stable, pinned versions fit the minimal scope without pulling in
  unneeded paid resources or overly broad provider permissions; use direct
  pinned `azurerm`/`azapi` resources where narrower permissions or clearer plan
  diffs are needed.

## Open questions for private configuration

Before bootstrapping `management`, the owner supplies these private values
directly in HCP Terraform (never committed to this repository):

1. Monthly budget alert amount and currency (for example, AUD 20).
2. Alert recipient email address(es) for budget notifications.
3. Confirmation of whether to retain or retire the bootstrap resource group and
   the `tag-smoke` workspace once Phase 1 is active.

## References

- [ADR-0001: HCP Terraform remote execution and Entra OIDC](adr/0001-hcp-terraform-and-oidc-execution.md)
- [ADR-0002: Management group hierarchy and single-subscription rollout](adr/0002-management-group-and-single-subscription.md)
- [ADR-0003: Azure Policy audit-first rollout](adr/0003-policy-audit-then-deny-rollout.md)
- [ADR-0004: GitHub and HCP Terraform run visibility](adr/0004-github-hcp-run-visibility.md)
- [Microsoft Cloud Adoption Framework: Azure landing zone](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/)
- [Microsoft: Azure landing zone management group hierarchy](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/design-area/resource-org-management-groups)
