"""Copy each workspace's current state to new blobs."""

import json
import logging
import mmap
import os
import tempfile
from time import monotonic

from http_client import HttpError
from state_metadata import read_state_metadata
from workspace_process import WorkspaceProcessError

log = logging.getLogger("state-backup")


def stamp(now):
    """Return the date folder and time used in every blob path of one run."""
    return now.strftime("%Y/%m/%d"), now.strftime("%H%M%SZ")


def back_up_projects(
    hcp,
    writer,
    projects,
    now,
    scope,
    expected_workspaces,
    platform_workspaces,
    workspace_runner=None,
):
    """Back up one trust scope across every configured HCP project."""
    results, failures = [], []
    for project in projects:
        try:
            project_results, project_failures = back_up_state(
                hcp,
                writer,
                project,
                now,
                scope,
                expected_workspaces[project],
                platform_workspaces[project],
                workspace_runner,
            )
            results.extend(project_results)
            failures.extend(project_failures)
        except Exception as error:  # noqa: BLE001 - continue with remaining projects
            detail = describe(error)
            log.error("Backup discovery failed for project %s: %s", project, detail)
            scoped_names = select_names(
                expected_workspaces[project], platform_workspaces[project], scope
            )
            if not scoped_names:
                failures.append(f"project:{project}")
            for name in sorted(scoped_names):
                entry = {
                    "workspaceId": hcp.bindings[f"{project}/{name}"]["id"],
                    "project": project,
                    "workspace": name,
                    "status": "failed",
                    "error": detail,
                }
                results.append(entry)
                failures.append(f"{project}/{name}")
                try:
                    write_workspace_result(writer, now, entry)
                except Exception as marker_error:  # noqa: BLE001 - preserve every other result
                    log.error(
                        "Result record failed for workspace %s: %s",
                        name,
                        describe(marker_error),
                    )
                    failures.append(f"result:{project}/{name}")
    return results, failures


def select_names(expected_names, platform_names, scope):
    """Return expected workspace names assigned to one scheduled trust scope."""
    expected = set(expected_names)
    platform = set(platform_names)
    return expected & platform if scope == "platform" else expected - platform


def write_workspace_result(writer, now, entry):
    """Persist one immutable, status-qualified workspace result."""
    date, time = stamp(now)
    writer.create(
        (
            f"workspace-runs/{entry['project']}/{entry['workspace']}/"
            f"{entry['workspaceId']}/{entry['status']}/{date}/{time}.json"
        ),
        json.dumps({"finished": now.isoformat(), **entry}, indent=2, sort_keys=True).encode(),
    )


def back_up_state(
    hcp,
    writer,
    project,
    now,
    scope,
    expected_names,
    platform_names,
    workspace_runner=None,
):
    """Back up one workspace trust scope. One failure does not stop the others."""
    workspace_runner = workspace_runner or back_up_workspace
    date, time = stamp(now)
    project_id = hcp.project_id(project)
    results, failures = [], []
    # Resolve only enrolled IDs before attempting optional inventory discovery.
    for name in sorted(select_names(expected_names, platform_names, scope)):
        binding = hcp.bindings[f"{project}/{name}"]
        try:
            if monotonic() + 120 >= hcp.deadline:
                raise TimeoutError("reserved manifest time")
            workspace = hcp.get(f"/workspaces/{binding['id']}")["data"]
            if (workspace["id"] != binding["id"] or workspace["attributes"]["name"] != name
                    or workspace["relationships"]["project"]["data"]["id"] != project_id):
                raise RuntimeError("workspace identity mismatch")
            if binding["lineage"] is None:
                if (project != "platform-administration" or name != "github-admin"
                        or workspace["attributes"]["permissions"]["can-read-state-versions"] is not True
                        or workspace["relationships"]["current-state-version"]["data"] is not None):
                    raise RuntimeError("cannot confirm uninitialised workspace")
                entry = {"project": project, "workspace": name, "status": "awaiting-first-state"}
                log.info("Awaiting first state for workspace %s", name)
            else:
                result = workspace_runner(hcp, writer, project, workspace["id"], name, date, time, binding["lineage"])
                if result["status"] != "copied" or result["lineage"] != binding["lineage"]:
                    raise RuntimeError("state continuity check failed")
                entry = {**result, "project": project}
                log.info("Copied state for workspace %s", name)
        except Exception as error:  # noqa: BLE001 - report all, then fail the run
            missing = isinstance(error, HttpError) and error.status == 404
            detail = "workspace not visible" if missing else describe(error)
            log.error("Backup failed for workspace %s: %s", name, detail)
            entry = {"project": project, "workspace": name, "status": "failed", "error": detail}
            failures.append(("missing:" if missing else "") + f"{project}/{name}")
        entry["workspaceId"] = binding["id"]
        results.append(entry)

        # Persist each outcome before processing the next tenant. A malformed
        # state can fail its own copy, but cannot erase a successful sibling's
        # independently useful recovery metadata.
        try:
            write_workspace_result(writer, now, entry)
        except Exception as error:  # noqa: BLE001 - continue with remaining workspaces
            log.error("Result record failed for workspace %s: %s", name, describe(error))
            failures.append(f"result:{project}/{name}")
    if scope == "workload":
        try:
            visible = {w["attributes"]["name"] for w in hcp.workspaces(project_id)}
            failures.extend(f"inventory:{project}/{name}" for name in sorted(visible - set(expected_names)))
        except Exception as error:
            log.error("Inventory incomplete for %s: %s", project, describe(error))
            failures.append(f"inventory:{project}")
    return results, failures


def describe(error):
    """Describe an error without repeating state or response content."""
    if isinstance(error, (HttpError, WorkspaceProcessError)):
        return str(error)
    return type(error).__name__


def back_up_workspace(hcp, writer, project, workspace_id, name, date, time, approved_lineage):
    """Stream, validate and copy one workspace state."""
    try:
        version = hcp.get(f"/workspaces/{workspace_id}/current-state-version")["data"]
    except HttpError as error:
        if error.status == 404:
            return {"workspace": name, "status": "no-state"}
        raise

    # TemporaryFile is anonymous on Linux (unlink fallback where O_TMPFILE is
    # unavailable). Explicit mode protects state even if the process umask is
    # unexpectedly permissive, and the context closes it on every failure.
    with tempfile.TemporaryFile(mode="w+b", prefix="state-backup-") as state_file:
        if hasattr(os, "fchmod"):
            os.fchmod(state_file.fileno(), 0o600)
        streamed = hcp.download(version["attributes"]["hosted-state-download-url"], state_file)
        if not streamed.size:
            raise ValueError("invalid Terraform state JSON")
        with mmap.mmap(state_file.fileno(), streamed.size, access=mmap.ACCESS_READ) as state:
            serial, lineage = read_state_metadata(state)
        if lineage != approved_lineage or serial != version["attributes"]["serial"]:
            raise ValueError("downloaded state does not match its state version")

        entry = {
            "workspace": name,
            "status": "copied",
            "stateVersion": version["id"],
            "serial": serial,
            "lineage": lineage,
            "sha256": streamed.sha256,
            "blob": f"{project}/{name}/{workspace_id}/{date}/{time}-{version['id']}.tfstate",
        }
        writer.create_file(
            entry["blob"],
            state_file,
            streamed.size,
            streamed.content_md5,
            {"sha256": entry["sha256"], "serial": entry["serial"], "lineage": entry["lineage"]},
        )
    return entry
