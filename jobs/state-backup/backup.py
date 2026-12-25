"""Copy each workspace's current state to new blobs."""

import hashlib
import json
import logging

from http_client import HttpError

log = logging.getLogger("state-backup")


def stamp(now):
    """Return the date folder and time used in every blob path of one run."""
    return now.strftime("%Y/%m/%d"), now.strftime("%H%M%SZ")


def back_up_projects(hcp, writer, projects, now):
    """Back up every workspace across one or more HCP projects."""
    if len(projects) == 1:
        return back_up_state(hcp, writer, projects[0], now)
    results, failures = [], []
    for project in projects:
        try:
            project_results, project_failures = back_up_state(hcp, writer, project, now)
            results.extend(project_results)
            failures.extend(project_failures)
        except Exception as error:  # noqa: BLE001 - continue with remaining projects
            log.error("Backup failed for project %s: %s", project, describe(error))
            failures.append(f"project:{project}")
    return results, failures


def back_up_state(hcp, writer, project, now):
    """Back up every workspace. One failure does not stop the others."""
    date, time = stamp(now)
    workspaces = hcp.workspaces(hcp.project_id(project))
    if not workspaces:
        raise RuntimeError("no workspaces visible to the HCP token")

    results, failures = [], []
    for workspace in workspaces:
        name = workspace["attributes"]["name"]
        try:
            results.append(_back_up_workspace(hcp, writer, project, workspace["id"], name, date, time))
        except Exception as error:  # noqa: BLE001 - report all, then fail the run
            log.error("Backup failed for workspace %s: %s", name, describe(error))
            failures.append(name)
    return results, failures


def describe(error):
    """Describe an error without repeating state or response content."""
    if isinstance(error, HttpError):
        return str(error)
    return type(error).__name__


def _back_up_workspace(hcp, writer, project, workspace_id, name, date, time):
    try:
        version = hcp.get(f"/workspaces/{workspace_id}/current-state-version")["data"]
    except HttpError as error:
        if error.status == 404:
            log.info("Workspace %s has no state yet", name)
            return {"workspace": name, "status": "no-state"}
        raise

    data = hcp.download(version["attributes"]["hosted-state-download-url"])
    state = json.loads(data)
    if state["serial"] != version["attributes"]["serial"] or not state["lineage"]:
        raise ValueError("downloaded state does not match its state version")

    entry = {
        "workspace": name,
        "status": "copied",
        "stateVersion": version["id"],
        "serial": state["serial"],
        "lineage": state["lineage"],
        "sha256": hashlib.sha256(data).hexdigest(),
        "blob": f"{project}/{name}/{date}/{time}-{version['id']}.tfstate",
    }
    writer.create(
        entry["blob"],
        data,
        {"sha256": entry["sha256"], "serial": entry["serial"], "lineage": entry["lineage"]},
    )
    log.info("Copied state for workspace %s", name)
    return entry
