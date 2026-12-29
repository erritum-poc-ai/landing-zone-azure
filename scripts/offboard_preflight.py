#!/usr/bin/env python3
"""Read-only pre-offboarding check for an HCP Terraform workspace.

Reports whether a workspace is safe to begin a reviewed retirement PR:
unlocked, auto-apply disabled, no pending or active run, and the count of
managed resources remaining in current state. Never prints state contents,
resource attributes, credentials, signed URLs, or object IDs.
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
DOWNLOAD_HOSTS = {"app.terraform.io", "archivist.terraform.io"}
MAX_STATE_BYTES = 64 * 1024 * 1024
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*$")
TERMINAL_STATUSES = {"applied", "discarded", "canceled", "force_canceled", "planned_and_finished", "errored"}


class Unknown(Exception):
    """Required metadata could not be verified reliably."""


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class ReadOnlyHcp:
    def __init__(self, token, opener=None):
        self._token = token
        self._opener = opener or urllib.request.build_opener(_NoRedirect())

    def get(self, path):
        req = urllib.request.Request(
            API + path,
            headers={"Authorization": "Bearer " + self._token, "Accept": "application/vnd.api+json"},
            method="GET",
        )
        try:
            with self._opener.open(req, timeout=30) as resp:
                return json.load(resp)["data"]
        except urllib.error.HTTPError as err:
            if err.code == 404:
                raise FileNotFoundError("not found") from err
            raise Unknown("HCP metadata unavailable") from err
        except (OSError, ValueError, KeyError, TypeError) as err:
            raise Unknown("HCP metadata unavailable") from err

    def download_state(self, url):
        headers = {"Authorization": "Bearer " + self._token, "Accept": "application/json"}
        current = url
        for _ in range(5):
            parts = urllib.parse.urlsplit(current)
            if parts.scheme != "https" or parts.hostname not in DOWNLOAD_HOSTS:
                raise Unknown("Disallowed state download host")
            req = urllib.request.Request(current, headers=headers, method="GET")
            try:
                with self._opener.open(req, timeout=30) as resp:
                    declared_size = resp.headers.get("Content-Length")
                    if declared_size is not None:
                        declared_size = declared_size.strip()
                        normalized_size = declared_size.lstrip("0") or "0"
                        max_size = str(MAX_STATE_BYTES)
                        if (
                            not declared_size.isascii()
                            or not declared_size.isdecimal()
                            or len(normalized_size) > len(max_size)
                            or (len(normalized_size) == len(max_size) and normalized_size > max_size)
                        ):
                            raise Unknown("State download too large or invalid")
                    state_bytes = resp.read(MAX_STATE_BYTES + 1)
                    if len(state_bytes) > MAX_STATE_BYTES:
                        raise Unknown("State download too large or invalid")
                    return state_bytes
            except urllib.error.HTTPError as err:
                if err.code in (301, 302, 303, 307, 308):
                    loc = err.headers.get("Location", "")
                    target = urllib.parse.urljoin(current, loc)
                    if urllib.parse.urlsplit(target).hostname != parts.hostname:
                        headers.pop("Authorization", None)
                    current = target
                    continue
                raise Unknown("State download unavailable") from err
            except OSError as err:
                raise Unknown("State download unavailable") from err
            except MemoryError as err:
                raise Unknown("State download unavailable") from err
        raise Unknown("Too many redirects during state download")


def check_workspace(client, org, workspace):
    """Return (report_lines, blocked) for a single workspace; fail closed on gaps."""
    if not NAME.fullmatch(org) or not NAME.fullmatch(workspace):
        raise Unknown("Invalid organization or workspace name")

    org_q = urllib.parse.quote(org, safe="")
    ws_q = urllib.parse.quote(workspace, safe="")
    try:
        ws = client.get(f"/organizations/{org_q}/workspaces/{ws_q}")
    except FileNotFoundError as err:
        raise Unknown("Workspace not found or not visible") from err

    attrs = ws.get("attributes") or {}
    ws_id = ws.get("id")
    locked, auto = attrs.get("locked"), attrs.get("auto-apply")
    if not isinstance(ws_id, str) or type(locked) is not bool or type(auto) is not bool:
        raise Unknown("Workspace attributes unavailable")

    blockers = []
    lines = [
        f"Workspace locked: {'yes' if locked else 'no'}",
        f"Auto-apply enabled: {'yes' if auto else 'no'}",
    ]
    if locked:
        blockers.append("workspace is locked (resolve or discard pending run first)")
    if auto:
        blockers.append("auto-apply is enabled (disable before offboarding)")

    rels = ws.get("relationships") or {}
    run_ref = (rels.get("current-run") or {}).get("data")
    if run_ref is None:
        lines.append("Current run: none")
    elif isinstance(run_ref, dict) and isinstance(run_ref.get("id"), str):
        run = client.get(f"/runs/{run_ref['id']}")
        status = (run.get("attributes") or {}).get("status")
        if not isinstance(status, str):
            raise Unknown("Current run status unavailable")
        lines.append(f"Current run status: {status}")
        if status not in TERMINAL_STATUSES:
            blockers.append(f"non-terminal run in progress ({status})")
        if status == "errored":
            blockers.append("latest run errored (inspect live cloud state before teardown)")
    else:
        raise Unknown("Current run relationship invalid")

    try:
        sv = client.get(f"/workspaces/{ws_id}/current-state-version")
        sv_attrs = sv.get("attributes") or {}
        dl_url = sv_attrs.get("hosted-state-download-url")
        expected_serial = sv_attrs.get("serial")
        if not isinstance(dl_url, str) or type(expected_serial) is not int:
            raise Unknown("State version metadata incomplete")
        try:
            state = json.loads(client.download_state(dl_url))
        except (MemoryError, RecursionError, TypeError, ValueError) as err:
            raise Unknown("Downloaded state invalid") from err
        if not isinstance(state, dict):
            raise Unknown("Downloaded state invalid")
        if state.get("serial") != expected_serial:
            raise Unknown("Downloaded state serial mismatch")
        resources = state.get("resources")
        if not isinstance(resources, list):
            raise Unknown("State resource list missing")
        managed = sum(
            len(r.get("instances") or [])
            for r in resources
            if isinstance(r, dict) and r.get("mode") == "managed"
        )
        lines.append(f"Managed resources in current state: {managed}")
        if managed > 0:
            lines.append("Action needed: retire remaining resources via reviewed PR before removing workspace.")
        else:
            lines.append("State is empty (0 managed resources).")
    except FileNotFoundError:
        lines.append("Managed resources in current state: 0 (no state version yet)")

    lines.append(
        "Manual checks required: immutability locks, backup retention, cross-cloud/shared "
        "dependencies, Entra OIDC/RBAC cleanup, prevent_destroy rules, and registry status."
    )
    if blockers:
        lines.append("BLOCKED: " + "; ".join(blockers))
        return lines, True
    lines.append("PREFLIGHT OK: no HCP lock, active run, or auto-apply blocker detected.")
    return lines, False


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--organization", required=True)
    parser.add_argument("--workspace", required=True)
    parser.add_argument("--token-file", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        token = args.token_file.read_text(encoding="utf-8").strip()
        if not token:
            raise Unknown("Token file is empty")
        lines, blocked = check_workspace(ReadOnlyHcp(token), args.organization, args.workspace)
    except (OSError, Unknown, ValueError, TypeError):
        print("UNKNOWN: offboarding preflight failed; check access and retry.", file=sys.stderr)
        return 2
    for line in lines:
        print(line)
    return 1 if blocked else 0


if __name__ == "__main__":
    sys.exit(main())
