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


def encode(document):
    return json.dumps(document, indent=2, sort_keys=True).encode()


def run(environment, now, client=None, workspace_runner=None):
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
    prefixes = _parse_csv(environment.get("EXPORT_APP_NAME_PREFIXES") or environment["EXPORT_APP_NAME_PREFIX"])
    if not prefixes:
        raise RuntimeError("no Entra app name prefixes configured")
    date, time = stamp(now)

    workspace_runner = workspace_runner or SubprocessWorkspaceRunner(environment)
    workspaces, state_failures = back_up_projects(hcp, writer, projects, now, workspace_runner)
    if not state_failures:
        # Written whenever all state copies succeeded, even if a settings export
        # section fails later, so operators can distinguish the two.
        writer.create(
            f"state-runs/{date}/{time}.json",
            encode({"finished": now.isoformat(), "projects": projects, "workspaces": workspaces}),
        )

    settings = {}
    settings_failures = []
    subscriptions = _parse_csv(environment["EXPORT_SUBSCRIPTION_IDS"])
    for section, export in (
        ("entra", lambda: export_entra(client, identity, prefixes)),
        ("azureRbac", lambda: export_rbac(client, identity, subscriptions)),
        ("hcp", lambda: export_hcp_projects(hcp, projects)),
    ):
        try:
            settings[section] = export()
        except Exception as error:  # noqa: BLE001 - keep the other sections
            log.error("Settings export failed for %s: %s", section, describe(error))
            settings_failures.append(f"settings:{section}")
    if settings:
        writer.create(f"settings/{date}/{time}.json", encode(settings))

    failures = state_failures + settings_failures
    if failures:
        raise RuntimeError(f"backup incomplete: {', '.join(failures)}")

    # Written only when everything succeeded. The alert watches for it.
    writer.create(f"runs/{date}/{time}.json", encode({"finished": now.isoformat(), "workspaces": workspaces}))
    log.info("Backup run complete: %d workspaces", len(workspaces))
