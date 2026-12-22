# Pilot workload smoke test (`workload-smoke`)

This root implements the Phase 1 `workload-smoke` verification workload defined
in the [pilot design](../../docs/pilot-foundation-design.md):

- Resource group `rg-lz-pilot-workload-smoke-aue` in `australiaeast` with all
  required pilot tags (`owner`, `environment`, `cost-centre`,
  `data-classification`).
- Private-only Storage Account (`StorageV2`, `Standard_LRS`, `australiaeast`)
  with public blob access disabled, public network access disabled, default-deny
  network ACLs, shared key access disabled (Entra-only), HTTPS-only, and TLS
  1.2+.
- Blob diagnostic setting (`diag-blob-to-central-law`) routing `StorageRead`,
  `StorageWrite`, `StorageDelete` logs and `Transaction` metrics to the central
  Log Analytics workspace (`log-lz-pilot-aue`).

`prevent_destroy` is intentionally omitted on this temporary smoke root so the
offboarding test can cleanly remove it via a reviewed destroy plan without
affecting `governance` or `management`.

## Prerequisites for a live plan

- Separately approve and register `Microsoft.Storage` on the pilot subscription
  (currently `NotRegistered`).
- Confirm the three promoted `lz-pilot` Deny policies (`lz-audit-location`,
  `lz-audit-resource-tags`, `lz-audit-rg-tags`) have propagated (~15–30 minutes
  after apply).
- Create dedicated Entra OIDC plan and apply identities for
  `azure-pilot/workload-smoke` with least-privilege RBAC scoped to the pilot
  subscription / `rg-lz-pilot-workload-smoke-aue`.
- Supply `tenant_id`, `subscription_id`, `owner_tag`, `storage_account_name`,
  and `log_analytics_workspace_id` in HCP Terraform only (never in Git). Keep
  `auto-apply: false` and `speculative-enabled: false`.

## Acceptance checks

1. **Compliant deployment:** Owner-approved apply succeeds (`+3 ~0 -0`) and
   `lz-audit-storage-public` evaluates the storage account as `Compliant`.
2. **Negative Deny checks:** Controlled validation or non-applied attempt for a
   disallowed region (`eastus`) or missing required tags is blocked by Azure
   Policy at `lz-pilot`.
3. **Observability:** Activity Log entries and blob diagnostics appear in
   `log-lz-pilot-aue`.
4. **Storage Deny follow-up:** After `lz-audit-storage-public` is verified
   exercised and compliant, promote it to `deny` / `Default` in a separate PR
   in `terraform/governance`.
5. **Offboarding:** Remove `workload-smoke` via a reviewed destroy plan and
   confirm `rg-lz-pilot-workload-smoke-aue` is gone without affecting
   `governance` or `management`.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/workload-smoke fmt -check -recursive
terraform -chdir=terraform/workload-smoke init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/workload-smoke validate
terraform -chdir=terraform/workload-smoke test
tflint --chdir=terraform/workload-smoke
```
