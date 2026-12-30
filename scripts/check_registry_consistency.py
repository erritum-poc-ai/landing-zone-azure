#!/usr/bin/env python3
"""Check that approved entries in registry/repos.yaml match live HCP workspaces.

Compares only public registry entries whose onboarding_stage is in
APPROVED_STAGES (registered, provisioned, validated, live) against either a
live read-only HCP project listing (--project) or an offline JSON array of
workspace names (--workspaces-json). Never prints private workspace names,
credentials, or object IDs.
"""

import argparse
import importlib.util
import json
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]


def _load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def expected_workspaces(registry_data, approved_stages):
    """Return sorted (repo, env, workspace) tuples for approved registry entries."""
    items = []
    for repo in registry_data.get("repos") or []:
        if repo.get("status") == "archived":
            continue
        repo_name = repo.get("repo", "")
        for env in repo.get("environments") or []:
            if env.get("onboarding_stage") in approved_stages:
                items.append((repo_name, env.get("name", ""), env.get("workspace", "")))
    return sorted(items)


def check_consistency(registry_data, approved_stages, visible_workspace_names):
    """Return (ok_list, missing_list) without revealing unrelated/private workspaces."""
    visible = set(visible_workspace_names)
    ok, missing = [], []
    for repo_name, env_name, ws_name in expected_workspaces(registry_data, approved_stages):
        if ws_name in visible:
            ok.append((repo_name, env_name, ws_name))
        else:
            missing.append((repo_name, env_name, ws_name))
    return ok, missing


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", type=Path, default=REPO_ROOT / "registry" / "repos.yaml")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--workspaces-json", type=Path, help="Offline JSON file containing a list of workspace names")
    source.add_argument("--project", help="HCP project name to auto-discover read-only (requires --organization and --token-file)")
    parser.add_argument("--organization", help="HCP organization name (required with --project)")
    parser.add_argument("--token-file", type=Path, help="Local read-only HCP token file (required with --project)")
    args = parser.parse_args(argv)

    reg_mod = _load_module("render_catalogue", REPO_ROOT / "registry" / "scripts" / "render_catalogue.py")
    try:
        registry_data = reg_mod.parse_registry_yaml(args.registry.read_text(encoding="utf-8"))
        errors = reg_mod.validate_registry(registry_data, public=True)
        if errors:
            print("Registry validation failed:", ascii("; ".join(errors)), file=sys.stderr)
            return 2

        if args.workspaces_json:
            names = json.loads(args.workspaces_json.read_text(encoding="utf-8"))
            if not isinstance(names, list) or not all(isinstance(n, str) for n in names):
                raise ValueError("workspaces-json must contain a JSON array of strings")
        else:
            if not args.organization or not args.token_file:
                print("--project requires --organization and --token-file.", file=sys.stderr)
                return 2
            triage = _load_module("hcp_run_triage", REPO_ROOT / "scripts" / "hcp_run_triage.py")
            token = args.token_file.read_text(encoding="utf-8").strip()
            if not token:
                raise ValueError("Token file is empty")
            names = triage.discover_project_workspaces(triage.Hcp(token), args.organization, args.project)
    except Exception:
        print("UNKNOWN: could not load registry or HCP workspace inventory.", file=sys.stderr)
        return 2

    ok, missing = check_consistency(registry_data, reg_mod.APPROVED_STAGES, names)
    for repo_name, env_name, ws_name in ok:
        print(f"OK: {repo_name}/{env_name} -> workspace {ws_name!a} found")
    for repo_name, env_name, ws_name in missing:
        print(f"MISSING: {repo_name}/{env_name} expects workspace {ws_name!a} (not visible)")

    if not ok and not missing:
        print("No approved public entries found in registry.")
        return 0
    if missing:
        print(f"DRIFT DETECTED: {len(missing)} approved registry workspace(s) missing.")
        return 1
    print(f"CONSISTENT: all {len(ok)} approved public registry workspace(s) match.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
