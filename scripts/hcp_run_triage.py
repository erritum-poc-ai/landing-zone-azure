#!/usr/bin/env python3
"""Report HCP workspace lock and run summary without inspecting plan/state data.

This tool never queues, confirms, discards, or applies runs. Summary counts do
not establish the safety of a plan; review the exact full plan separately.
"""

import argparse
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://app.terraform.io/api/v2"
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*$")
RUN_ID = re.compile(r"^run-[A-Za-z0-9]+$")
PLAN_ID = re.compile(r"^plan-[A-Za-z0-9]+$")


class Unknown(Exception):
    """Required metadata was unavailable or changed during inspection."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class Hcp:
    def __init__(self, token, opener=None):
        self.token = token
        self.opener = opener or urllib.request.build_opener(NoRedirect())

    def get(self, path):
        request = urllib.request.Request(
            API + path,
            headers={"Authorization": "Bearer " + self.token, "Accept": "application/vnd.api+json"},
            method="GET",
        )
        try:
            with self.opener.open(request, timeout=30) as response:
                return json.load(response)["data"]
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise Unknown("HCP metadata unavailable") from error


    def get_page(self, path_or_url):
        url = path_or_url if path_or_url.startswith(API) else API + path_or_url
        if not url.startswith(API + "/"):
            raise Unknown("Disallowed HCP pagination URL")
        request = urllib.request.Request(
            url,
            headers={"Authorization": "Bearer " + self.token, "Accept": "application/vnd.api+json"},
            method="GET",
        )
        try:
            with self.opener.open(request, timeout=30) as response:
                return json.load(response)
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise Unknown("HCP metadata unavailable") from error

    def pages(self, path):
        url = path
        seen = set()
        while url:
            if url in seen:
                raise Unknown("HCP pagination cycle detected")
            seen.add(url)
            page = self.get_page(url)
            data = page.get("data")
            if not isinstance(data, list):
                raise Unknown("HCP page payload invalid")
            yield from data
            next_link = (page.get("links") or {}).get("next")
            url = next_link if isinstance(next_link, str) and next_link else None


def discover_project_workspaces(client, org, project_name):
    """Return sorted workspace names in an HCP project; fail closed if missing or empty."""
    if not NAME.fullmatch(org) or not NAME.fullmatch(project_name):
        raise Unknown("Invalid organization or project name")
    org_q = urllib.parse.quote(org, safe="")
    proj_query = urllib.parse.urlencode({"filter[names]": project_name, "page[size]": 100})
    project_id = None
    for project in client.pages(f"/organizations/{org_q}/projects?{proj_query}"):
        attrs = project.get("attributes") or {}
        if attrs.get("name") == project_name:
            project_id = project.get("id")
            break
    if not isinstance(project_id, str) or not re.fullmatch(r"^prj-[A-Za-z0-9]+$", project_id):
        raise Unknown("HCP project not found or invalid project ID")
    ws_query = urllib.parse.urlencode({"filter[project][id]": project_id, "page[size]": 100})
    names = []
    for ws in client.pages(f"/organizations/{org_q}/workspaces?{ws_query}"):
        name = (ws.get("attributes") or {}).get("name")
        if not isinstance(name, str) or not NAME.fullmatch(name):
            raise Unknown("Invalid workspace name in project listing")
        names.append(name)
    if not names:
        raise Unknown("No visible workspaces found in HCP project")
    return sorted(set(names))


def related(obj, key):
    relationships = obj.get("relationships")
    if not isinstance(relationships, dict) or key not in relationships:
        raise Unknown("HCP relationship unavailable")
    rel = relationships[key]
    if not isinstance(rel, dict) or "data" not in rel:
        raise Unknown("HCP relationship unavailable")
    return rel["data"]


def inspect(client, org, workspace):
    """Return sanitized observations and an alert flag; fail closed on missing data."""
    if not NAME.fullmatch(org) or not NAME.fullmatch(workspace):
        raise Unknown("Invalid organization or workspace name")
    path = f"/organizations/{urllib.parse.quote(org, safe='')}/workspaces/{urllib.parse.quote(workspace, safe='')}"
    current = client.get(path)
    attrs = current.get("attributes") or {}
    locked, auto = attrs.get("locked"), attrs.get("auto-apply")
    if type(locked) is not bool or type(auto) is not bool:
        raise Unknown("Workspace lock or auto-apply setting unavailable")
    ref = related(current, "current-run")
    report = [f"Workspace locked: {'yes' if locked else 'no'}", f"Auto-apply enabled: {'yes' if auto else 'no'}"]
    alert = locked or auto
    if ref is None:
        run_id = None
        report.append("Current run: none")
    else:
        if not isinstance(ref, dict) or not isinstance(ref.get("id"), str) or not RUN_ID.fullmatch(ref['id']):
            raise Unknown("Invalid current run reference")
        run_id = ref['id']
        run = client.get('/runs/' + run_id)
        run_attrs = run.get("attributes") or {}
        status = run_attrs.get("status")
        statuses = {
            "pending", "plan_queued", "planning", "planned", "planned_and_finished", "cost_estimating",
            "cost_estimated", "policy_checking", "policy_checked", "policy_override", "confirmed",
            "apply_queued", "applying", "applied", "errored", "canceled", "discarded",
            "fetching", "fetching_completed", "queuing", "queuing_apply", "pre_plan_running",
            "post_plan_running", "pre_apply_running", "post_apply_running",
        }
        if status not in statuses:
            raise Unknown("Current run status unavailable or unrecognized")
        report.append("Current run status: " + status)
        if status in {"errored", "policy_override"}:
            alert = True
        plan_ref = related(run, "plan")
        if plan_ref is None:
            report.append("Plan summary: unavailable")
        else:
            if not isinstance(plan_ref, dict) or not isinstance(plan_ref.get('id'), str) or not PLAN_ID.fullmatch(plan_ref['id']):
                raise Unknown("Invalid plan reference")
            plan = client.get('/plans/' + plan_ref['id'])
            p = plan.get("attributes") or {}
            if p.get("status") == "finished":
                counts = [p.get(k) for k in ("resource-additions", "resource-changes", "resource-destructions")]
                if any(type(v) is not int or v < 0 for v in counts):
                    raise Unknown("Finished plan counts unavailable")
                report.append("Plan summary (add/change/destroy): " + "/".join(map(str, counts)))
            else:
                report.append("Plan summary: not finished")
    # Avoid reporting a stale snapshot as current if a run or lock changed.
    after = client.get(path)
    after_attrs = after.get("attributes") or {}
    after_ref = related(after, "current-run")
    if after_attrs.get("locked") != locked or after_attrs.get("auto-apply") != auto or after_ref != ref:
        raise Unknown("Workspace changed during inspection; retry")
    report.append("Summary only: not a full plan review or authorization to apply.")
    return report, alert


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--organization", required=True)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--workspace")
    target.add_argument("--project", help="Auto-discover and triage all visible workspaces in this HCP project")
    parser.add_argument("--token-file", required=True, type=Path, help="Local read-only HCP team token file; never pass the token itself")
    args = parser.parse_args(argv)
    try:
        token = args.token_file.read_text(encoding="utf-8").strip()
        if not token:
            raise Unknown("Token file is empty")
        client = Hcp(token)
        if args.workspace:
            lines, alert = inspect(client, args.organization, args.workspace)
            for line in lines:
                print(line)
            return 1 if alert else 0

        workspaces = discover_project_workspaces(client, args.organization, args.project)
        any_alert = False
        any_unknown = False
        for name in workspaces:
            print(f"=== {name} ===")
            try:
                lines, alert = inspect(client, args.organization, name)
            except (OSError, Unknown, ValueError, TypeError):
                print("UNKNOWN: workspace inspection failed; check access and retry.")
                any_unknown = True
                continue
            for line in lines:
                print(line)
            if alert:
                any_alert = True
        if any_unknown:
            return 2
        return 1 if any_alert else 0
    except (OSError, Unknown, ValueError, TypeError):
        print("UNKNOWN: workspace inspection failed; check access and retry.", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
