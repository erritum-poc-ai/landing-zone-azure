# Terraform permission regressions

This document records lessons from a read-only HCP Terraform run-history review
for the `erritum-poc-ai` organization. It does not authorize changing access,
queueing a run, or applying Terraform. Keep subscription IDs, principals, raw
logs, state, plans, signed URLs, and private operational inventory out of Git.

## Review coverage and findings

On 2026-12-22, the HCP organization endpoint returned 34 distinct 2026 runs;
the five workspaces visible to the supplied credential returned 33 of those.
The remaining run was also readable through the organization endpoint, but its
workspace did not appear in the workspace listing. The organization reported
its creation in December 2026. Visibility is limited to that credential and
retained records: neither deleted workspaces nor inaccessible runs can be ruled
out. All 55 available finished or errored plan/apply phase logs for those runs
were read; 13 apply phases were unreachable because the runs did not reach an
apply. This is not a full audit of historic, deleted, or inaccessible data.

- **Management-group read after create:** One apply created a management group,
  then its GET returned `AuthorizationFailed` for
  `Microsoft.Management/managementGroups/read`. A subsequent attempt found the
  existing group outside Terraform state. A successful create permission alone
  is not proof that the apply identity can read the new resource. See the
  reviewed recovery in [PR #8](https://github.com/erritum-poc-ai/landing-zone-azure/pull/8).
- **Cross-scope diagnostics:** A workload-smoke apply returned
  `LinkedAuthorizationFailed`: the diagnostic-setting write was authorized at
  the source, but the linked Log Analytics workspace required
  `Microsoft.OperationalInsights/workspaces/sharedKeys/action`. Verify the
  source and destination separately. A platform-owned root may receive that
  action at its reviewed destination. An identity executing application-owned
  Terraform must be denied it on every shared, platform, audit and backup
  workspace; use platform-owned diagnostics instead.
- **Subscription placement:** Two apply attempts returned `BadRequest` during
  subscription placement and included role-assignment information. The log
  alone does not establish the exact missing grant or guarantee that granting
  role-assignment write would resolve it. Follow the multi-scope checks in
  [pilot-subscription-placement.md](pilot-subscription-placement.md), including
  inheritance and rollback review. A reviewed operator move and import is the
  documented path; do not give Terraform standing role-administration rights.
- **Other causes:** A reserved tag prefix was rejected; an initialization used
  a variable in a context where Terraform disallowed it; a backup plan failed
  its separate-subscription validation; and another backup plan lacked required
  inputs. Existing CI initializes the roots, and mocked tests already cover the
  tag prefix and subscription-isolation regression. Input presence in HCP and
  actual RBAC remain private operational preflight checks.

## Automated checks and their limits

`scripts/permission_preflight.py` compares a **manually prepared, independently
reviewed** evidence checklist against three narrow incident-derived scenarios.
Its unit tests run offline in PR CI, including wrong-principal, wrong-scope,
missing, expected-denial, unknown, wildcard and duplicate cases. Synthetic
fixtures do not inspect deployed RBAC or workspace settings. The Stock Compare
regression assertion covers both workload principals, all four protected
workspace classes, and only `sharedKeys/action`; metadata read is intentionally
outside that negative check.

The checker is deliberately **not an Azure RBAC evaluator**. It cannot validate
the real principal or scope behind an alias, inherited assignments, group
membership, `NotActions`, deny assignments, conditions, policy, identity
federation, provider registration, propagation delays, or the permissions of
other resources in a plan. `confirmed` means only that the input says confirmed;
it is not proof. A passing comparison must never automatically authorize a plan,
apply, or grant. Independently verify effective access and current scope before
an owner approves the exact HCP plan. Treat missing or inaccessible evidence as
unknown and stop; do not run `sharedKeys/action` to test it, since that action
can expose keys. The permissions needed by a new workload require their own
review rather than assuming these three scenarios are complete.

### Using the checklist privately

1. For the exact planned change, independently determine every actual plan and
   apply identity and each actual target scope. Inspect approved read-only
   evidence of effective access, deny assignments, conditions and inheritance;
   escalate if it is incomplete. Confirm prerequisites and propagation at the
   time of the change. Do not copy real IDs or role inventories into this public
   repository.
2. In an approved private location, independently prepare a context JSON file
   with the exact HCP `run_id`, scenario, and the real identity and scope
   bindings. Keep it separate from the evidence file. For example, using only
   synthetic placeholders:

   ```json
   {
     "scenario": "workload-smoke-blob-diagnostics",
     "run_id": "run-example123",
     "principals": {"workload-smoke-apply": "<verified-principal-id>"},
     "scopes": {
       "source-blob-service": "<verified-source-scope>",
       "destination-log-analytics-workspace": "<verified-destination-scope>"
     }
   }
   ```

   Prepare a separate evidence JSON file with `schema_version: 1`, a UTC
   `verified_at` string such as `2026-12-22T12:00:00Z`, and a `context` object
   matching the independently prepared context. Include these assessments:

   ```json
   [
     {
       "principal": "workload-smoke-apply",
       "scope": "source-blob-service",
       "operation": "Microsoft.Insights/diagnosticSettings/write",
       "result": "confirmed"
     },
     {
       "principal": "workload-smoke-apply",
       "scope": "destination-log-analytics-workspace",
       "operation": "Microsoft.OperationalInsights/workspaces/sharedKeys/action",
       "result": "confirmed"
     }
   ]
   ```

   The array belongs in the evidence object's `assessments` field. Use `denied`
   or `unknown` when appropriate, and omit unreviewed items. A wildcard is not
   evidence of an operation. The other scenario, `governance-root-create`, uses
   principal `governance-apply`, scope `new-management-group`, and operation
   `Microsoft.Management/managementGroups/read`.
   The `stock-compare-log-isolation` scenario instead requires
   `sharedKeys/action` to be `denied` for both `stock-compare-plan` and
   `stock-compare-apply` at each of these aliases:

   - `shared-workload-log-analytics-workspace`
   - `platform-log-analytics-workspace`
   - `backup-log-analytics-workspace`
   - `audit-log-analytics-workspace`

   Bind every alias to the exact approved scope in private context, even when
   two roles currently resolve to the same workspace. A workspace name is
   insufficient. Do not add `workspaces/read`: metadata access is not a reusable
   credential and this negative gate does not require its denial.
3. Run `python scripts/permission_preflight.py --scenario
   workload-smoke-blob-diagnostics --context <private-context-file> --evidence
   <private-evidence-file>` from a trusted checkout. Missing, denied, unknown,
   duplicate or malformed assessments block that positive-prerequisite
   comparison. Context mismatch, future timestamps and evidence over 30 minutes
   old also block it. This comparison verifies only that the files match:
   neither the timestamp nor either file is independently authenticated, and
   evidence can become stale immediately if access or the plan changes. Recheck
   actual access and the exact plan before approval. Do not copy private files
   or findings into public CI.

   For Stock Compare, run `python scripts/permission_preflight.py --scenario
   stock-compare-log-isolation --context <private-context-file> --evidence
   <private-evidence-file>`; all eight principal/scope assessments must be
   `denied`.
4. If access is insufficient, stop. A platform identity may receive a separately
   approved narrow grant for the platform-owned diagnostic setting. Do not grant
   `sharedKeys/action` to either application identity. The checklist neither
   creates nor removes any grants.

For live verification, the existing [pilot operations runbook](pilot-operations-runbook.md)
and [state-backup prerequisites](../terraform/state-backup/README.md) remain
separate from this offline comparison. Integrating trustworthy live preflight
into onboarding needs a reviewed identity, authorization model and negative
security tests; it is not implemented here.

## Routine identity isolation

Use `--scenario routine-identity-isolation` with independent evidence of
effective denial at the target resources, including inherited assignments,
wildcards, groups and data actions. Block the run on any unknown result.
Reject every Function write, package pointer update and managed identity
binding change from a routine workspace. Check that the normal plan can
still read the Function and that only an independent release principal can
publish an approved package. Never retrieve secrets to test permissions.
