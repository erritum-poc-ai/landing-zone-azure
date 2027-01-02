# Azure landing zone

Design, infrastructure as code, and runbooks for the `erritum-poc-ai` Azure
landing zone in Australia East (`australiaeast`), managed through HCP Terraform
with phase-specific Entra ID OIDC identities.

## Azure platform operations

Use the [migration checklist](docs/legacy-name-migration.md) to verify existing
workspaces and plan any live name changes.

Start with the [CAF design areas and review checklist](docs/platform-operations.md).
The default HCP project for state backups and the default cost centre for
management, workload smoke and state backups are `azure-platform`.

Before planning an existing deployment, pin the current `cost_centre_tag` and
[backup settings](terraform/state-backup/README.md) in HCP Terraform.
Keep existing OIDC subjects and backup paths until the
[migration checks](docs/adr/0007-azure-platform-naming.md) pass.

| Task | Start here |
| --- | --- |
| Place an environment | [Subscription and resource-group rules](docs/adr/0008-subscription-and-resource-group-placement.md) |
| Onboard a workload | [Self-service onboarding](docs/self-service-onboarding.md) and [stage evidence](docs/platform-operations.md#environment-acceptance) |
| Review a change | [GitHub and HCP run procedure](docs/platform-operations.md#review-and-apply) |
| Investigate drift or retire an environment | [Operations runbook](docs/operations-runbook.md) |
| Investigate a missing backup or recover state | [Backup checks](docs/platform-operations.md#backup-verification) and [restore runbook](docs/state-backup-runbook.md) |

## Architecture and reference material

- **Architecture basis:** Microsoft Cloud Adoption Framework (CAF) is the primary Azure architecture and governance reference; use concise, task-oriented documentation practices where compatible.
- [CAF-first operating-model review and roadmap](docs/operating-model-review.md)
- [ADR-0007: Azure platform naming and migration](docs/adr/0007-azure-platform-naming.md) (accepted direction; live renames separately gated)
- [ADR-0008: Subscription and resource-group placement](docs/adr/0008-subscription-and-resource-group-placement.md) (accepted direction; live moves separately gated)
- [Platform foundation design (Phase 1)](docs/foundation-design.md)
- [Bootstrap design and runbook](docs/bootstrap.md)
- [Initial subscription placement](docs/subscription-placement.md)
- [Platform operations runbook](docs/operations-runbook.md) (onboarding, offboarding, drift, rollback)
- [State backup design](docs/state-backup-design.md) and [restore runbook](docs/state-backup-runbook.md)
- [Architecture decision records](docs/adr/)
- [Automated testing and security checks](docs/security-testing.md) and [permission regressions](docs/permission-regressions.md)
- [Workload registry](registry/README.md) ([public catalogue](registry/catalogue.md)) and [app-repo marker example](examples/app-repo/landing-zone.example.json)
- [Self-service workload onboarding](docs/self-service-onboarding.md) ([ADR-0005](docs/adr/0005-self-service-workload-onboarding.md)) and [onboarding scaffolder](scripts/onboard_workload.py)
- [Governance policy scope, tagging, and FinOps (accepted direction)](docs/adr/0006-governance-policy-and-finops.md)
- [Deployment plan: `stock-compare` (`dev`)](docs/stock-compare-dev.md)
- Tracking issues: [landing-zone rollout (#1)](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1) · [state backups (#7)](https://github.com/erritum-poc-ai/landing-zone-azure/issues/7) · [org onboarding scaffold (#34)](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34)

## Resolving deployed names

**Initial non-production** refers to the original management group under
`lz-landing-zones`. Verify the governance input `initial_management_group_id`
against the applied group ID and the Azure hierarchy before making placement
or policy changes. Follow the [placement preflight](docs/subscription-placement.md#1-read-only-preflight).

Use the latest applied HCP outputs for resource names and IDs. The management
root provides `management_resource_group_name`, `workload_log_analytics_workspace_id`
and `platform_log_analytics_workspace_id`. The state-backup and workload-smoke
roots provide `backup_resource_group_name` and `workload_resource_group_name`
respectively. Supply the deployed names through [private HCP inputs](docs/legacy-name-migration.md#required-hcp-terraform-inputs).
Test fixtures use synthetic names.

## Terraform roots and jobs

- [Governance](terraform/governance/) defines platform and workload branches, including **Initial non-production**, `lz-nonprod` and `lz-prod` under `lz-landing-zones`. [Policy definitions](terraform/governance/policy.tf) specify six shared Deny rules plus four Deny and two Audit rules at the initial scope.
- [HCP administration](terraform/hcp-admin/) defines projects, workspaces and access. The [workload baseline](terraform/workload-baseline/) supplies reusable environment configuration.
- [`terraform/management/`](terraform/management/): capacity-isolated workload
  (`workload_log_analytics_workspace_id`) and protected platform
  (`platform_log_analytics_workspace_id`) Log Analytics workspaces, Activity Log
  diagnostics, cap alerts, and monthly budget alerts.
- [`terraform/state-backup/`](terraform/state-backup/): isolated backup storage (locked 90-day immutability, default-deny subnet ACL, shared keys off), Key Vault, VNet, Flex Consumption Python 3.13 function app, and 26-hour missing-backup alert.
- [`terraform/cloudflare-shared/`](terraform/cloudflare-shared/) and [`terraform/cloudflare-apps/`](terraform/cloudflare-apps/): inert Cloudflare provider v5 scaffolds for shared zone/DNS baselines and per-app DNS/Access (no live IDs committed).
- [`jobs/state-backup/`](jobs/state-backup/): daily state backup and non-secret settings export job code.
- [`terraform/workload-smoke/`](terraform/workload-smoke/): retired, provider-free verification root. The [standalone example](terraform/workload-smoke-example/) preserves the deployment and tests.
- [`terraform/tag-smoke/`](terraform/tag-smoke/): initial tag-only federation smoke test (retired).

## Guardrails

This repository is not an apply approval. GitHub Actions runs source checks,
mocked Terraform tests, Python unit tests, and static security scans without
Azure or HCP credentials. HCP workspaces must keep `auto-apply` disabled, and
scheduled failures open a generic issue for review. Do not publish tenant or
subscription details, credentials, variable values, state contents, plan
output, storage account names, or private operational inventory here.
