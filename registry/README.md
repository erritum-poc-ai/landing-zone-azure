# Azure landing zone registry

Tracks which `erritum-poc-ai` repositories are candidates for or onboarded to
the Azure landing zone (`australiaeast`), following issue
[#34](https://github.com/erritum-poc-ai/landing-zone-azure/issues/34).

## Three-layer tracking (no duplicate status sources)

1. **Authoritative registry:** [`repos.yaml`](repos.yaml) (rendered to
   [`catalogue.md`](catalogue.md)) is the **public-safe** declared view. Keep
   private repositories and all real Entra tenant IDs, Azure subscription IDs,
   subscription aliases, storage account names, owner emails, and Cloudflare
   identifiers in the approved private inventory.
2. **Application marker:** Each onboarded app repository adds a
   `.landing-zone.json` file based on
   [`examples/app-repo/landing-zone.example.json`](../examples/app-repo/landing-zone.example.json)
   plus a brief **Azure landing zone** section in its `README.md`. Do not store
   deployment status, credentials, or subscription IDs in a public marker.
3. **Live Azure inventory:** Azure Policy enforces required tags on resource
   groups and resources so Azure Resource Graph can reconcile live resources
   against the authoritative inventory.

Do **not** maintain two independently editable status or stage records for the
same repository: if a private inventory stores live bindings for a public
repository, keep status and `onboarding_stage` authoritative in one source and
reconcile the other during onboarding and retirement reviews.

## Onboarding stages

- `planned` — candidate workload identified; no Azure provisioning authorized.
- `registered` — owner and membership approved.
- `provisioned` — landing-zone scope, OIDC identities, and workspace deployed.
- `validated` — policy, monitoring, backup enrollment, and smoke checks passed.
- `live` — approved deployment serving its intended environment.
- `retired` — no longer operated.

`status: active` means the repository is tracked in the registry; it does not
mean the workload is deployed in Azure.

## Local checks (no Azure or HCP credentials)

```sh
python3 registry/scripts/render_catalogue.py           # regenerate catalogue.md
python3 registry/scripts/render_catalogue.py --check   # fail if stale or invalid
python3 -m unittest discover -s registry/scripts -v
python3 registry/scripts/check_membership.py \
  --marker /path/to/app/.landing-zone.json \
  --registry registry/repos.yaml \
  --repository erritum-poc-ai/<repo>
```

Pass `--private` to `render_catalogue.py` or `check_membership.py` only in an
authorized private session when validating a private inventory with real
subscription IDs. Private validation checks that each `prod` subscription ID is
not shared with any other environment (case-insensitively) without printing the
ID on failure.

`check_membership.py` checks **approved** environments (`registered`,
`provisioned`, `validated`, or `live`). `planned` candidates and `retired`
environments do not pass membership checks.
