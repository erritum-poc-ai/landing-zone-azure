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
  source and destination separately; avoid granting persistent broad access.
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
reviewed** evidence checklist against two narrow incident-derived requirements.
Its unit tests run offline in PR CI, including wrong-principal, wrong-scope,
missing, denied, unknown, wildcard and duplicate cases. Synthetic fixtures do
not inspect deployed RBAC or workspace settings.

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
review rather than assuming these two scenarios are complete.

### Using the checklist privately

1. For the exact planned change, independently determine the actual apply
   identity and each actual target scope. Inspect approved read-only evidence of
   effective access, deny assignments, conditions and inheritance; escalate if
   it is incomplete. Confirm prerequisites and propagation at the time of the
   change. Do not copy real IDs or role inventories into this public repository.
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
3. Run `python scripts/permission_preflight.py --scenario
   workload-smoke-blob-diagnostics --context <private-context-file> --evidence
   <private-evidence-file>` from a trusted checkout. Missing, denied, unknown,
   duplicate or malformed assessments block comparison. Context mismatch, future
   timestamps and evidence over 30 minutes old also block it. This comparison
   verifies only that the files match: neither the timestamp nor either file is
   independently authenticated, and evidence can become stale immediately if
   access or the plan changes. Recheck actual access and the exact plan before
   approval. Do not copy private files or findings into public CI.
4. If access is insufficient, stop. Propose only a narrowly scoped,
   time-limited grant if necessary, get separate approval, and verify its removal
   after use. The checklist neither creates nor removes any grants.

For live verification, the existing [pilot operations runbook](pilot-operations-runbook.md)
and [state-backup prerequisites](../terraform/state-backup/README.md) remain
separate from this offline comparison. Integrating trustworthy live preflight
into onboarding needs a reviewed identity, authorization model and negative
security tests; it is not implemented here.
