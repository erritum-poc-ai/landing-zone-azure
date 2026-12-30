"""Subprocess entry point for one isolated workspace state copy."""

import json
import os
import sys

from azure_access import BlobWriter, ManagedIdentity, read_secret
from backup import back_up_workspace, describe
from hcp import Hcp
from http_client import Client
from workspace_process import MAX_WORKER_MESSAGE_BYTES

_INPUT_FIELDS = {"project", "workspaceId", "workspace", "date", "time", "approvedLineage"}


def _read_payload():
    raw = sys.stdin.buffer.read(MAX_WORKER_MESSAGE_BYTES + 1)
    if len(raw) > MAX_WORKER_MESSAGE_BYTES:
        raise ValueError("invalid workspace worker input")
    payload = json.loads(raw)
    if not isinstance(payload, dict) or set(payload) != _INPUT_FIELDS:
        raise ValueError("invalid workspace worker input")
    if any(not isinstance(payload[name], str) or not payload[name] for name in _INPUT_FIELDS):
        raise ValueError("invalid workspace worker input")
    return payload


def _copy(payload):
    client = Client()
    identity = ManagedIdentity(
        client,
        os.environ["IDENTITY_ENDPOINT"],
        os.environ["IDENTITY_HEADER"],
        os.environ["AZURE_CLIENT_ID"],
    )
    writer = BlobWriter(
        client,
        identity,
        os.environ["BACKUP_BLOB_ENDPOINT"],
        os.environ["BACKUP_CONTAINER"],
    )
    token = read_secret(client, identity, os.environ["HCP_TOKEN_SECRET_URI"])
    hcp = Hcp(client, token, os.environ["HCP_ORGANIZATION"])
    return back_up_workspace(
        hcp,
        writer,
        payload["project"],
        payload["workspaceId"],
        payload["workspace"],
        payload["date"],
        payload["time"],
        payload["approvedLineage"],
    )


def main():
    try:
        result = {"ok": True, "entry": _copy(_read_payload())}
    except Exception as error:  # noqa: BLE001 - return only the sanitized category
        result = {"ok": False, "error": describe(error)}
    encoded = json.dumps(result, separators=(",", ":")).encode()
    if len(encoded) > MAX_WORKER_MESSAGE_BYTES:
        encoded = b'{"ok":false,"error":"workspace worker returned an oversized result"}'
    sys.stdout.buffer.write(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
