#!/usr/bin/env python3
"""Check an app repo's .landing-zone.json marker against a local authoritative registry.

Performs no network or cloud API calls.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys
from typing import Any

from render_catalogue import (
    ALLOWED_ENVS,
    APPROVED_STAGES,
    DEFAULT_AZURE_REGION,
    load_registry,
    validate_registry,
)

PLATFORM = "erritum-poc-ai/landing-zone-azure"
EXPECTED_CLOUD = "azure"
REQUIRED_MARKER_FIELDS = {
    "schema_version",
    "platform",
    "cloud",
    "workload",
    "environments",
}
SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")


def check(marker: Any, registry: dict[str, Any], repository: str) -> None:
    if not isinstance(marker, dict) or set(marker) != REQUIRED_MARKER_FIELDS:
        raise ValueError("Unexpected marker fields")
    if marker["schema_version"] != "1.0" or marker["platform"] != PLATFORM:
        raise ValueError("Unknown marker schema or platform")
    if marker["cloud"] != EXPECTED_CLOUD:
        raise ValueError("Unexpected cloud value")
    slug = marker["workload"]
    if not isinstance(slug, str) or not SLUG_RE.fullmatch(slug):
        raise ValueError("Invalid workload key")
    if repository != f"{registry['org']}/{slug}":
        raise ValueError("Marker does not identify this repository")
    envs = marker["environments"]
    if (
        not isinstance(envs, list)
        or not envs
        or any(not isinstance(e, str) or e not in ALLOWED_ENVS for e in envs)
        or len(envs) != len(set(envs))
    ):
        raise ValueError("Invalid or duplicate environment keys")
    matches = [
        r
        for r in registry["repos"]
        if r["repo"] == slug and r["cloud"] == EXPECTED_CLOUD and r["status"] == "active"
    ]
    if len(matches) != 1:
        raise ValueError("No unique active Azure registry entry")
    expected_envs = {
        e["name"]
        for e in matches[0]["environments"]
        if e.get("onboarding_stage") in APPROVED_STAGES
    }
    if not expected_envs:
        raise ValueError("No approved environments")
    if set(envs) != expected_envs:
        raise ValueError("Marker and approved registry environment keys differ")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--marker", type=Path, required=True)
    parser.add_argument("--registry", type=Path, required=True)
    parser.add_argument(
        "--repository",
        required=True,
        help="Verified owner/repo, for example github.repository in CI",
    )
    parser.add_argument(
        "--private",
        action="store_true",
        help="Validate against a private inventory (allows real subscription IDs)",
    )
    args = parser.parse_args()
    try:
        registry = load_registry(args.registry)
        if validate_registry(
            registry,
            public=not args.private,
            selected_region=DEFAULT_AZURE_REGION,
        ):
            raise ValueError("Registry validation failed")
        marker = json.loads(args.marker.read_text(encoding="utf-8"))
        check(marker, registry, args.repository)
    except (OSError, KeyError, TypeError, ValueError):
        print(
            "Membership check failed; verify the marker, repository identity, and authoritative registry.",
            file=sys.stderr,
        )
        return 1
    print("Membership matches the registry; live deployment is not inferred.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
