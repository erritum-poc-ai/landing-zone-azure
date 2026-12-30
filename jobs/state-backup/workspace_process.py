"""Run each state copy in a short-lived, time-bounded Python process."""

import json
import os
import pathlib
import subprocess
import sys

WORKSPACE_TIMEOUT_SECONDS = 120
MAX_WORKER_MESSAGE_BYTES = 16 * 1024

_REQUIRED_ENVIRONMENT = (
    "IDENTITY_ENDPOINT",
    "IDENTITY_HEADER",
    "AZURE_CLIENT_ID",
    "BACKUP_BLOB_ENDPOINT",
    "BACKUP_CONTAINER",
    "HCP_TOKEN_SECRET_URI",
    "HCP_ORGANIZATION",
)


class WorkspaceProcessError(Exception):
    """A safe, content-free description of an isolated worker failure."""


class SubprocessWorkspaceRunner:
    """Copy one workspace in a fresh interpreter with a hard wall timeout."""

    def __init__(
        self,
        environment,
        timeout=WORKSPACE_TIMEOUT_SECONDS,
        popen=subprocess.Popen,
        worker_path=None,
    ):
        # Keep interpreter and TLS settings without inheriting unrelated app secrets.
        runtime_keys = ("PATH", "SystemRoot", "TEMP", "TMP", "TMPDIR", "LD_LIBRARY_PATH",
                        "PYTHONHOME", "SSL_CERT_FILE", "SSL_CERT_DIR", "LANG")
        self._environment = {key: os.environ[key] for key in runtime_keys if key in os.environ}
        for name in _REQUIRED_ENVIRONMENT:
            self._environment[name] = environment[name]
        self._timeout = timeout
        self._popen = popen
        self._worker_path = worker_path or pathlib.Path(__file__).with_name("workspace_worker.py")

    def __call__(self, _hcp, _writer, project, workspace_id, name, date, time, approved_lineage):
        # Workspace identifiers are sent over stdin. Credentials stay in the
        # worker environment and never appear in argv or worker output.
        payload = json.dumps(
            {
                "project": project,
                "workspaceId": workspace_id,
                "approvedLineage": approved_lineage,
                "workspace": name,
                "date": date,
                "time": time,
            },
            separators=(",", ":"),
        ).encode()
        if len(payload) > MAX_WORKER_MESSAGE_BYTES:
            raise WorkspaceProcessError("workspace identifiers exceed the worker message limit")

        process = self._popen(
            [sys.executable, str(self._worker_path)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=self._environment,
            start_new_session=True,
        )
        try:
            output, _ = process.communicate(payload, timeout=self._timeout)
        except subprocess.TimeoutExpired as error:
            process.kill()
            process.communicate()
            raise WorkspaceProcessError("workspace worker timed out") from error

        if process.returncode != 0:
            raise WorkspaceProcessError("workspace worker crashed")
        if len(output) > MAX_WORKER_MESSAGE_BYTES:
            raise WorkspaceProcessError("workspace worker returned an oversized result")
        try:
            result = json.loads(output)
        except (UnicodeDecodeError, json.JSONDecodeError) as error:
            raise WorkspaceProcessError("workspace worker returned an invalid result") from error
        if not isinstance(result, dict) or result.get("ok") is not True:
            detail = result.get("error") if isinstance(result, dict) else None
            if not isinstance(detail, str) or not detail or len(detail) > 256:
                detail = "workspace worker failed"
            raise WorkspaceProcessError(detail)
        return _validated_entry(result.get("entry"), name)


def _validated_entry(entry, workspace):
    if not isinstance(entry, dict) or entry.get("workspace") != workspace:
        raise WorkspaceProcessError("workspace worker returned an invalid result")
    if entry.get("status") == "no-state":
        if set(entry) != {"workspace", "status"}:
            raise WorkspaceProcessError("workspace worker returned an invalid result")
        return entry
    required = {"workspace", "status", "stateVersion", "serial", "lineage", "sha256", "blob"}
    if set(entry) != required or entry["status"] != "copied":
        raise WorkspaceProcessError("workspace worker returned an invalid result")
    if type(entry["serial"]) is not int or not isinstance(entry["lineage"], str) or not entry["lineage"]:
        raise WorkspaceProcessError("workspace worker returned an invalid result")
    if not isinstance(entry["stateVersion"], str) or not isinstance(entry["blob"], str):
        raise WorkspaceProcessError("workspace worker returned an invalid result")
    digest = entry["sha256"]
    if not isinstance(digest, str) or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
        raise WorkspaceProcessError("workspace worker returned an invalid result")
    return entry
