#!/usr/bin/env python3
"""Generate a self-service Azure landing-zone onboarding bundle (offline only).

Creates no Azure, Entra, Cloudflare, GitHub, or HCP resources and performs no
network calls. Validates inputs strictly so private or sensitive identifiers
cannot slip into public repository files.

Usage:
  python3 scripts/onboard_workload.py \
    --repo stock-compare \
    --envs dev \
    --cost-centre cc-stock-compare \
    --data-classification public \
    --archetype api-container \
    --integrations external-api \
    --output-dir /tmp/lz-onboarding
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
REGISTRY_SCRIPTS = REPO_ROOT / "registry" / "scripts"
if str(REGISTRY_SCRIPTS) not in sys.path:
    sys.path.insert(0, str(REGISTRY_SCRIPTS))

from render_catalogue import (  # noqa: E402
    ALLOWED_CLASSIFICATIONS,
    ALLOWED_ENVS,
    CATALOGUE_PATH,
    DEFAULT_AZURE_REGION,
    EXPECTED_ORG,
    PUBLIC_ALIAS_PLACEHOLDER,
    PUBLIC_SUBSCRIPTION_PLACEHOLDER,
    REGISTRY_PATH,
    load_registry,
    render_markdown,
    validate_registry,
)

SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
COST_CENTRE_RE = re.compile(r"^[a-z0-9][a-z0-9_-]*$")
GUID_RE = re.compile(
    r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    re.IGNORECASE,
)
EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
OWNER_RE = re.compile(r"^@erritum-poc-ai/[a-z0-9][a-z0-9-]*$")

PLATFORM = f"{EXPECTED_ORG}/landing-zone-azure"
DEFAULT_OWNER = f"@{EXPECTED_ORG}/platform"
PUBLIC_CLASSIFICATIONS = {"public", "internal"}

ARCHETYPES: dict[str, dict[str, Any]] = {
    "spa-static": {
        "description": "Static web / SPA frontend with optional edge auth and diagnostics.",
        "rbac_profile": "lz-app-spa-static",
        "azure_services": [
            "Azure Static Web Apps (or private Storage + Front Door)",
            "Log Analytics diagnostic settings",
        ],
        "watchouts": [
            "lz-audit-location denies resources outside australiaeast; Static Web Apps or Front Door need an approved policy rule or exemption.",
            "lz-audit-storage-public denies public Storage static websites; do not enable public blob access.",
        ],
    },
    "api-container": {
        "description": "Stateless HTTP API or web app running on consumption containers.",
        "rbac_profile": "lz-app-api-container",
        "azure_services": [
            "Azure Container Apps",
            "User-assigned Managed Identity",
            "Azure Key Vault (secret read)",
            "Log Analytics diagnostic settings",
        ],
        "watchouts": [
            "Store upstream API tokens in Key Vault and read them via Managed Identity (no static keys in app CI).",
            "Allowlist only required outbound HTTPS FQDN:443 destinations.",
        ],
    },
    "scheduled-job": {
        "description": "Timer/cron ingestion or batch job with private state and alerts.",
        "rbac_profile": "lz-app-scheduled-job",
        "azure_services": [
            "Azure Functions (Flex Consumption) or Container Apps Jobs",
            "Private Storage Account (publicNetworkAccess Disabled)",
            "Azure Key Vault (secret read)",
            "Monitor missing-run alert",
        ],
        "watchouts": [
            "Keep Storage accounts private with HTTPS-only, TLS 1.2+, and shared-key access disabled where supported.",
            "Configure a missing-run alert to avoid silent schedule failures.",
        ],
    },
    "worker-with-db": {
        "description": "Stateful worker or dashboard backed by a database and backups.",
        "rbac_profile": "lz-app-worker-with-db",
        "azure_services": [
            "Azure Container Apps (serve/worker)",
            "Azure Key Vault",
            "Optional Azure Database for PostgreSQL Flexible Server 17",
            "Private Blob Storage container for encrypted backups",
        ],
        "watchouts": [
            "SQLite WAL is unsafe on network shares (Azure Files); refactor state to a managed database or use a single host with encrypted local disk backups.",
            "Azure Database for PostgreSQL Flexible Server has no permanent free tier; confirm budget before provisioning.",
        ],
    },
}

INTEGRATIONS: dict[str, str] = {
    "cloudflare": (
        "Manage zones, DNS, Access apps/policies, and Hyperdrive centrally via Cloudflare "
        "Terraform; give app CI deploy-only Worker tokens (never DNS/Access write or Global API Keys)."
    ),
    "resend": (
        "Keep Resend initially (sender-restricted key in Key Vault, SPF/DKIM/DMARC in central "
        "Cloudflare Terraform, egress allow api.resend.com:443). Switch to ACS Email only when "
        "single-vendor governance justifies a global/AU policy update."
    ),
    "neon": (
        "Keep Neon for v1/free tier (store DB URLs in Key Vault or protected GitHub Environments, "
        "never in Git). Plan Azure DB for PostgreSQL Flexible Server when VNet/Private Link is needed."
    ),
    "external-api": (
        "Keep upstream SaaS/data APIs behind adapter interfaces; store API tokens in Key Vault "
        "via Managed Identity and allowlist only required outbound HTTPS FQDN:443 destinations."
    ),
    "github-app": (
        "Store GitHub App private keys and OAuth secrets in Key Vault with finite rotation dates "
        "and metadata-only expiry alerts. Evaluate Entra ID for human sign-in on internal dashboards."
    ),
}


def isolation_mode(env_name: str, data_classification: str) -> str:
    # Proposal only: actual placement needs a separately reviewed decision.
    if env_name == "prod" or data_classification in {"confidential", "restricted"}:
        return "proposed-dedicated-subscription"
    if env_name in {"dev", "sandbox"}:
        return "proposed-shared-nonprod-rg"
    return "undecided"


def _reject_sensitive(label: str, value: str) -> None:
    if GUID_RE.search(value):
        raise ValueError(f"{label}: GUID-like values are not allowed")
    if EMAIL_RE.search(value):
        raise ValueError(f"{label}: email addresses are not allowed")


def validate_inputs(
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    archetype: str,
    integrations: list[str],
    owner: str,
    public: bool,
) -> list[str]:
    if not SLUG_RE.fullmatch(repo):
        raise ValueError(f"Invalid repo slug: {repo!r}")
    if not COST_CENTRE_RE.fullmatch(cost_centre):
        raise ValueError(f"Invalid cost_centre: {cost_centre!r}")
    _reject_sensitive("repo", repo)
    _reject_sensitive("cost_centre", cost_centre)
    _reject_sensitive("owner", owner)
    if not OWNER_RE.fullmatch(owner):
        raise ValueError("owner must be an erritum-poc-ai team handle")
    if not envs:
        raise ValueError("At least one environment is required")
    if len(envs) != len(set(envs)):
        raise ValueError("Duplicate environment names are not allowed")
    bad_envs = [e for e in envs if e not in ALLOWED_ENVS]
    if bad_envs:
        raise ValueError(f"Invalid environment(s): {', '.join(bad_envs)}")
    if data_classification not in ALLOWED_CLASSIFICATIONS:
        raise ValueError(f"Invalid data_classification: {data_classification!r}")
    if public and data_classification not in PUBLIC_CLASSIFICATIONS:
        raise ValueError(
            "confidential/restricted workloads must use --private and private intake, not the public registry"
        )
    if archetype not in ARCHETYPES:
        raise ValueError(f"Unknown archetype: {archetype!r}")
    bad_integrations = [i for i in integrations if i not in INTEGRATIONS]
    if bad_integrations:
        raise ValueError(f"Unknown integration(s): {', '.join(bad_integrations)}")
    return sorted(set(integrations))


def build_manifest(
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    archetype: str,
    integrations: list[str],
    owner: str,
    region: str = DEFAULT_AZURE_REGION,
) -> dict[str, Any]:
    arch = ARCHETYPES[archetype]
    env_entries = []
    for env in envs:
        ws = f"{repo}-{env}"
        mode = isolation_mode(env, data_classification)
        env_entries.append(
            {
                "name": env,
                "onboarding_stage": "planned",
                "isolation_mode": mode,
                "resource_group": f"rg-{repo}-{env}-aue",
                "hcp_workspace": ws,
                "hcp_working_directory": f"infra/{env}",
                "auto_apply": False,
                "subscription_alias": PUBLIC_ALIAS_PLACEHOLDER,
                "subscription_id": PUBLIC_SUBSCRIPTION_PLACEHOLDER,
                "oidc_subjects": {
                    "terraform_plan": f"organization:<HCP_ORG>:project:<HCP_PROJECT>:workspace:{ws}:run_phase:plan",
                    "terraform_apply": f"organization:<HCP_ORG>:project:<HCP_PROJECT>:workspace:{ws}:run_phase:apply",
                    "github_artifact_deploy": f"repo:{EXPECTED_ORG}/{repo}:environment:{env}",
                },
            }
        )

    return {
        "schema_version": "1.0",
        "platform": PLATFORM,
        "cloud": "azure",
        "org": EXPECTED_ORG,
        "repo": repo,
        "owner": owner,
        "cost_centre": cost_centre,
        "data_classification": data_classification,
        "primary_region": region,
        "archetype": archetype,
        "rbac_profile": arch["rbac_profile"],
        "required_tags": {
            "owner": owner,
            "environment": "<env>",
            "cost-centre": cost_centre,
            "data-classification": data_classification,
            "org": EXPECTED_ORG,
            "repo": repo,
            "managed-by": "terraform",
        },
        "azure_services": arch["azure_services"],
        "integrations": integrations,
        "integration_guidance": {name: INTEGRATIONS[name] for name in integrations},
        "policy_watchouts": arch["watchouts"],
        "environments": env_entries,
    }


def build_marker(repo: str, envs: list[str]) -> dict[str, Any]:
    return {
        "schema_version": "1.0",
        "platform": PLATFORM,
        "cloud": "azure",
        "workload": repo,
        "environments": envs,
    }


def _render_registry_entry(
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    owner: str,
    region: str = DEFAULT_AZURE_REGION,
) -> str:
    lines = [
        f'  - repo: "{repo}"',
        '    status: "active"',
        '    cloud: "azure"',
        f'    owner: "{owner}"',
        f'    cost_centre: "{cost_centre}"',
        f'    data_classification: "{data_classification}"',
        f'    primary_region: "{region}"',
        "    environments:",
    ]
    for env in envs:
        lines.extend(
            [
                f'      - name: "{env}"',
                '        onboarding_stage: "planned"',
                f'        subscription_alias: "{PUBLIC_ALIAS_PLACEHOLDER}"',
                f'        subscription_id: "{PUBLIC_SUBSCRIPTION_PLACEHOLDER}"',
                f'        resource_group: "rg-{repo}-{env}-aue"',
                f'        workspace: "{repo}-{env}"',
            ]
        )
    return "\n".join(lines) + "\n"


def prepare_public_registry(
    registry_path: pathlib.Path,
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    owner: str,
) -> tuple[str, str]:
    # Validate every interpolated scalar even when called outside the CLI.
    validate_inputs(repo=repo, envs=envs, cost_centre=cost_centre,
                    data_classification=data_classification, archetype="api-container",
                    integrations=[], owner=owner, public=True)
    existing = load_registry(registry_path)
    if any(r["repo"] == repo for r in existing.get("repos", [])):
        raise ValueError(f"Repository {repo!r} already exists in {registry_path.name}")

    entry = _render_registry_entry(
        repo=repo,
        envs=envs,
        cost_centre=cost_centre,
        data_classification=data_classification,
        owner=owner,
    )
    original = registry_path.read_text(encoding="utf-8")
    separator = "" if original.endswith("\n\n") else "\n"
    updated_text = original + separator + entry

    # Validate before writing anything back.
    parsed = load_registry_text(updated_text)
    errors = validate_registry(parsed, public=True, selected_region=DEFAULT_AZURE_REGION)
    if errors:
        raise ValueError("Updated registry failed validation: " + "; ".join(errors))

    return updated_text, render_markdown(parsed)


def update_public_registry(
    registry_path: pathlib.Path,
    catalogue_path: pathlib.Path,
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    owner: str,
) -> None:
    updated_text, catalogue = prepare_public_registry(
        registry_path, repo=repo, envs=envs, cost_centre=cost_centre,
        data_classification=data_classification, owner=owner,
    )
    registry_path.write_text(updated_text, encoding="utf-8", newline="\n")
    catalogue_path.write_text(catalogue, encoding="utf-8", newline="\n")


def load_registry_text(text: str) -> dict[str, Any]:
    from render_catalogue import parse_registry_yaml

    return parse_registry_yaml(text)


def _render_readme_section(manifest: dict[str, Any]) -> str:
    env_list = ", ".join(f"`{e['name']}`" for e in manifest["environments"])
    return "\n".join(
        [
            "## Azure landing zone",
            "",
            f"This repository is a proposed candidate `{manifest['repo']}` for the `erritum-poc-ai`",
            f"Azure landing zone (`{manifest['primary_region']}`), with workload archetype",
            f"`{manifest['archetype']}`. Membership and deployment must be verified separately.",
            "",
            f"- **Declared environments:** {env_list}",
            "- **Membership marker:** `.landing-zone.json`",
            "- **Proposed workload Terraform:** `infra/<env>/` (API-only HCP execution and Entra OIDC require separate setup and review)",
            "- **Onboarding guide:** https://github.com/erritum-poc-ai/landing-zone-azure/blob/main/docs/self-service-onboarding.md",
            "- **Public catalogue:** https://github.com/erritum-poc-ai/landing-zone-azure/blob/main/registry/catalogue.md",
            "",
        ]
    )


def _render_hcp_snippet(manifest: dict[str, Any]) -> str:
    lines = [
        f"# Onboarding bootstrap checklist: `{manifest['repo']}`",
        "",
        "Sanitized template — supply real Entra tenant IDs, Azure subscription IDs,",
        "and HCP project names privately in HCP Terraform / the private inventory.",
        "",
        f"- **Archetype / RBAC profile:** `{manifest['archetype']}` (`{manifest['rbac_profile']}`)",
        f"- **Data classification:** `{manifest['data_classification']}`",
        f"- **Cost centre:** `{manifest['cost_centre']}`",
        f"- **Region:** `{manifest['primary_region']}`",
        "",
        "## Workspaces & Entra ID OIDC federation",
        "",
        "| Env | Isolation | Resource Group | HCP Workspace | Auto-apply |",
        "| --- | --- | --- | --- | --- |",
    ]
    for env in manifest["environments"]:
        lines.append(
            f"| `{env['name']}` | `{env['isolation_mode']}` | `{env['resource_group']}` | "
            f"`{env['hcp_workspace']}` | `false` |"
        )
    lines.extend(["", "### Federation subjects", ""])
    for env in manifest["environments"]:
        subj = env["oidc_subjects"]
        lines.extend(
            [
                f"- **`{env['name']}` plan:** `{subj['terraform_plan']}`",
                f"- **`{env['name']}` apply:** `{subj['terraform_apply']}`",
                f"- **`{env['name']}` artifact deploy:** `{subj['github_artifact_deploy']}`",
            ]
        )
    lines.extend(
        [
            "",
            "### Operational enrollment",
            "",
            "- [ ] Enroll HCP workspace(s) in `state-backup` coverage.",
            "- [ ] Use the management root outputs to route diagnostic logs to the workload-only `workload_log_analytics_workspace_id`; never use `platform_log_analytics_workspace_id`; verify cap-alert coverage.",
            "- [ ] Separately review workspace creation, RBAC and platform-approved API runs scoped to `infra/<env>/`.",
            "- [ ] Keep auto-apply and automatic speculative plans disabled; owner approves every exact apply plan.",
            "- [ ] If GitHub OIDC artifact deployment is proposed, separately verify environment branch restrictions and approvals; environment subjects do not encode branches.",
            "- [ ] Record live bindings in the private inventory and update the private operations journal.",
        ]
    )
    if manifest["policy_watchouts"]:
        lines.extend(["", "### Policy & architecture watchouts", ""])
        for item in manifest["policy_watchouts"]:
            lines.append(f"- {item}")
    if manifest["integration_guidance"]:
        lines.extend(["", "### External integrations", ""])
        for name, text in manifest["integration_guidance"].items():
            lines.append(f"- **`{name}`:** {text}")
    lines.append("")
    return "\n".join(lines)


def _render_infra_files(manifest: dict[str, Any], environment: dict[str, Any]) -> dict[str, str]:
    default_env = environment["name"]
    default_ws = environment["hcp_workspace"]
    versions_tf = f"""terraform {{
  required_version = ">= 1.17.0, < 2.0.0"

  cloud {{
    organization = "{EXPECTED_ORG}"

    workspaces {{
      name = "{default_ws}"
    }}
  }}

  required_providers {{
    azurerm = {{
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }}
  }}
}}
"""
    providers_tf = """# Authenticate via Entra ID workload identity federation (OIDC) in HCP Terraform.
