"""Copy each workspace's current state to new blobs."""

import json
import logging
import mmap
import os
import tempfile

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
            f"{entry['status']}/{date}/{time}.json"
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
    workspaces = hcp.workspaces(hcp.project_id(project))
    if not workspaces:
        raise RuntimeError("no workspaces visible to the HCP token")

    results, failures = [], []
    expected = set(expected_names)
    selected_expected = select_names(expected_names, platform_names, scope)
    discovered = {workspace["attributes"]["name"] for workspace in workspaces}

    # Inventory omissions are explicit failed results. They cannot disappear
    # merely because HCP discovery returned no object for the expected name.
    for name in sorted(selected_expected - discovered):
        entry = {
            "project": project,
            "workspace": name,
            "status": "failed",
            "error": "workspace not visible",
        }
        results.append(entry)
        failures.append(f"missing:{project}/{name}")
        try:
            write_workspace_result(writer, now, entry)
        except Exception as error:  # noqa: BLE001 - continue with visible workspaces
            log.error("Result record failed for workspace %s: %s", name, describe(error))
            failures.append(f"result:{project}/{name}")

    selected = [
        workspace
        for workspace in workspaces
        if (workspace["attributes"]["name"] in set(platform_names)) == (scope == "platform")
    ]
    for workspace in selected:
        name = workspace["attributes"]["name"]
        if name not in expected:
            # New workspaces are still copied by the workload invocation, but
            # the run remains incomplete until Terraform's alert inventory is
            # reviewed and updated.
            failures.append(f"inventory:{project}/{name}")
        try:
            result = workspace_runner(hcp, writer, project, workspace["id"], name, date, time)
            entry = {**result, "project": project}
            if entry["status"] == "no-state":
                log.info("Workspace %s has no state yet", name)
            else:
                log.info("Copied state for workspace %s", name)
        except Exception as error:  # noqa: BLE001 - report all, then fail the run
            detail = describe(error)
            log.error("Backup failed for workspace %s: %s", name, detail)
            entry = {"project": project, "workspace": name, "status": "failed", "error": detail}
            failures.append(f"{project}/{name}")
        results.append(entry)

        # Persist each outcome before processing the next tenant. A malformed
        # state can fail its own copy, but cannot erase a successful sibling's
        # independently useful recovery metadata.
        try:
            write_workspace_result(writer, now, entry)
        except Exception as error:  # noqa: BLE001 - continue with remaining workspaces
            log.error("Result record failed for workspace %s: %s", name, describe(error))
            failures.append(f"result:{project}/{name}")
    return results, failures


def describe(error):
    """Describe an error without repeating state or response content."""
    if isinstance(error, (HttpError, WorkspaceProcessError)):
        return str(error)
    return type(error).__name__


def back_up_workspace(hcp, writer, project, workspace_id, name, date, time):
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
        if serial != version["attributes"]["serial"]:
            raise ValueError("downloaded state does not match its state version")

        entry = {
            "workspace": name,
            "status": "copied",
            "stateVersion": version["id"],
            "serial": serial,
            "lineage": lineage,
            "sha256": streamed.sha256,
            "blob": f"{project}/{name}/{date}/{time}-{version['id']}.tfstate",
        }
        writer.create_file(
            entry["blob"],
            state_file,
            streamed.size,
            streamed.content_md5,
            {"sha256": entry["sha256"], "serial": entry["serial"], "lineage": entry["lineage"]},
        )
    return entry
