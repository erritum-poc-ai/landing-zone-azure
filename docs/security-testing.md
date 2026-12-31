# Automated testing and security checks

GitHub Actions checks source code and runs mocked Terraform tests. It does not
hold Azure or HCP Terraform credentials, download live plans or state, or deploy.
HCP Terraform is the only deployment runner. Auto-apply stays off, and the
owner approves each exact plan in HCP Terraform.

## Checks on pull requests and `main`

| Check | What it covers | What it does not prove |
| --- | --- | --- |
| Terraform format, validate, and TFLint | Formatting, provider schema and Terraform lint rules | Azure permissions or live behavior |
| Mocked `terraform test` | Expected changes and negative cases for each Terraform root; run with synthetic inputs and mocked providers | Live policies, networking, or log delivery |
| [Permission regression tests](permission-regressions.md) | Incident-derived scope and action checklist behavior using synthetic evidence | Actual effective Azure RBAC, federation, deny assignments, propagation, or apply success |
| actionlint and zizmor | GitHub Actions syntax and static workflow security | Safety of every upstream action or runtime dependency |
| Trivy IaC and dependency scan | High and critical IaC misconfigurations and known advisories for supported manifests | Complete advisory coverage for Terraform providers or GitHub Actions |
| Gitleaks | Potential secrets in Git history; findings are not printed to public logs | Absence of all secrets or revocation of past exposures |
| Dependabot | Daily update checks, including weekends, for GitHub Actions and the configured Terraform roots | A vulnerability verdict or permission to auto-merge updates |

Terraform checks and static security scans are also scheduled every five
minutes on the default branch, staggered to avoid starting together. Five
minutes is GitHub Actions' shortest supported interval, not a guaranteed start
time. Each workflow allows only one active scheduled run at a time; a newer
queued run can replace an older queued run. Review failed checks before merging
and make the checks required
through a separately reviewed branch rules change if they are not already
required. For legitimate exceptions, record the finding, narrow scope,
compensating control, owner, and expiry. If an actual secret is detected,
revoke or rotate it and investigate access before addressing Git history.
Add positive and negative mocked tests when adding each Terraform root. The
Dependabot configuration covers direct child directories of `terraform/`.
Keep private identifiers and private evidence out of public CI logs, issues,
comments, and artifacts.

## Upgrade and remediation workflow

- Dependabot checks daily for routine updates to supported Terraform
  dependencies and GitHub Actions. Routine upgrades keep a seven-day release
  cooldown; security updates do not wait for this cooldown or schedule. The
  same PR checks run on these changes, and a person reviews the
  version, changelog, and lock-file changes before merge. Track versions
  embedded in shell commands, action inputs, and HCP workspace settings
  separately; Dependabot does not update all of those pins.
- When a scheduled security check fails, a trusted default-branch job opens one
  generic tracking issue if none is already open. That job can write issues
  only. It does not check out source, read findings, or auto-remediate. Close
  the issue after confirming the fix or recording a time-limited exception.
- Prefer a reviewed dependency upgrade for advisories with a fix. For other
  findings, review a targeted change or risk decision. A real secret exposure
  requires credential rotation; deleting it from Git does not revoke it.
  No finding or dependency update authorizes an automatic merge or apply.

## Plan and runtime testing (future rollout gates)

1. **Plan checks:** Add policy checks in HCP Terraform or another approved
   private environment. Review scope, privilege changes, public exposure, and
   unexpected replacements or deletes. Report only the check outcome publicly;
   neither GitHub Actions nor third-party scanners should receive the plan.
2. **Integration checks:** After an owner-approved apply, use scoped read-only
   checks to verify Azure policy compliance, RBAC boundaries, activity log
   delivery, and private storage settings. Use a private network runner if a
   private endpoint must be tested. Do not expose storage just to test it.
3. **Dynamic application security testing (DAST):** The repository has no web
   application or API to scan. If one is added, use a designated non-production
   endpoint, approved scope and test credentials, and start with passive
   findings and non-destructive security checks. Keep detailed findings private;
   publish at most a check status. Do not target production or shared Azure
   endpoints from this repository.

Before adding runtime automation, approve the target and test boundaries,
runner network placement, read-only permissions, and where evidence is retained.
These gates do not authorize Terraform apply or any live change.
