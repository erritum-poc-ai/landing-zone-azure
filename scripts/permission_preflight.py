#!/usr/bin/env python3
"""Compare reviewed permission evidence with a private, independently prepared run context.

This does not contact Azure or HCP or determine effective RBAC permissions.
See docs/permission-regressions.md before using its result.
"""

import argparse
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from itertools import product
from pathlib import Path

# Narrow incident-derived checks, not a complete set of prerequisites.
STOCK_COMPARE_WORKLOAD_PRINCIPALS = ("stock-compare-plan", "stock-compare-apply")
STOCK_COMPARE_PROTECTED_WORKSPACES = (
    "shared-workload-log-analytics-workspace",
    "platform-log-analytics-workspace",
    "backup-log-analytics-workspace",
    "audit-log-analytics-workspace",
)
SHARED_KEYS_ACTION = "Microsoft.OperationalInsights/workspaces/sharedKeys/action"

REQUIREMENTS = {
    "routine-identity-isolation": (
        ("stock-compare-plan", "application-group", "Microsoft.App/containerApps/listSecrets/action"),
        ("state-backup-apply", "backup-function", "Microsoft.Web/sites/write"),
        ("state-backup-apply", "backup-function", "Microsoft.Web/sites/config/write"),
        ("state-backup-apply", "backup-function", "Microsoft.Web/sites/publish/action"),
        ("state-backup-apply", "backup-identity", "Microsoft.ManagedIdentity/userAssignedIdentities/assign/action"),
        ("state-backup-apply", "backup-identity", "Microsoft.ManagedIdentity/userAssignedIdentities/write"),
        ("state-backup-apply", "backup-identity", "Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials/write"),
        ("state-backup-apply", "platform-log-workspace", SHARED_KEYS_ACTION),
        ("state-backup-apply", "package-container", "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write"),
    ),
    "governance-root-create": (
        ("governance-apply", "new-management-group", "Microsoft.Management/managementGroups/read"),
    ),
    "workload-smoke-blob-diagnostics": (
        ("workload-smoke-apply", "source-blob-service", "Microsoft.Insights/diagnosticSettings/write"),
        ("workload-smoke-apply", "destination-log-analytics-workspace", "Microsoft.OperationalInsights/workspaces/sharedKeys/action"),
    ),
    "stock-compare-log-isolation": tuple(
        (principal, scope, SHARED_KEYS_ACTION)
        for principal, scope in product(STOCK_COMPARE_WORKLOAD_PRINCIPALS, STOCK_COMPARE_PROTECTED_WORKSPACES)
    ),
}
# These operations must be denied. Every other requirement above must be
# confirmed. The distinction prevents a checklist from treating dangerous
# cross-workload access as a prerequisite for application deployment.
DENIED_REQUIREMENTS = frozenset(
    (scenario, principal, scope, operation.casefold())
    for scenario in ("stock-compare-log-isolation", "routine-identity-isolation")
    for principal, scope, operation in REQUIREMENTS[scenario]
)
MAX_AGE = timedelta(minutes=30)


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def valid_context(context, scenario):
    if not isinstance(context, dict) or set(context) != {"scenario", "run_id", "principals", "scopes"}:
        raise ValueError("invalid context")
    if context["scenario"] != scenario or not isinstance(context["run_id"], str) or not re.fullmatch(r"run-[A-Za-z0-9]+", context["run_id"]):
        raise ValueError("invalid run context")
    requirements = REQUIREMENTS[scenario]
    for field, expected in (
        ("principals", {r[0] for r in requirements}),
        ("scopes", {r[1] for r in requirements}),
    ):
        bindings = context[field]
        if not isinstance(bindings, dict) or set(bindings) != expected:
            raise ValueError("invalid bindings")
        if any(not isinstance(v, str) or not v.strip() or len(v) > 2048 for v in bindings.values()):
            raise ValueError("invalid binding value")


def expected_result(scenario, principal, scope, operation):
    requirement = (scenario, principal, scope, operation.casefold())
    return "denied" if requirement in DENIED_REQUIREMENTS else "confirmed"


def compare(scenario, evidence, expected_context, *, now=None):
    """Return missing/denied/unknown requirements; reject stale or ambiguous evidence."""
    if scenario not in REQUIREMENTS:
        raise ValueError("unknown scenario")
    if not isinstance(evidence, dict) or set(evidence) != {"schema_version", "verified_at", "context", "assessments"}:
        raise ValueError("invalid evidence format")
    if type(evidence["schema_version"]) is not int or evidence["schema_version"] != 1:
        raise ValueError("invalid evidence schema")
    valid_context(expected_context, scenario)
    valid_context(evidence["context"], scenario)
    if evidence["context"] != expected_context:
        raise ValueError("context mismatch")
    verified_at = evidence["verified_at"]
    if not isinstance(verified_at, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", verified_at):
        raise ValueError("invalid verification time")
    verified = datetime.strptime(verified_at, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    now = now or datetime.now(timezone.utc)
    if not timedelta(0) <= now - verified <= MAX_AGE:
        raise ValueError("stale or future evidence")
    assessments = evidence["assessments"]
    if not isinstance(assessments, list):
        raise ValueError("invalid assessments")

    observed = {}
    for item in assessments:
        if not isinstance(item, dict) or set(item) != {"principal", "scope", "operation", "result"}:
            raise ValueError("invalid assessment")
        if any(not isinstance(item[key], str) or not item[key] for key in item):
            raise ValueError("invalid assessment field")
        if item["result"] not in ("confirmed", "denied", "unknown"):
            raise ValueError("invalid result")
        key = (item["principal"], item["scope"], item["operation"].casefold())
        if key in observed:
            raise ValueError("duplicate assessment")
        observed[key] = item["result"]

    results = []
    for principal, scope, operation in REQUIREMENTS[scenario]:
        result = observed.get((principal, scope, operation.casefold()), "missing")
        if result != expected_result(scenario, principal, scope, operation):
            results.append((principal, scope, operation, result))
    return results


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenario", required=True, choices=sorted(REQUIREMENTS))
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--context", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        evidence = json.loads(args.evidence.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
        context = json.loads(args.context.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
        gaps = compare(args.scenario, evidence, context)
    except (OSError, ValueError, TypeError):
        print("Evidence could not be evaluated; stop and review it privately.", file=sys.stderr)
        return 2
    if gaps:
        for principal, scope, operation, result in gaps:
            expected = expected_result(args.scenario, principal, scope, operation)
            print(f"{principal} / {scope} / {operation}: {result} (expected {expected})")
        print("Stop: one or more documented permission boundaries are not satisfied.")
        return 1
    print("Checklist comparison passed. This does not establish Azure authorization or approve an apply.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
