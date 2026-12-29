# Per-app Cloudflare resources (`cloudflare-apps`)

Scaffold for centrally managing persistent per-repository Cloudflare resources
(subdomains/custom domains and Zero Trust Access applications), tracking
[#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34).

Both resource maps default to `{}` so this root makes no changes until
populated privately in HCP Terraform.

## Ownership boundary

- **Owned here (`cloudflare-apps`):** persistent per-app DNS records and
  Zero Trust Access application definitions.
- **Owned in [`terraform/cloudflare-shared/`](../cloudflare-shared/):** root
  zone TLS/DNSSEC baselines and shared apex/CAA/email DNS records.
- **Kept outside Terraform:**
  - Ephemeral per-PR preview Workers (created/deleted by CI; protect them with
    a shared Access rule).
  - Worker code bundles (`wrangler deploy`).
  - Runtime Worker secrets (`wrangler secret put`).
  - Access allowlist email addresses and Service Token secrets (keep real
    values in private HCP variables or rotate out-of-band so secrets stay out
    of public Git).

## Safe adoption of existing resources

1. Inventory existing live Cloudflare DNS records and Access applications
   privately.
2. Add temporary Terraform `import {}` blocks so Terraform adopts existing
   resources without disrupting traffic or locking users out.
3. Supply `account_id`, `app_dns_records`, `access_applications`, and the
   scoped `CLOUDFLARE_API_TOKEN` strictly as sensitive HCP workspace variables.
   Keep PR checks offline and credential-free. For refresh on a trusted branch,
   use a dedicated read-only token scoped to the resources in this workspace.
   Access-only deployments need no DNS permissions. Reserve narrowly scoped
   write credentials for a separate trusted deployment context with owner
   approval before credentials are available. Never use a Global API Key.
4. Keep `auto-apply: false` and automatic speculative PR plans disabled;
   confirm the saved plan shows **0 destroys and 0 unintended replacements**
   before owner approval.
5. Remove one-time `import {}` blocks in a follow-up PR and confirm a no-op
   plan.

## Local checks (no Cloudflare credentials)

```sh
terraform -chdir=terraform/cloudflare-apps fmt -check -recursive
terraform -chdir=terraform/cloudflare-apps init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/cloudflare-apps validate
terraform -chdir=terraform/cloudflare-apps test
tflint --chdir=terraform/cloudflare-apps
```