# Supply subscription_id and tenant_id via HCP workspace variables, never in Git.
provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  tenant_id       = var.tenant_id
}
"""
    variables_tf = f"""variable "tenant_id" {{
  description = "Entra tenant ID (supplied via HCP Terraform variable, never committed)."
  type        = string
  sensitive   = true
}}

variable "subscription_id" {{
  description = "Target Azure subscription ID (supplied via HCP Terraform variable, never committed)."
  type        = string
  sensitive   = true
}}

variable "environment" {{
  description = "Deployment environment (dev, staging, prod, or sandbox)."
  type        = string
  default     = "{default_env}"
}}

variable "resource_group_name" {{
  description = "Pre-provisioned resource group for this workload environment."
  type        = string
  default     = "rg-{manifest['repo']}-{default_env}-aue"
}}

variable "owner_tag" {{
  description = "Owner tag value (set in HCP Terraform)."
  type        = string
}}

variable "cost_centre" {{
  description = "Cost centre tag value."
  type        = string
  default     = "{manifest['cost_centre']}"
}}

variable "data_classification" {{
  description = "Data classification tag value."
  type        = string
  default     = "{manifest['data_classification']}"
}}

variable "org_tag" {{
  description = "ADR-0006 org tag value."
  type        = string
  default     = "{EXPECTED_ORG}"
}}

