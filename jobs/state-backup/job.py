"""One backup run: state copies, settings export, then a success manifest."""

import json
import logging

from azure_access import BlobWriter, ManagedIdentity, read_secret
from backup import back_up_state, describe, stamp
from hcp import Hcp
from http_client import Client
from settings_export import export_entra, export_hcp, export_rbac

log = logging.getLogger("state-backup")


def encode(document):
    return json.dumps(document, indent=2, sort_keys=True).encode()


def run(environment, now, client=None):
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
    project = environment["HCP_PROJECT"]
    date, time = stamp(now)

    workspaces, failures = back_up_state(hcp, writer, project, now)

    settings = {}
    subscriptions = [item for item in environment["EXPORT_SUBSCRIPTION_IDS"].split(",") if item]
    for section, export in (
        ("entra", lambda: export_entra(client, identity, environment["EXPORT_APP_NAME_PREFIX"])),
        ("azureRbac", lambda: export_rbac(client, identity, subscriptions)),
        ("hcp", lambda: export_hcp(hcp, project)),
    ):
        try:
            settings[section] = export()
        except Exception as error:  # noqa: BLE001 - keep the other sections
            log.error("Settings export failed for %s: %s", section, describe(error))
            failures.append(f"settings:{section}")
    if settings:
        writer.create(f"settings/{date}/{time}.json", encode(settings))

    if failures:
        raise RuntimeError(f"backup incomplete: {', '.join(failures)}")

    # Written only when everything succeeded. The alert watches for it.
    writer.create(f"runs/{date}/{time}.json", encode({"finished": now.isoformat(), "workspaces": workspaces}))
    log.info("Backup run complete: %d workspaces", len(workspaces))
