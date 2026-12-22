# Self-service workload onboarding

How an application team in `erritum-poc-ai` gets an Azure landing-zone scope,
Entra ID OIDC identities, an HCP Terraform workspace, and a starter `infra/`
scaffold with minimal platform handoffs (tracking
[#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34), design in
[ADR-0005](adr/0005-self-service-workload-onboarding.md)).

> **Public-repo rule:** Never put private repository names, Entra tenant IDs,
> Azure subscription IDs, Cloudflare zone/account IDs, email allowlists, or
> credentials in this repository or its public issues. Use the private
> inventory and private operations journal for private workloads and live
> bindings.

---

## Three-step self-service flow

### Step 1 — Submit intake & generate the onboarding bundle

1. For **public** repositories, open an issue using the
   **Onboard workload to Azure landing zone** form
   (`.github/ISSUE_TEMPLATE/onboard-workload.yml`). For **private**
   repositories, record the same fields in the private operations journal.
2. Run the offline scaffolder to validate inputs, update `registry/repos.yaml`
   (public repos only), re-render `registry/catalogue.md`, and generate the
   starter files for your app repository:

   ```sh
   python3 scripts/onboard_workload.py \
     --repo <repo-slug> \
     --envs dev \
     --cost-centre cc-<repo-slug> \
     --data-classification public \
     --archetype api-container \
     --integrations external-api \
     --update-registry \
     --output-dir <temp-dir>
   ```

   Use `--private` only in an authorized private session when generating a
   bundle for a private repository or `confidential`/`restricted` workload
   (never combine `--private` with `--update-registry` on this public repo).

   Generated bundle (`<temp-dir>/<repo-slug>/`):
   - `.landing-zone.json` — membership marker for the app repo root.
   - `README-section.md` — `## Azure landing zone` snippet for the app README.
   - `workload-manifest.json` — sanitized onboarding contract (isolation mode,
     RBAC archetype, Entra OIDC subject templates, external integration checklist,
     policy watchouts).
   - `hcp-onboarding-snippet.md` — owner/platform bootstrap checklist with
     placeholders only (no live IDs).
   - `infra/` — starter `azurerm` Terraform consumer (`versions.tf`,
     `providers.tf`, `variables.tf`, `README.md`) with required tags and zero
     static credentials.

3. Open **one PR** in `landing-zone-azure` with the updated
   `registry/repos.yaml` and `registry/catalogue.md` (offline CI validates
   formatting, redaction, and tests automatically).

### Step 2 — One-time platform bootstrap (approved by owner)

After the intake PR merges, the owner performs the single bootstrap pass (recorded
in the private operations journal):

1. **Scope:**
   - `public`/`internal` `dev` (or `sandbox`) → creates resource group
     `rg-<repo>-<env>-aue` inside the **shared non-production subscription**.
   - `prod` or `confidential`/`restricted` → creates or assigns a **dedicated
     Azure subscription** under `lz-landing-zones`.
2. **Identity & workspace:** Creates separate Entra ID OIDC apps for
   `run_phase:plan` (read-only) and `run_phase:apply` (archetype RBAC scoped to
   the target RG/subscription), plus the HCP Terraform `<repo>-<env>` workspace
   using **native GitHub VCS integration** scoped to `infra/` (no HCP API token
   in app GitHub Actions secrets).
3. **Scoped self-service access:** Grants the app team scoped HCP team access to
   manage their `dev`/`staging` workspace. Keeps `auto-apply: false` on `prod`
   and all `landing-zone-azure` workspaces.
4. **Operational wiring:** Enrolls the workspace in `state-backup`, routes
   diagnostics to `log-lz-pilot-aue`, attaches budget alerts, and records live
   bindings in the private inventory.
5. **External integrations (if declared):** Provisions Key Vault secret slots,
   notes any required `cloudflare-shared` DNS/Access records, and records any
   policy exemption with owner, rationale, and expiry date.

### Step 3 — App team owns `infra/` and deploys without static keys

1. Copy the generated `.landing-zone.json`, `README-section.md`, and `infra/`
   into the application repository and open one PR there.
2. Verify membership offline before merging:

   ```sh
   python3 registry/scripts/check_membership.py \
     --marker /path/to/app/.landing-zone.json \
     --registry registry/repos.yaml \
     --repository erritum-poc-ai/<repo-slug>
   ```

3. Once HCP VCS runs are connected, PRs run speculative plans (trusted
   branches only), and merges to `main` trigger saved plans in the app's own
   workspace with Entra OIDC.
4. Deploy application build artifacts from GitHub Actions using Entra OIDC
   pinned to `repo:<org>/<repo>:environment:<env>`, reading target resource
   names/URLs from Azure tags, App Configuration, or Key Vault rather than
   manually copying Terraform outputs into GitHub variables.

---

## Workload archetypes & pre-approved RBAC profiles

| Archetype | Intended workloads | RG-scoped Azure write profile (apply identity) | Key policy & architecture watchouts |
| --- | --- | --- | --- |
| `spa-static` | Static web / SPA frontends | Static Web Apps or private Storage + Front Door/CDN, diagnostics | `lz-audit-location` blocks non-`australiaeast` resources; `lz-audit-storage-public` blocks public Storage static websites. |
| `api-container` | Stateless HTTP APIs & web apps | Container Apps Environment/App, Log Analytics link, Key Vault read, Managed Identity | Use Key Vault + Managed Identity for API tokens; allowlist required outbound HTTPS FQDN:443 destinations. |
| `scheduled-job` | Cron/timer ingestion or batch jobs | Functions (Flex Consumption) or Container Apps Jobs, Storage (private), Key Vault read, Monitor alerts | Keep Storage accounts private (`publicNetworkAccess = "Disabled"`); alert on missed runs. |
| `worker-with-db` | Stateful workers/dashboards with DB | Container Apps (`serve`/`worker`), Key Vault, optional Azure DB for PostgreSQL Flexible Server, immutable backup Blob container | **SQLite WAL is unsafe on network shares (Azure Files).** Refactor to managed Postgres/Blob-leased state or single host with encrypted local disk backups. |

All archetypes include `Reader` for `run_phase:plan`, enforce HTTPS-only /
TLS 1.2+, and require the pilot tags (`owner`, `environment`, `cost-centre`,
`data-classification`).

---

## External integration checklist

| Integration flag | Default landing-zone pattern |
| --- | --- |
| `cloudflare` | Keep DNS/WAF/Zero Trust Access in central Cloudflare Terraform (`cloudflare-shared` / `cloudflare-apps`); give app CI deploy-only Worker tokens (never DNS/Access write). |
| `resend` | Keep Resend initially; store sender-restricted API key in Key Vault; manage SPF/DKIM/DMARC records in central Cloudflare Terraform; allowlist `api.resend.com:443`. |
| `neon` | Keep Neon for v1/free tier; store DB URLs in Key Vault / protected GitHub Environments; migrate to Azure DB for PostgreSQL Flexible Server when VNet/Private Link or SLA requires it. |
| `external-api` | Keep upstream SaaS/data APIs external behind adapter interfaces; store tokens in Key Vault via Managed Identity; allowlist outbound HTTPS FQDN:443 only. |
| `github-app` | Keep GitHub App / OAuth keys in Key Vault with finite rotation cadence and metadata-only expiry alerts; evaluate Entra ID for human SSO on internal dashboards. |

---

## What still requires manual owner approval

Self-service removes routine friction, not governance:

- Creating or assigning a **dedicated `prod` or sensitive subscription**.
- Adding **Azure Policy exemptions** (for example, global/non-`australiaeast`
  services such as Static Web Apps, Front Door, or ACS Email).
- Applying changes to **`landing-zone-azure`** or **`prod` HCP workspaces**.
- Importing or modifying **live Cloudflare DNS/Zero Trust Access** resources.