variable "repo_tag" {{
  description = "ADR-0006 repo tag value."
  type        = string
  default     = "{manifest['repo']}"
}}

variable "managed_by_tag" {{
  description = "ADR-0006 managed-by tag value."
  type        = string
  default     = "terraform"
}}

locals {{
  required_tags = {{
    owner               = var.owner_tag
    environment         = var.environment
    cost-centre         = var.cost_centre
    data-classification = var.data_classification
    org                 = var.org_tag
    repo                = var.repo_tag
    managed-by          = var.managed_by_tag
  }}
}}
"""
    infra_readme = f"""# `{manifest['repo']}` Azure infrastructure (`infra/`)

Proposed starter scaffold for archetype `{manifest['archetype']}`; RBAC profile `{manifest['rbac_profile']}` is not implemented or approved.

- API-only HCP plans of approved immutable configurations and Entra ID OIDC require separately reviewed setup (`run_phase:plan` / `run_phase:apply`).
- Do **not** store HCP API tokens, tenant IDs, subscription IDs, or static Azure credentials in Git or GitHub Actions secrets.
- Apply `local.required_tags` to every resource deployed into `var.resource_group_name`.
- Keep all Storage accounts private (`allow_nested_items_to_be_public = false`, `public_network_access_enabled = false`, HTTPS-only, TLS 1.2+).
"""
    return {
        "versions.tf": versions_tf,
        "providers.tf": providers_tf,
        "variables.tf": variables_tf,
        "README.md": infra_readme,
    }


def generate_bundle(
    output_dir: pathlib.Path,
    *,
    repo: str,
    envs: list[str],
    cost_centre: str,
    data_classification: str,
    archetype: str,
    integrations: list[str],
    owner: str,
    public: bool = True,
) -> tuple[pathlib.Path, dict[str, Any]]:
    clean_integrations = validate_inputs(
        repo=repo,
        envs=envs,
        cost_centre=cost_centre,
        data_classification=data_classification,
        archetype=archetype,
        integrations=integrations,
        owner=owner,
        public=public,
    )
    manifest = build_manifest(
        repo=repo,
        envs=envs,
        cost_centre=cost_centre,
        data_classification=data_classification,
        archetype=archetype,
        integrations=clean_integrations,
        owner=owner,
    )
    if not public and output_dir.resolve().is_relative_to(REPO_ROOT.resolve()):
        raise ValueError("Private bundles must be generated outside the public repository")
    output_dir.mkdir(parents=True, exist_ok=True)
    bundle_dir = output_dir / repo
    # Never overwrite an existing destination, including symlinks or empty dirs.
    try:
        bundle_dir.mkdir(exist_ok=False)
    except FileExistsError as exc:
        raise ValueError("Bundle destination already exists; choose a fresh output directory") from exc

    (bundle_dir / ".landing-zone.json").write_text(
        json.dumps(build_marker(repo, envs), indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    (bundle_dir / "workload-manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    (bundle_dir / "README-section.md").write_text(
        _render_readme_section(manifest),
        encoding="utf-8",
        newline="\n",
    )
    (bundle_dir / "hcp-onboarding-snippet.md").write_text(
        _render_hcp_snippet(manifest),
        encoding="utf-8",
        newline="\n",
    )
    for environment in manifest["environments"]:
        infra_dir = bundle_dir / "infra" / environment["name"]
        infra_dir.mkdir(parents=True, exist_ok=False)
        for filename, content in _render_infra_files(manifest, environment).items():
            (infra_dir / filename).write_text(content, encoding="utf-8", newline="\n")

    return bundle_dir, manifest


def _parse_csv(raw: str) -> list[str]:
    return [item.strip() for item in raw.split(",") if item.strip()]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, help="Repository slug (lowercase)")
    parser.add_argument("--envs", required=True, help="Comma-separated environments (e.g., dev,staging)")
    parser.add_argument("--cost-centre", required=True, help="Non-sensitive cost-centre tag")
    parser.add_argument("--data-classification", required=True, choices=sorted(ALLOWED_CLASSIFICATIONS))
    parser.add_argument("--archetype", required=True, choices=sorted(ARCHETYPES))
    parser.add_argument("--integrations", default="", help="Comma-separated external integrations")
    parser.add_argument("--owner", default=DEFAULT_OWNER, help="Generic team handle (no emails)")
    parser.add_argument("--output-dir", type=pathlib.Path, required=True, help="Directory for generated bundle")
    parser.add_argument("--update-registry", action="store_true", help="Add public-safe entry to registry/repos.yaml and re-render catalogue.md")
    parser.add_argument("--private", action="store_true", help="Allow confidential/restricted workloads (for private intake only)")
    parser.add_argument("--json", action="store_true", help="Print JSON summary to stdout")
    args = parser.parse_args()

    try:
        if args.private and args.update_registry:
            raise ValueError("Refusing to combine --private with --update-registry on the public repository")
        envs = _parse_csv(args.envs)
        integrations = _parse_csv(args.integrations)
        validate_inputs(repo=args.repo, envs=envs, cost_centre=args.cost_centre,
                        data_classification=args.data_classification, archetype=args.archetype,
                        integrations=integrations, owner=args.owner, public=not args.private)
        if args.update_registry:
            prepare_public_registry(
                REGISTRY_PATH, repo=args.repo, envs=envs, cost_centre=args.cost_centre,
                data_classification=args.data_classification, owner=args.owner,
            )
        bundle_dir, manifest = generate_bundle(
            args.output_dir,
            repo=args.repo,
            envs=envs,
            cost_centre=args.cost_centre,
            data_classification=args.data_classification,
            archetype=args.archetype,
            integrations=integrations,
            owner=args.owner,
            public=not args.private,
        )
        if args.update_registry:
            update_public_registry(
                REGISTRY_PATH,
                CATALOGUE_PATH,
                repo=args.repo,
                envs=envs,
                cost_centre=args.cost_centre,
                data_classification=args.data_classification,
                owner=args.owner,
            )
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if args.json:
        print(
            json.dumps(
                {
                    "bundle_dir": str(bundle_dir),
                    "repo": manifest["repo"],
                    "environments": [e["name"] for e in manifest["environments"]],
                    "rbac_profile": manifest["rbac_profile"],
                    "registry_updated": bool(args.update_registry),
                }
            )
        )
    else:
        print(f"Generated onboarding bundle: {bundle_dir}")
        if args.update_registry:
            print(f"Updated {REGISTRY_PATH} and {CATALOGUE_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
