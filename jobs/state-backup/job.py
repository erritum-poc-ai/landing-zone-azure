"""One backup run: state copies, settings export, then a success manifest."""

import json
import logging

from azure_access import BlobWriter, ManagedIdentity, read_secret
from backup import back_up_projects, describe, stamp
from hcp import Hcp
from http_client import Client
from settings_export import export_entra, export_hcp_projects, export_rbac
from workspace_process import SubprocessWorkspaceRunner

log = logging.getLogger("state-backup")


def _parse_csv(raw):
    return [item.strip() for item in raw.split(",") if item.strip()]


def _workspace_map(environment, name, projects):
    """Parse a required project-to-workspace inventory from app settings."""
    try:
        document = json.loads(environment[name])
    except (KeyError, TypeError, json.JSONDecodeError) as error:
        raise RuntimeError(f"invalid {name} configuration") from error
    if not isinstance(document, dict) or set(document) != set(projects):
        raise RuntimeError(f"invalid {name} configuration")
    for project, workspaces in document.items():
        if (
            not isinstance(workspaces, list)
            or any(not isinstance(item, str) or not item for item in workspaces)
            or len(workspaces) != len(set(workspaces))
        ):
            raise RuntimeError(f"invalid {name} configuration")
    return {project: set(workspaces) for project, workspaces in document.items()}


def encode(document):
    return json.dumps(document, indent=2, sort_keys=True).encode()


def run(environment, now, scope, client=None, workspace_runner=None):
    if scope not in ("platform", "workload"):
        raise RuntimeError("invalid backup scope")
    client = client or Client()
    identity = ManagedIdentity(
        client,
        environment["IDENTITY_ENDPOINT"],
        environment["IDENTITY_HEADER"],
        environment["AZURE_CLIENT_ID"],
    )
    writer = BlobWriter(client, identity, environment["BACKUP_BLOB_ENDPOINT"], environment["BACKUP_CONTAINER"])
    token = read_secret(client, identity, environment["HCP_TOKEN_SECRET_URI"])
    hcp = Hcp(client, token, environment["HCP_ORGANIZATION"])
    projects = _parse_csv(environment.get("HCP_PROJECTS") or environment["HCP_PROJECT"])
    if not projects:
        raise RuntimeError("no HCP projects configured")
    expected_workspaces = _workspace_map(environment, "EXPECTED_WORKSPACES", projects)
    platform_workspaces = _workspace_map(environment, "PLATFORM_WORKSPACES", projects)
    if any(not platform_workspaces[project] <= expected_workspaces[project] for project in projects):
        raise RuntimeError("PLATFORM_WORKSPACES must be included in EXPECTED_WORKSPACES")
    admin = "platform-administration"
    if admin in projects:
        required = {"cloudflare-credentials", "github-admin"}
        if expected_workspaces[admin] != required or platform_workspaces[admin] != required:
            raise RuntimeError("invalid administration scope")
        if scope == "workload":
            projects.remove(admin)
    hcp.bindings = json.loads(environment["WORKSPACE_BINDINGS"])
    for project in projects:
        for name in expected_workspaces[project]:
            binding = hcp.bindings[f"{project}/{name}"]
            pending = project == admin and name == "github-admin" and binding["lineage"] is None
            if not binding["id"] or (not pending and not binding["lineage"]):
                raise RuntimeError("incomplete workspace binding")
    prefixes = _parse_csv(environment.get("EXPORT_APP_NAME_PREFIXES") or environment["EXPORT_APP_NAME_PREFIX"])
    if not prefixes:
        raise RuntimeError("no Entra app name prefixes configured")
    date, time = stamp(now)

    workspace_runner = workspace_runner or SubprocessWorkspaceRunner(environment)
    workspaces, state_failures = back_up_projects(
        hcp,
        writer,
        projects,
        now,
        scope,
        expected_workspaces,
        platform_workspaces,
        workspace_runner,
    )
    # This record is also written for partial state runs. Successful workspace
    # entries remain usable recovery evidence when one sibling is malformed.
    try:
        writer.create(
            f"state-runs/{date}/{time}-{scope}.json",
            encode(
                {
                    "complete": not state_failures,
                    "failures": state_failures,
                    "finished": now.isoformat(),
                    "projects": projects,
                    "scope": scope,
                    "workspaces": workspaces,
                }
            ),
        )
    except Exception as error:  # noqa: BLE001 - settings remain independently useful
        log.error("State-run record failed for %s: %s", scope, describe(error))
        state_failures.append(f"state-run:{scope}")

    settings = {}
    settings_failures = []
    selected = {
        project: platform_workspaces[project] if scope == "platform"
        else expected_workspaces[project] - platform_workspaces[project]
        for project in projects
    }
    exports = [("hcp", lambda: export_hcp_projects(hcp, projects, selected))]
    if scope == "platform":
        subscriptions = _parse_csv(environment["EXPORT_SUBSCRIPTION_IDS"])
        exports.extend([
            ("entra", lambda: export_entra(client, identity, prefixes)),
            ("azureRbac", lambda: export_rbac(client, identity, subscriptions)),
        ])
    for section, export in exports:
        try:
            settings[section] = export()
        except Exception as error:  # noqa: BLE001 - keep independent sections
            log.error("Settings export failed for %s: %s", section, describe(error))
            settings_failures.append(f"settings:{section}")
    if settings:
        writer.create(f"settings/{date}/{time}-{scope}.json", encode(settings))

    failures = state_failures + settings_failures
    if failures:
        raise RuntimeError(f"backup incomplete: {', '.join(failures)}")

    # Written only when this isolated scope succeeded. Partial state-run and
    # failed workspace records live under different prefixes and cannot count.
    writer.create(
        f"runs/{date}/{time}-{scope}.json",
        encode({"finished": now.isoformat(), "scope": scope, "workspaces": workspaces}),
    )
    log.info("Backup %s run complete: %d workspaces", scope, len(workspaces))
