#!/usr/bin/env python3
"""Validate registry/repos.yaml and render registry/catalogue.md.

Uses only the Python standard library so CI and local checks need no extra
packages.

Usage:
  python3 registry/scripts/render_catalogue.py           # regenerate catalogue.md
  python3 registry/scripts/render_catalogue.py --check   # fail if catalogue.md is stale
"""

from __future__ import annotations

import argparse
import pathlib
import re
import unicodedata
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
REGISTRY_PATH = REPO_ROOT / "registry" / "repos.yaml"
CATALOGUE_PATH = REPO_ROOT / "registry" / "catalogue.md"

EXPECTED_ORG = "erritum-poc-ai"
DEFAULT_AZURE_REGION = "australiaeast"
PUBLIC_SUBSCRIPTION_PLACEHOLDER = "REPLACE_ME_SUBSCRIPTION_ID"
PUBLIC_ALIAS_PLACEHOLDER = "REPLACE_ME_SUBSCRIPTION_ALIAS"

ALLOWED_ENVS = {"dev", "staging", "prod", "sandbox"}
ALLOWED_CLOUDS = {"aws", "azure", "gcp"}
ALLOWED_STATUSES = {"active", "EXAMPLE", "archived"}
ONBOARDING_STAGES = {
    "planned",
    "registered",
    "provisioned",
    "validated",
    "live",
    "retired",
}
ALLOWED_CLASSIFICATIONS = {"public", "internal", "confidential", "restricted"}

SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
GUID_RE = re.compile(
    r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    re.IGNORECASE,
)
EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
OWNER_RE = re.compile(r"^@erritum-poc-ai/[a-z0-9][a-z0-9-]*$")
TOP_KEYS = {"schema_version", "org", "repos"}
REPO_KEYS = {"repo", "status", "cloud", "owner", "cost_centre", "data_classification", "primary_region", "environments"}
ENV_KEYS = {"name", "onboarding_stage", "subscription_alias", "subscription_id", "resource_group", "workspace"}
APPROVED_STAGES = {"registered", "provisioned", "validated", "live"}


def _unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        return value[1:-1]
    return value


def _split_kv(text: str, line_no: int) -> tuple[str, str]:
    if ":" not in text:
        raise ValueError(f"Line {line_no}: expected 'key: value' mapping")
    key, _, val = text.partition(":")
    key = key.strip()
    if not key:
        raise ValueError(f"Line {line_no}: empty mapping key")
    return key, _unquote(val)


def parse_registry_yaml(text: str) -> dict[str, Any]:
    """Deterministic stdlib parser for the registry/repos.yaml subset."""
    data: dict[str, Any] = {}
    seen_top: set[str] = set()
    current_repo: dict[str, Any] | None = None
    current_env: dict[str, Any] | None = None
    in_repos = False
    in_envs = False

    def put_unique(mapping: dict[str, Any], key: str, val: str, line_no: int) -> None:
        if key in mapping:
            raise ValueError(f"Line {line_no}: duplicate key {key!r}")
        mapping[key] = val

    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        if "\t" in raw_line:
            raise ValueError(f"Line {line_no}: tabs are not allowed in YAML indentation")
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = len(raw_line) - len(raw_line.lstrip(" "))

        if indent == 0:
            in_envs = False
            current_repo = None
            current_env = None
            key, val = _split_kv(stripped, line_no)
            if key in seen_top:
                raise ValueError(f"Line {line_no}: duplicate key {key!r}")
            seen_top.add(key)
            if key == "repos":
                if val:
                    raise ValueError(f"Line {line_no}: repos must be a block list")
                data["repos"] = []
                in_repos = True
            else:
                in_repos = False
                data[key] = val
            continue

        if in_repos and indent == 2 and stripped.startswith("- "):
            in_envs = False
            current_env = None
            key, val = _split_kv(stripped[2:], line_no)
            current_repo = {key: val}
            data["repos"].append(current_repo)
            continue

        if in_repos and current_repo is not None and indent == 4:
            key, val = _split_kv(stripped, line_no)
            if key == "environments":
                if "environments" in current_repo:
                    raise ValueError(f"Line {line_no}: duplicate key 'environments'")
                if val:
                    raise ValueError(f"Line {line_no}: environments must be a block list")
                current_repo["environments"] = []
                in_envs = True
            else:
                in_envs = False
                put_unique(current_repo, key, val, line_no)
            continue

        if in_envs and current_repo is not None and indent == 6 and stripped.startswith("- "):
            key, val = _split_kv(stripped[2:], line_no)
            current_env = {key: val}
            current_repo["environments"].append(current_env)
            continue

        if in_envs and current_env is not None and indent == 8:
            key, val = _split_kv(stripped, line_no)
            put_unique(current_env, key, val, line_no)
            continue

        raise ValueError(f"Line {line_no}: unexpected indentation or structure")

    data.setdefault("repos", [])
    return data


