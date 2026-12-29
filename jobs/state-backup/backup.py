"""Copy each workspace's current state to new blobs."""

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


def back_up_projects(hcp, writer, projects, now, workspace_runner=None):
    """Back up every workspace across one or more HCP projects."""
    if len(projects) == 1:
        return back_up_state(hcp, writer, projects[0], now, workspace_runner)
    results, failures = [], []
    for project in projects:
        try:
            project_results, project_failures = back_up_state(hcp, writer, project, now, workspace_runner)
            results.extend(project_results)
            failures.extend(project_failures)
        except Exception as error:  # noqa: BLE001 - continue with remaining projects
            log.error("Backup failed for project %s: %s", project, describe(error))
            failures.append(f"project:{project}")
    return results, failures


def back_up_state(hcp, writer, project, now, workspace_runner=None):
    """Back up every workspace. One failure does not stop the others."""
    workspace_runner = workspace_runner or back_up_workspace
    date, time = stamp(now)
    workspaces = hcp.workspaces(hcp.project_id(project))
    if not workspaces:
        raise RuntimeError("no workspaces visible to the HCP token")

    results, failures = [], []
    for workspace in workspaces:
        name = workspace["attributes"]["name"]
        try:
            entry = workspace_runner(hcp, writer, project, workspace["id"], name, date, time)
            results.append(entry)
            if entry["status"] == "no-state":
                log.info("Workspace %s has no state yet", name)
            else:
                log.info("Copied state for workspace %s", name)
        except Exception as error:  # noqa: BLE001 - report all, then fail the run
            log.error("Backup failed for workspace %s: %s", name, describe(error))
            failures.append(name)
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
