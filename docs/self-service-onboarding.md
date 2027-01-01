# Self-service workload onboarding

**Status: proposed intake and offline scaffolding only.** This does not create
Azure resource groups, subscriptions, identities, role assignments, HCP
workspaces, backups, budgets, Cloudflare resources, or deployments. Workload
archetypes and role-profile names are proposals, not implemented or
pre-approved controls. Follow [ADR-0001](adr/0001-hcp-terraform-and-oidc-execution.md):
a reviewed PR is not apply approval; the owner must approve every exact live
plan separately, and auto-apply and automatic speculative PR plans stay off.

This guide supports [issue #34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34)
and the [proposed ADR-0005](adr/0005-self-service-workload-onboarding.md).

## 1. Request and generate a candidate

Use the **Onboard workload to Azure landing zone** GitHub issue form only for a
confirmed public repository. Private repositories and confidential details
require an approved private intake and inventory; do not put names, live IDs,
email addresses or secrets in this public repository, issue, or CI output.
The script does not verify repository visibility.

```sh
python3 scripts/onboard_workload.py \
  --repo example-app --envs dev \
  --cost-centre cc-example-app --data-classification public \
  --archetype api-container --integrations external-api \
  --output-dir <fresh-temp-directory>
```

The generator refuses an existing destination and writes to
`<fresh-temp-directory>/example-app/`. It produces a candidate marker, a README
snippet, a manifest, a bootstrap checklist, and separate `infra/<env>/` starter
roots. Each root has its own proposed HCP workspace and environment defaults;
none deploys an application. Review all files before copying them. The manifest's
isolation choice and RBAC profile are proposals, not provisioned guarantees.

`--update-registry` optionally adds a planned public entry and re-renders the
catalogue; it does not approve membership. It cannot update an existing repo.
`--private` must be used for confidential/restricted workloads and cannot be
combined with `--update-registry`. Generate private bundles only outside this
public checkout in an approved private location. A failed operation may leave
newly generated files; inspect the output and repository diff before retrying.

## 2. Platform assessment and owner-approved bootstrap

Before any live change, independently review:

1. **Scope and inherited guardrails.** Choose and approve the subscription,
   management group and resource group; compare inherited policies, denies and
   RBAC at the actual target. **Initial non-production** policy does not apply to a subscription
   placed directly under its parent `lz-landing-zones`. Shared dev and dedicated
   production/sensitive subscription patterns are proposals; staging is
   undecided. Check billing, quotas, cost and rollback.
2. **Identities, roles and HCP.** No archetype role profiles are available yet.
   Define and test least-privilege access for the actual target and each phase,
   including linked resources. Review OIDC subjects, HCP team access, state
   backup enrollment, notifications and log delivery. The permission
   regression checklist is not a live RBAC check. Record the plan privately,
   follow applicable change procedures, and obtain approval for the exact
   plan before every live apply.
3. **Application deployment and integrations.** Cloudflare, Neon, Resend and
   other SaaS may be retained or migrated only after an owner, data, cost,
   recovery and secret-handling review. No central Cloudflare Terraform roots
   or automatic integration provisioning are supplied here. If artifact
   deployment through GitHub OIDC is proposed, separately verify the exact
   environment's branch restrictions and approval rules: an environment OIDC
   subject does **not** include a branch. This additional Azure trust path
   needs its own reviewed decision.

## 3. App-repository changes

After the platform design and scope are approved, copy the candidate marker
and appropriate `infra/<env>/` roots into the app repository. Review generated
workspace names, environment inputs and authentication before connecting a
workspace. A local marker or a matching registry entry is not evidence of a
provisioned or live workload. HCP workspace creation, app-team access, any
trusted-branch speculative plans, artifact deployment and automatic operational
coverage are future work, not supplied by this generator.

Use the offline membership check with the appropriate authorized registry as
explained in [registry/README.md](../registry/README.md). Before deployment,
verify real policy inheritance, effective access, monitoring, budget and backup
coverage, and separately approve each live plan. Do not grant broader roles just
to make an apply succeed.