def load_registry(path: pathlib.Path) -> dict[str, Any]:
    return parse_registry_yaml(path.read_text(encoding="utf-8"))


def _check_public_value(errors: list[str], label: str, value: Any) -> None:
    if isinstance(value, str) and GUID_RE.search(value):
        errors.append(f"{label}: GUID-like value is not allowed in the public registry")
    if isinstance(value, str) and EMAIL_RE.search(value):
        errors.append(f"{label}: email address is not allowed in the public registry")


def _unsafe_scalar(value):
    if isinstance(value, dict):
        return any(_unsafe_scalar(k) or _unsafe_scalar(v) for k, v in value.items())
    if isinstance(value, list):
        return any(_unsafe_scalar(item) for item in value)
    return isinstance(value, str) and any(unicodedata.category(c) in {"Cc", "Cf", "Zl", "Zp"} for c in value)


def validate_registry(
    data: dict[str, Any],
    *,
    public: bool = False,
    selected_region: str | None = DEFAULT_AZURE_REGION,
) -> list[str]:
    errors: list[str] = []
    if _unsafe_scalar(data):
        return ["Registry contains unsafe control or format characters"]
    if set(data) - TOP_KEYS:
        errors.append("Unexpected top-level registry key(s)")
    if data.get("org") != EXPECTED_ORG:
        errors.append(f"Expected org '{EXPECTED_ORG}', got {data.get('org')!r}")
    if data.get("schema_version") != "1.0":
        errors.append(f"Expected schema_version '1.0', got {data.get('schema_version')!r}")

    repos = data.get("repos")
    if not isinstance(repos, list):
        return ["'repos' must be a list"]

    seen_repos: set[str] = set()
    all_subscriptions: list[tuple[str, str, str]] = []

    for idx, repo in enumerate(repos):
        if not isinstance(repo, dict):
            errors.append(f"repo index {idx}: entry must be a mapping")
            continue

        name = str(repo.get("repo", f"<index {idx}>"))
        if set(repo) - REPO_KEYS:
            errors.append(f"{name}: unexpected field(s)")
        if not SLUG_RE.fullmatch(name):
            errors.append(f"{name}: invalid repo slug")
        if name in seen_repos:
            errors.append(f"Duplicate repo entry: {name}")
        seen_repos.add(name)

        if repo.get("status") not in ALLOWED_STATUSES:
            errors.append(f"{name}: invalid status {repo.get('status')!r}")
        if repo.get("cloud") not in ALLOWED_CLOUDS:
            errors.append(f"{name}: invalid cloud {repo.get('cloud')!r}")
        if repo.get("data_classification") not in ALLOWED_CLASSIFICATIONS:
            errors.append(
                f"{name}: invalid data_classification {repo.get('data_classification')!r}"
            )
        for req in ("owner", "cost_centre", "primary_region"):
            if not repo.get(req):
                errors.append(f"{name}: missing required field '{req}'")
            elif public:
                _check_public_value(errors, f"{name}.{req}", repo.get(req))
        if public and isinstance(repo.get("owner"), str) and not OWNER_RE.fullmatch(repo["owner"]):
            errors.append(f"{name}.owner: use an erritum-poc-ai team handle in the public registry")
        if (
            selected_region
            and repo.get("cloud") == "azure"
            and repo.get("primary_region") != selected_region
        ):
            errors.append(
                f"{name}: Azure primary_region must match '{selected_region}'"
            )

        envs = repo.get("environments") or []
        if not envs:
            errors.append(f"{name}: must declare at least one environment")

        seen_envs: set[str] = set()
        for env in envs:
            if not isinstance(env, dict):
                errors.append(f"{name}: environment entry must be a mapping")
                continue

            env_name = env.get("name")
            if set(env) - ENV_KEYS:
                errors.append(f"{name}/{env_name}: unexpected field(s)")
            if env_name not in ALLOWED_ENVS:
                errors.append(f"{name}: invalid environment {env_name!r}")
            if env_name in seen_envs:
                errors.append(f"{name}: duplicate environment {env_name!r}")
            seen_envs.add(str(env_name))

            stage = env.get("onboarding_stage")
            if (repo.get("status") == "active" or stage is not None) and stage not in ONBOARDING_STAGES:
                errors.append(f"{name}/{env_name}: invalid or missing onboarding_stage")

            for req in ("subscription_alias", "subscription_id", "resource_group", "workspace"):
                val = env.get(req)
                if not val:
                    errors.append(f"{name}/{env_name}: missing required field '{req}'")
                elif req == "workspace" and (not isinstance(val, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", val)):
                    errors.append("Invalid workspace name")
                elif public:
                    _check_public_value(errors, f"{name}/{env_name}.{req}", val)

            if public:
                if env.get("subscription_id") != PUBLIC_SUBSCRIPTION_PLACEHOLDER:
                    errors.append(
                        f"{name}/{env_name}: use {PUBLIC_SUBSCRIPTION_PLACEHOLDER} in the public registry"
                    )
                if env.get("subscription_alias") != PUBLIC_ALIAS_PLACEHOLDER:
                    errors.append(
                        f"{name}/{env_name}: use {PUBLIC_ALIAS_PLACEHOLDER} in the public registry"
                    )

            sub_id = str(env.get("subscription_id", "")).strip().lower()
            if sub_id and not sub_id.startswith("replace_me"):
                all_subscriptions.append((sub_id, str(env_name), f"{name}/{env_name}"))

    # Enforce dedicated production subscriptions against every other environment.
    by_sub: dict[str, list[tuple[str, str]]] = {}
    for sub_id, env_name, label in all_subscriptions:
        by_sub.setdefault(sub_id, []).append((env_name, label))
    for entries in by_sub.values():
        if len(entries) > 1 and any(env_name == "prod" for env_name, _ in entries):
            labels = ", ".join(label for _, label in entries)
            errors.append(
                f"Production subscription must be dedicated; shared by {labels}"
            )

    return errors


def render_markdown(data: dict[str, Any]) -> str:
    repos = data.get("repos", [])
    lines: list[str] = [
        "# Azure Landing Zone Registry Catalogue",
        "",
        "<!-- AUTO-GENERATED from registry/repos.yaml by registry/scripts/render_catalogue.py. Do not edit by hand. -->",
        "",
        f"- **Organisation:** `{data.get('org', EXPECTED_ORG)}`",
        f"- **Schema Version:** `{data.get('schema_version', '1.0')}`",
        f"- **Tracked Public Repositories:** `{len(repos)}`",
        "",
        "> `status: active` denotes a tracked entry, not a live Azure deployment. See `Onboarding stage` below.",
        "> Private repositories and real subscription/tenant bindings are stored in the private inventory.",
        "",
        "## Repository Summary",
        "",
        "| Repo | Status | Cloud | Owner | Cost Centre | Classification | Region | Environments |",
        "| --- | --- | --- | --- | --- | --- | --- | --- |",
    ]

    for repo in repos:
        env_list = ", ".join(f"`{e['name']}`" for e in repo.get("environments", []))
        lines.append(
            f"| `{repo['repo']}` | **{repo['status']}** | `{repo['cloud']}` | "
            f"`{repo['owner']}` | `{repo['cost_centre']}` | `{repo['data_classification']}` | "
            f"`{repo['primary_region']}` | {env_list} |"
        )

    lines.extend(
        [
            "",
            "## Environment & Workspace Map",
            "",
            "| Repo | Env | Onboarding stage | Subscription Alias | Subscription ID | Resource Group | HCP Workspace |",
            "| --- | --- | --- | --- | --- | --- | --- |",
        ]
    )

    for repo in repos:
        for env in repo.get("environments", []):
            lines.append(
                f"| `{repo['repo']}` | `{env['name']}` | `{env.get('onboarding_stage', '—')}` | "
                f"`{env['subscription_alias']}` | `{env['subscription_id']}` | "
                f"`{env['resource_group']}` | `{env['workspace']}` |"
            )

    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Validate registry/repos.yaml and render registry/catalogue.md"
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify catalogue.md is up-to-date without modifying it",
    )
    parser.add_argument(
        "--registry",
        type=pathlib.Path,
        default=REGISTRY_PATH,
        help="Path to repos.yaml (defaults to registry/repos.yaml)",
    )
    parser.add_argument(
        "--private",
        action="store_true",
        help="Validate a private inventory (allows real subscription IDs and aliases)",
    )
    args = parser.parse_args()

    try:
        data = load_registry(args.registry)
    except (OSError, ValueError) as exc:
        print(f"ERROR: failed to load registry: {exc}", file=sys.stderr)
        return 1

    errors = validate_registry(
        data,
        public=not args.private,
        selected_region=DEFAULT_AZURE_REGION,
    )
    if errors:
        print("ERROR: registry validation failed:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    if args.private:
        print("OK: private registry is valid.")
        return 0

    rendered = render_markdown(data)

    if args.check:
        if not CATALOGUE_PATH.exists():
            print(
                "ERROR: registry/catalogue.md does not exist. Run render_catalogue.py.",
                file=sys.stderr,
            )
            return 1
        current = CATALOGUE_PATH.read_text(encoding="utf-8")
        if current != rendered:
            print(
                "ERROR: registry/catalogue.md is out of date with registry/repos.yaml. "
                "Run `python3 registry/scripts/render_catalogue.py`.",
                file=sys.stderr,
            )
            return 1
        print("OK: registry/repos.yaml valid and registry/catalogue.md is up-to-date.")
        return 0

    CATALOGUE_PATH.write_text(rendered, encoding="utf-8", newline="\n")
    print(f"Rendered {CATALOGUE_PATH} ({len(data.get('repos', []))} repos).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
