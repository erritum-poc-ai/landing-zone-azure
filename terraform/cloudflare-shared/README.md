# Shared Cloudflare foundation (`cloudflare-shared`)

Scaffold for centrally managing shared Cloudflare zone baselines and shared
apex/email DNS records (tracking
[#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34)).

Both input maps default to `{}` so this root makes no changes until populated
privately in HCP Terraform.

## Ownership boundary

- **Owned here (`cloudflare-shared`):** root zone settings (`ssl = strict`,
  `min_tls_version = 1.2`, `always_use_https = on`,
  `automatic_https_rewrites = on`, `tls_1_3 = on`, DNSSEC) and shared
  apex/CAA/SPF/DKIM/DMARC/verification DNS records (for example, records used
  by Resend).
- **Owned in [`terraform/cloudflare-apps/`](../cloudflare-apps/):** persistent
  per-app DNS records and Zero Trust Access application configurations.
- **Kept outside Terraform (in CI):** ephemeral PR preview Workers, Worker code
  deploys (`wrangler deploy`), and runtime Worker secrets (`wrangler secret put`).

## Safe adoption of existing resources

1. Inventory existing live Cloudflare zone settings and DNS records privately
   using a read-only token or dashboard export.
2. Add temporary Terraform `import {}` blocks (do **not** recreate live DNS
   records or weaken TLS settings).
3. Supply `managed_zones`, `shared_dns_records`, and the scoped
   `CLOUDFLARE_API_TOKEN` (Zone Settings Edit + DNS Edit only — never a Global
   API Key) strictly as sensitive HCP workspace variables.
4. Keep `auto-apply: false`; confirm the saved plan shows **0 destroys and 0
   unintended replacements** before owner approval.
5. Remove one-time `import {}` blocks in a follow-up PR and confirm a no-op
   plan.

## Local checks (no Cloudflare credentials)

```sh
terraform -chdir=terraform/cloudflare-shared fmt -check -recursive
terraform -chdir=terraform/cloudflare-shared init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/cloudflare-shared validate
terraform -chdir=terraform/cloudflare-shared test
tflint --chdir=terraform/cloudflare-shared
```
