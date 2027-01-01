import base64
import datetime
import hashlib
import io
import json
import mmap
import pathlib
import subprocess
import sys
import tempfile
import unittest
import urllib.parse
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import backup  # noqa: E402
import job  # noqa: E402
import state_metadata  # noqa: E402
import workspace_process  # noqa: E402
from http_client import Client, HttpError  # noqa: E402

NOW = datetime.datetime(2026, 1, 2, 16, 30, 0, tzinfo=datetime.timezone.utc)
STATE = json.dumps({"version": 4, "serial": 7, "lineage": "line-1", "outputs": {"x": "STATE-SECRET"}}).encode()
VAULT_HOST = "kv.vault.azure.net"
ENVIRONMENT = {
    "WORKSPACE_BINDINGS": json.dumps({
        f"{project}/{name}": {"id": name, "lineage": "line-1"}
        for project in ("azure-platform", "lz-workloads")
        for name in ("governance", "management", "bad-application", "good-application")
    }),
    "IDENTITY_ENDPOINT": "http://localhost/token",
    "IDENTITY_HEADER": "identity-header",
    "AZURE_CLIENT_ID": "client",
    "BACKUP_BLOB_ENDPOINT": "https://acct.blob.core.windows.net/",
    "BACKUP_CONTAINER": "tfstate-backups",
    "HCP_TOKEN_SECRET_URI": f"https://{VAULT_HOST}/secrets/hcp-token",
    "HCP_ORGANIZATION": "org",
    "HCP_PROJECT": "azure-platform",
    "EXPECTED_WORKSPACES": json.dumps({"azure-platform": ["governance", "management"]}),
    "PLATFORM_WORKSPACES": json.dumps({"azure-platform": ["governance", "management"]}),
    "EXPORT_SUBSCRIPTION_IDS": "sub-a,sub-b",
    "EXPORT_APP_NAME_PREFIX": "app-azure-platform-",
}


def reply(document, status=200):
    return status, {}, json.dumps(document).encode()


class FakeCloud:
    """Answers the requests of one run and records what was sent."""

    def __init__(
        self,
        workspaces=("governance", "management"),
        broken=(),
        without_state=(),
        states=None,
        failed_writes=(),
    ):
        self.workspaces = workspaces
        self.broken = broken
        self.without_state = without_state
        self.states = states or {}
        self.failed_writes = failed_writes
        self.requests = []
        self.blobs = {}

    def send(self, method, url, headers, body):
        self.requests.append((method, url, dict(headers)))
        parts = urllib.parse.urlsplit(url)
        host, path = parts.hostname, parts.path
        if host == "localhost":
            resource = urllib.parse.parse_qs(parts.query)["resource"][0]
            return reply({"access_token": f"mi:{urllib.parse.urlsplit(resource).hostname}"})
        if host == VAULT_HOST:
            return reply({"value": "HCP-TOKEN"})
        if host == "acct.blob.core.windows.net":
            decoded_path = urllib.parse.unquote(path)
            stored = body.read() if hasattr(body, "read") else body
            if any(fragment in decoded_path for fragment in self.failed_writes):
                return 500, {}, b""
            self.blobs[decoded_path] = (headers, stored)
            return 201, {}, b""
        if host == "archivist.terraform.io":
            return 200, {}, self.states.get(path.rsplit("/", 1)[-1], STATE)
        if host == "graph.microsoft.com":
            return self._graph(path)
        if host == "management.azure.com":
            return self._arm(path)
        return self._hcp(path)

    def _graph(self, path):
        if path == "/v1.0/applications":
            return reply(
                {"value": [{"id": "o1", "appId": "a1", "displayName": "app-azure-platform-x", "passwordCredentials": ["P"]}]}
            )
        if path.endswith("federatedIdentityCredentials"):
            return reply({"value": [{"name": "f", "issuer": "i", "subject": "s", "audiences": ["a"]}]})
        if path == "/v1.0/servicePrincipals":
            return reply({"value": [{"id": "sp1", "displayName": "d", "accountEnabled": True}]})
        return reply({"value": []})

    def _arm(self, path):
        if path.endswith("roleAssignments"):
            return reply({"value": [{"properties": {"principalId": "p", "scope": "/s"}}]})
        return reply({"value": []})

    def _hcp(self, path):
        if path == "/api/v2/organizations/org/projects":
            return reply({"data": [{"id": "prj-1", "attributes": {"name": "azure-platform"}}]})
        if path == "/api/v2/organizations/org/workspaces":
            return reply({"data": [{"id": name, "attributes": {"name": name}} for name in self.workspaces]})
        if path.startswith("/api/v2/workspaces/") and path.count("/") == 4:
            name = path.split("/")[-1]
            if name not in self.workspaces:
                return 404, {}, b""
            return reply({"data": {"id":name, "attributes":{"name":name},
                          "relationships":{"project":{"data":{"id":"prj-1"}}}}})
        if path.endswith("current-state-version"):
            name = path.split("/")[-2]
            if name in self.without_state:
                return 404, {}, b""
            if name in self.broken:
                return 403, {}, b""
            url = f"https://app.terraform.io/download/{name}"
            return reply({"data": {"id": f"sv-{name}", "attributes": {"serial": 7, "hosted-state-download-url": url}}})
        if path.startswith("/download/"):
            name = path.rsplit("/", 1)[-1]
            return 302, {"Location": f"https://archivist.terraform.io/v1/object/{name}?signature=SIGNED"}, b""
        if path.endswith("/vars"):
            return reply(
                {"data": [{"attributes": {"key": "k", "category": "env", "sensitive": False, "value": "VALUE"}}]}
            )
        if path == "/api/v2/team-projects":
            return 404, {}, b""
        return reply({"data": []})

    def send_stream(self, method, url, headers, body, sink):
        status, response_headers, data = self.send(method, url, headers, body)
        for offset in range(0, len(data), 7):
            sink.write(data[offset : offset + 7])
        return status, response_headers

    def client(self):
        return Client(send=self.send, send_stream=self.send_stream, sleep=lambda seconds: None)

    def run(
        self,
        workspace_runner=backup.back_up_workspace,
        environment=ENVIRONMENT,
        scope="platform",
        now=NOW,
    ):
        job.run(environment, now, scope, self.client(), workspace_runner)

    def paths(self, prefix):
        return [path for path in self.blobs if path.startswith(f"/tfstate-backups/{prefix}")]


class JobTest(unittest.TestCase):
    def test_copies_every_state_and_marks_success(self):
        cloud = FakeCloud()
        with self.assertLogs("state-backup", "INFO") as logs:
            cloud.run()

        copies = cloud.paths("azure-platform/")
        self.assertEqual(
            sorted(copies),
            [
                "/tfstate-backups/azure-platform/governance/governance/2026/01/02/163000Z-sv-governance.tfstate",
                "/tfstate-backups/azure-platform/management/management/2026/01/02/163000Z-sv-management.tfstate",
            ],
        )
        headers, body = cloud.blobs[copies[0]]
        self.assertEqual(body, STATE)
        self.assertEqual(headers["If-None-Match"], "*")
        self.assertEqual(headers["Content-Length"], str(len(STATE)))
        self.assertEqual(headers["x-ms-meta-sha256"], hashlib.sha256(STATE).hexdigest())
        self.assertEqual(headers["Content-MD5"], base64.b64encode(hashlib.md5(STATE, usedforsecurity=False).digest()).decode())
        self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        _, state_run_body = cloud.blobs[cloud.paths("state-runs/")[0]]
        state_run = json.loads(state_run_body)
        self.assertTrue(state_run["complete"])
        self.assertEqual(state_run["failures"], [])
        self.assertEqual([entry["status"] for entry in state_run["workspaces"]], ["copied", "copied"])
        self.assertEqual(len(cloud.paths("runs/2026/01/02/")), 1)
        self.assertNotIn("STATE-SECRET", "\n".join(logs.output))
        self.assertNotIn("SIGNED", "\n".join(logs.output))

    def test_sends_each_token_only_to_its_own_service(self):
        cloud = FakeCloud()
        cloud.run()
        for method, url, headers in cloud.requests:
            host = urllib.parse.urlsplit(url).hostname
            sent = headers.get("Authorization", "")
            if host == "app.terraform.io":
                self.assertEqual(sent, "Bearer HCP-TOKEN")
            elif host == "archivist.terraform.io":
                self.assertEqual(sent, "")
            elif host != "localhost":
                self.assertNotIn("HCP-TOKEN", sent)

    def test_only_creates_new_blobs(self):
        cloud = FakeCloud()
        cloud.run()
        storage = [(method, headers) for method, url, headers in cloud.requests if "blob.core" in url]
        self.assertTrue(storage)
        for method, headers in storage:
            self.assertEqual(method, "PUT")
            self.assertEqual(headers["If-None-Match"], "*")

    def test_missing_state_and_replacement_never_count_as_fresh(self):
        for change in ({"id":"replacement"}, {"lineage":"changed"}, {}):
            cloud = FakeCloud(without_state=() if change else ("management",))
            bindings = json.loads(ENVIRONMENT["WORKSPACE_BINDINGS"])
            bindings["azure-platform/management"].update(change)
            expected = ["Backup failed for workspace management: workspace not visible",
                        "Settings export failed for hcp: GET app.terraform.io returned 404"]
            if "lineage" in change:
                expected = ["Backup failed for workspace management: ValueError"]
            elif not change:
                expected = ["Backup failed for workspace management: RuntimeError"]
            with self.assertLogs("state-backup", level="WARNING") as captured:
                with self.assertRaises(RuntimeError):
                    cloud.run(environment={**ENVIRONMENT, "WORKSPACE_BINDINGS": json.dumps(bindings)})
            self.assertCountEqual(captured.output, ["ERROR:state-backup:" + text for text in expected])
            self.assertEqual(cloud.paths("runs/"), [])
            self.assertEqual(len(cloud.paths("azure-platform/governance/")), 1)
            if change:
                self.assertEqual(cloud.paths("azure-platform/management/"), [])

    def test_scheduled_scopes_route_platform_first_and_workloads_later(self):
        environment = {
            **ENVIRONMENT,
            "PLATFORM_WORKSPACES": json.dumps({"azure-platform": ["governance"]}),
        }

        platform = FakeCloud()
        platform.run(environment=environment, scope="platform")
        self.assertEqual(len(platform.paths("azure-platform/governance/")), 1)
        self.assertEqual(platform.paths("azure-platform/management/"), [])
        self.assertEqual(len(platform.paths("settings/")), 1)
        self.assertTrue(platform.paths("runs/")[0].endswith("-platform.json"))

        workload = FakeCloud()
        workload.run(environment=environment, scope="workload")
        self.assertEqual(workload.paths("azure-platform/governance/"), [])
        self.assertEqual(len(workload.paths("azure-platform/management/")), 1)
        self.assertTrue(workload.paths("settings/")[0].endswith("-workload.json"))
        self.assertNotIn("governance", workload.blobs[workload.paths("settings/")[0]][1].decode())
        self.assertTrue(workload.paths("runs/")[0].endswith("-workload.json"))

    def test_large_workload_variables_cannot_break_platform_completion(self):
        env = {**ENVIRONMENT, "PLATFORM_WORKSPACES": json.dumps({"azure-platform": ["governance"]})}
        cloud = FakeCloud()
        original = cloud._hcp
        queried = []
        def answer(path):
            if path.endswith("/management/vars"):
                queried.append(path)
                return reply({"data": [{}] * 201})
            return original(path)
        cloud._hcp = answer
        cloud.run(environment=env)
        self.assertFalse(queried)
        self.assertEqual(len(cloud.paths("runs/")), 1)
        with self.assertLogs("state-backup", level="WARNING") as captured:
            with self.assertRaisesRegex(RuntimeError, "settings:hcp"):
                cloud.run(environment=env, scope="workload")
        self.assertCountEqual(captured.output, [
            "ERROR:state-backup:Settings export failed for hcp: RuntimeError",
        ])
        self.assertTrue(queried)
        self.assertEqual(len(cloud.paths("runs/")), 1)

    def test_new_workspace_routes_to_workload_and_requires_inventory_update(self):
        environment = {
            **ENVIRONMENT,
            "EXPECTED_WORKSPACES": json.dumps({"azure-platform": ["governance"]}),
            "PLATFORM_WORKSPACES": json.dumps({"azure-platform": ["governance"]}),
        }
        cloud = FakeCloud(workspaces=("governance", "new-application"))
        with self.assertRaisesRegex(RuntimeError, "inventory:azure-platform/new-application"):
            cloud.run(environment=environment, scope="workload")
        self.assertEqual(cloud.paths("azure-platform/governance/"), [])
        self.assertEqual(len(cloud.paths("azure-platform/new-application/")), 0)
        self.assertEqual(len(cloud.paths("workspace-runs/azure-platform/new-application/copied/")), 0)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_one_failure_keeps_other_copies_and_writes_no_success_marker(self):
        cloud = FakeCloud(broken=("governance",))
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(RuntimeError, "governance"):
            cloud.run()
        self.assertEqual(len(cloud.paths("azure-platform/management/")), 1)
        self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(len(cloud.paths("settings/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_timeout_and_crash_continue_without_success_marker(self):
        for failure in ("workspace worker timed out", "workspace worker crashed"):
            with self.subTest(failure=failure):
                cloud = FakeCloud()
                attempted = []

                def runner(hcp, writer, project, workspace_id, name, date, time, approved_lineage):
                    attempted.append(name)
                    if name == "governance":
                        raise workspace_process.WorkspaceProcessError(failure)
                    return backup.back_up_workspace(hcp, writer, project, workspace_id, name, date, time, approved_lineage)

                with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(RuntimeError, "governance"):
                    cloud.run(workspace_runner=runner)
                self.assertEqual(attempted, ["governance", "management"])
                self.assertEqual(len(cloud.paths("azure-platform/management/")), 1)
                self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
                self.assertEqual(len(cloud.paths("state-runs/")), 1)
                self.assertEqual(cloud.paths("runs/"), [])

    def test_workspace_result_failure_keeps_later_evidence_but_blocks_completion(self):
        cloud = FakeCloud(failed_writes=("/workspace-runs/azure-platform/governance/governance/copied/",))
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(
            RuntimeError, "result:azure-platform/governance"
        ):
            cloud.run()
        self.assertEqual(len(cloud.paths("azure-platform/governance/")), 1)
        self.assertEqual(len(cloud.paths("azure-platform/management/")), 1)
        self.assertEqual(len(cloud.paths("workspace-runs/azure-platform/management/management/copied/")), 1)
        _, aggregate_body = cloud.blobs[cloud.paths("state-runs/")[0]]
        self.assertFalse(json.loads(aggregate_body)["complete"])
        self.assertEqual(len(cloud.paths("settings/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_state_run_marker_failure_keeps_settings_but_blocks_completion(self):
        cloud = FakeCloud(failed_writes=("/state-runs/",))
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(
            RuntimeError, "state-run:platform"
        ):
            cloud.run()
        self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
        self.assertEqual(len(cloud.paths("settings/")), 1)
        self.assertEqual(cloud.paths("state-runs/"), [])
        self.assertEqual(cloud.paths("runs/"), [])

    def test_complete_marker_failure_never_looks_complete(self):
        cloud = FakeCloud(failed_writes=("/runs/",))
        with self.assertRaisesRegex(HttpError, "returned 500"):
            cloud.run()
        self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(len(cloud.paths("settings/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_overdeep_workload_cannot_suppress_platform_or_later_workspace_evidence(self):
        depth = state_metadata.MAX_JSON_DEPTH
        state = b'{"serial":7,"lineage":"line-1","outputs":' + b"[" * depth + b"0" + b"]" * depth + b"}"
        environment = {
            **ENVIRONMENT,
            "EXPECTED_WORKSPACES": json.dumps(
                {"azure-platform": ["governance", "bad-application", "good-application"]}
            ),
            "PLATFORM_WORKSPACES": json.dumps({"azure-platform": ["governance"]}),
        }
        workspaces = ("governance", "bad-application", "good-application")

        platform = FakeCloud(workspaces=workspaces, states={"bad-application": state})
        platform.run(environment=environment, scope="platform")
        self.assertEqual(len(platform.paths("azure-platform/governance/")), 1)
        self.assertTrue(platform.paths("runs/")[0].endswith("-platform.json"))

        workload = FakeCloud(workspaces=workspaces, states={"bad-application": state})
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(
            RuntimeError, "bad-application"
        ):
            workload.run(environment=environment, scope="workload")
        self.assertEqual(workload.paths("azure-platform/bad-application/"), [])
        self.assertEqual(len(workload.paths("azure-platform/good-application/")), 1)
        failed_path = workload.paths("workspace-runs/azure-platform/bad-application/")
        copied_path = workload.paths("workspace-runs/azure-platform/good-application/")
        self.assertEqual(len(failed_path), 1)
        self.assertEqual(len(copied_path), 1)
        self.assertIn("/failed/", failed_path[0])
        self.assertEqual(
            json.loads(workload.blobs[failed_path[0]][1]),
            {
                "error": "ValueError",
                "finished": NOW.isoformat(),
                "project": "azure-platform",
                "status": "failed",
                "workspace": "bad-application",
                "workspaceId": "bad-application",
            },
        )
        copied = json.loads(workload.blobs[copied_path[0]][1])
        self.assertEqual(copied["status"], "copied")
        self.assertEqual(
            copied["blob"],
            "azure-platform/good-application/good-application/2026/01/02/163000Z-sv-good-application.tfstate",
        )
        _, aggregate_body = workload.blobs[workload.paths("state-runs/")[0]]
        aggregate = json.loads(aggregate_body)
        self.assertFalse(aggregate["complete"])
        self.assertEqual(aggregate["failures"], ["azure-platform/bad-application"])
        self.assertEqual([entry["status"] for entry in aggregate["workspaces"]], ["failed", "copied"])
        self.assertEqual(workload.paths("runs/"), [])

    def test_no_visible_workspaces_writes_failed_inventory_results(self):
        cloud = FakeCloud(workspaces=())
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(RuntimeError, "azure-platform/governance"):
            cloud.run()
        self.assertEqual(len(cloud.paths("workspace-runs/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_missing_expected_workspace_is_an_explicit_partial_failure(self):
        cloud = FakeCloud(workspaces=("governance",))
        with self.assertLogs("state-backup", level="WARNING") as captured:
            with self.assertRaisesRegex(RuntimeError, "missing:azure-platform/management"):
                cloud.run()
        self.assertCountEqual(captured.output, [
            "ERROR:state-backup:Backup failed for workspace management: workspace not visible",
            "ERROR:state-backup:Settings export failed for hcp: GET app.terraform.io returned 404",
        ])
        missing = cloud.paths("workspace-runs/azure-platform/management/management/failed/")
        self.assertEqual(len(missing), 1)
        self.assertEqual(json.loads(cloud.blobs[missing[0]][1])["error"], "workspace not visible")
        _, aggregate_body = cloud.blobs[cloud.paths("state-runs/")[0]]
        self.assertFalse(json.loads(aggregate_body)["complete"])
        self.assertEqual(cloud.paths("runs/"), [])

    def test_missing_expected_inventory_configuration_fails_closed(self):
        environment = {key: value for key, value in ENVIRONMENT.items() if key != "EXPECTED_WORKSPACES"}
        with self.assertRaisesRegex(RuntimeError, "invalid EXPECTED_WORKSPACES"):
            FakeCloud().run(environment=environment)

    def test_production_run_selects_subprocess_runner(self):
        cloud = FakeCloud()
        with mock.patch.object(
            job, "SubprocessWorkspaceRunner", return_value=backup.back_up_workspace
        ) as isolated_runner:
            job.run(ENVIRONMENT, NOW, "platform", cloud.client())
        isolated_runner.assert_called_once_with(ENVIRONMENT)
        self.assertEqual(len(cloud.paths("azure-platform/")), 2)

    def test_settings_export_keeps_no_values_or_unlisted_fields(self):
        cloud = FakeCloud()
        cloud.run()
        _, body = cloud.blobs[cloud.paths("settings/")[0]]
        text = body.decode()
        self.assertNotIn("VALUE", text)
        self.assertNotIn("passwordCredentials", text)
        self.assertNotIn("HCP-TOKEN", text)
        settings = json.loads(text)
        self.assertEqual([item["subscriptionId"] for item in settings["azureRbac"]], ["sub-a", "sub-b"])
        self.assertEqual(settings["hcp"]["visibleToBackupTeam"]["teamProjectAccess"], {"unavailable": 404})
        self.assertEqual(settings["entra"][0]["federatedCredentials"][0]["subject"], "s")


class ClientTest(unittest.TestCase):
    def test_refuses_plain_http_and_unlisted_hosts(self):
        client = Client(send=lambda *args: self.fail("request was sent"))
        for url in ("http://app.terraform.io/x", "https://example.com/x"):
            with self.assertRaises(HttpError):
                client.request("GET", url, allowed_hosts={"app.terraform.io"})

    def test_refuses_redirect_to_an_unlisted_host(self):
        client = Client(send=lambda *args: (302, {"location": "https://example.com/x"}, b""))
        with self.assertRaises(HttpError):
            client.request("GET", "https://app.terraform.io/x", allowed_hosts={"app.terraform.io"})

    def test_errors_hide_the_path_and_query(self):
        client = Client(send=lambda *args: (403, {}, b"body"))
        with self.assertRaises(HttpError) as caught:
            client.request("GET", "https://archivist.terraform.io/object?signature=SIGNED")
        self.assertEqual(str(caught.exception), "GET archivist.terraform.io returned 403")

    def test_retries_temporary_errors(self):
        answers = [(503, {}, b""), (200, {}, b"ok")]
        client = Client(send=lambda *args: answers.pop(0), sleep=lambda seconds: None)
        self.assertEqual(client.request("GET", "https://app.terraform.io/x"), b"ok")

    def test_refuses_oversized_responses(self):
        client = Client(send=lambda *args: (200, {}, b"123456"), sleep=lambda seconds: None)
        with self.assertRaises(HttpError) as caught:
            client.request("GET", "https://app.terraform.io/x", max_bytes=5)
        self.assertEqual(str(caught.exception), "GET app.terraform.io returned response too large")

    def test_streams_response_to_file_while_hashing(self):
        def send_stream(method, url, headers, body, sink):
            for chunk in (b'{"serial":', b'7,"lineage":"line-1"}'):
                sink.write(chunk)
            return 200, {}

        client = Client(send_stream=send_stream, sleep=lambda seconds: None)
        with tempfile.TemporaryFile() as destination:
            streamed = client.request_to_file("GET", "https://app.terraform.io/state", destination, max_bytes=64)
            data = destination.read()
        self.assertEqual(data, b'{"serial":7,"lineage":"line-1"}')
        self.assertEqual(streamed.size, len(data))
        self.assertEqual(streamed.sha256, hashlib.sha256(data).hexdigest())
        self.assertEqual(
            streamed.content_md5,
            base64.b64encode(hashlib.md5(data, usedforsecurity=False).digest()).decode(),
        )

    def test_stream_limit_rejects_before_extra_write(self):
        def send_stream(method, url, headers, body, sink):
            sink.write(b"123")
            sink.write(b"456")
            return 200, {}

        client = Client(send_stream=send_stream, sleep=lambda seconds: None)
        with tempfile.TemporaryFile() as destination, self.assertRaisesRegex(HttpError, "response too large"):
            client.request_to_file("GET", "https://app.terraform.io/state", destination, max_bytes=5)

    def test_stream_retry_discards_partial_response(self):
        attempts = 0

        def send_stream(method, url, headers, body, sink):
            nonlocal attempts
            attempts += 1
            sink.write(b"partial" if attempts == 1 else STATE)
            return (503 if attempts == 1 else 200), {}

        client = Client(send_stream=send_stream, sleep=lambda seconds: None)
        with tempfile.TemporaryFile() as destination:
            streamed = client.request_to_file("GET", "https://app.terraform.io/state", destination)
            self.assertEqual(destination.read(), STATE)
        self.assertEqual(streamed.sha256, hashlib.sha256(STATE).hexdigest())

    def test_rewinds_file_upload_for_retry(self):
        uploads = []

        def send(method, url, headers, body):
            uploads.append(body.read())
            return (503 if len(uploads) == 1 else 201), {}, b""

        client = Client(send=send, sleep=lambda seconds: None)
        self.assertEqual(client.request("PUT", "https://acct.blob.core.windows.net/state", body=io.BytesIO(STATE)), b"")
        self.assertEqual(uploads, [STATE, STATE])


class StateMetadataTest(unittest.TestCase):
    def test_extracts_metadata_without_deserializing_state_values(self):
        state = (
            b'{"\\u0073erial":7,"lineage":"line-1","resources":['
            + b'{"values":[0,1,2]},' * 1000
            + b"{}]}"
        )
        loads = json.loads

        def bounded_loads(token):
            self.assertLessEqual(len(token), state_metadata.MAX_METADATA_TOKEN_BYTES)
            return loads(token)

        with mock.patch.object(state_metadata.json, "loads", side_effect=bounded_loads) as decode:
            self.assertEqual(state_metadata.read_state_metadata(state), (7, "line-1"))
        self.assertEqual(decode.call_count, 2)

    def test_rejects_oversized_metadata_tokens(self):
        state = b'{"serial":7,"lineage":"' + b"x" * state_metadata.MAX_METADATA_TOKEN_BYTES + b'"}'
        with self.assertRaisesRegex(ValueError, "metadata exceeds"):
            state_metadata.read_state_metadata(state)

    def test_rejects_control_characters_in_blob_metadata(self):
        with self.assertRaisesRegex(ValueError, "invalid lineage"):
            state_metadata.read_state_metadata(json.dumps({"serial": 7, "lineage": "a\r\n b"}).encode())

    def test_uses_last_duplicate_metadata_value(self):
        state = b'{"serial":6,"lineage":"old","serial":7,"lineage":"line-1"}'
        self.assertEqual(state_metadata.read_state_metadata(state), (7, "line-1"))

    def test_reads_metadata_from_read_only_mapping(self):
        state = b'{"serial":7,"lineage":"line-1","complete":true}'
        with tempfile.TemporaryFile() as state_file:
            state_file.write(state)
            state_file.flush()
            with mmap.mmap(state_file.fileno(), len(state), access=mmap.ACCESS_READ) as mapped:
                self.assertEqual(state_metadata.read_state_metadata(mapped), (7, "line-1"))


class WorkspaceProcessTest(unittest.TestCase):
    def test_real_child_isolates_failure_then_returns_digest(self):
        runner = workspace_process.SubprocessWorkspaceRunner(
            ENVIRONMENT, worker_path=pathlib.Path(__file__).with_name("fake_worker.py")
        )
        with self.assertRaisesRegex(workspace_process.WorkspaceProcessError, "ValueError"):
            runner(None, None, "azure-platform", "invalid", "invalid", "2026/01/02", "163000Z", "line-1")
        with self.assertRaisesRegex(workspace_process.WorkspaceProcessError, "ValueError"):
            runner(None, None, "azure-platform", "management", "management", "2026/01/02", "163000Z", "wrong-lineage")
        entry = runner(None, None, "azure-platform", "management", "management", "2026/01/02", "163000Z", "line-1")
        self.assertEqual(entry["sha256"], hashlib.sha256(STATE).hexdigest())
        self.assertEqual(entry["workspace"], "management")

    def test_successful_worker_result_preserves_manifest_entry(self):
        entry = {
            "workspace": "governance",
            "status": "copied",
            "stateVersion": "sv-governance",
            "serial": 7,
            "lineage": "line-1",
            "sha256": hashlib.sha256(STATE).hexdigest(),
            "blob": "azure-platform/governance/governance/2026/01/02/163000Z-sv-governance.tfstate",
        }
        process = mock.Mock(returncode=0)
        process.communicate.return_value = (json.dumps({"ok": True, "entry": entry}).encode(), None)
        runner = workspace_process.SubprocessWorkspaceRunner(
            ENVIRONMENT,
            popen=mock.Mock(return_value=process),
        )

        self.assertEqual(
            runner(None, None, "azure-platform", "governance", "governance", "2026/01/02", "163000Z", "line-1"),
            entry,
        )

    def test_timeout_kills_worker_without_secrets_in_argv(self):
        process = mock.Mock()
        process.communicate.side_effect = [
            subprocess.TimeoutExpired("workspace-worker", workspace_process.WORKSPACE_TIMEOUT_SECONDS),
            (b"", None),
        ]
        popen = mock.Mock(return_value=process)
        runner = workspace_process.SubprocessWorkspaceRunner(ENVIRONMENT, popen=popen)

        with self.assertRaisesRegex(workspace_process.WorkspaceProcessError, "timed out"):
            runner(None, None, "azure-platform", "governance", "governance", "2026/01/02", "163000Z", "line-1")

        command = popen.call_args.args[0]
        self.assertNotIn("HCP-TOKEN", " ".join(command))
        self.assertNotIn(ENVIRONMENT["IDENTITY_HEADER"], " ".join(command))
        self.assertEqual(popen.call_args.kwargs["stderr"], subprocess.DEVNULL)
        process.kill.assert_called_once_with()

    def test_nonzero_worker_exit_is_a_crash(self):
        process = mock.Mock(returncode=9)
        process.communicate.return_value = (b"", None)
        runner = workspace_process.SubprocessWorkspaceRunner(
            ENVIRONMENT,
            popen=mock.Mock(return_value=process),
        )
        with self.assertRaisesRegex(workspace_process.WorkspaceProcessError, "crashed"):
            runner(None, None, "azure-platform", "governance", "governance", "2026/01/02", "163000Z", "line-1")


class MultiProjectAndPartialFailureTest(unittest.TestCase):
    def test_backs_up_multiple_projects_and_deduplicates_entra_prefixes(self):
        cloud = FakeCloud()
        orig_hcp = cloud._hcp
        orig_graph = cloud._graph

        def multi_hcp(path):
            if path == "/api/v2/organizations/org/projects":
                return reply(
                    {
                        "data": [
                            {"id": "prj-1", "attributes": {"name": "azure-platform"}},
                            {"id": "prj-2", "attributes": {"name": "lz-workloads"}},
                        ]
                    }
                )
            if path.startswith("/api/v2/workspaces/second-") and path.count("/") == 4:
                alias = path.split("/")[-1]
                return reply({"data": {"id":alias,"attributes":{"name":alias[7:]},
                              "relationships":{"project":{"data":{"id":"prj-2"}}}}})
            if "/workspaces/second-" in path:
                path = path.replace("/workspaces/second-", "/workspaces/")
            return orig_hcp(path)

        def multi_graph(path):
            if path == "/v1.0/applications":
                return reply(
                    {
                        "value": [
                            {"id": "o1", "appId": "a1", "displayName": "app-azure-platform-x"},
                            {"id": "o2", "appId": "a2", "displayName": "app-lz-y"},
                        ]
                    }
                )
            return orig_graph(path)

        cloud._hcp = multi_hcp
        cloud._graph = multi_graph
        env = {
            **ENVIRONMENT,
            "HCP_PROJECT": "azure-platform,lz-workloads",
            "WORKSPACE_BINDINGS": json.dumps({**json.loads(ENVIRONMENT["WORKSPACE_BINDINGS"]),
                **{f"lz-workloads/{name}":{"id":f"second-{name}","lineage":"line-1"}
                   for name in ("governance","management")}}),
            "EXPECTED_WORKSPACES": json.dumps(
                {
                    "azure-platform": ["governance", "management"],
                    "lz-workloads": ["governance", "management"],
                }
            ),
            "PLATFORM_WORKSPACES": json.dumps(
                {
                    "azure-platform": ["governance", "management"],
                    "lz-workloads": ["governance", "management"],
                }
            ),
            "EXPORT_APP_NAME_PREFIX": "app-azure-platform-,app-lz-",
        }
        cloud.run(environment=env)
        self.assertEqual(len(cloud.paths("azure-platform/")), 2)
        self.assertEqual(len(cloud.paths("lz-workloads/")), 2)
        self.assertEqual(len(cloud.paths("workspace-runs/azure-platform/")), 2)
        self.assertEqual(len(cloud.paths("workspace-runs/lz-workloads/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(len(cloud.paths("runs/")), 1)
        _, body = cloud.blobs[cloud.paths("settings/")[0]]
        settings = json.loads(body.decode())
        self.assertEqual([p["project"] for p in settings["hcp"]["projects"]], ["azure-platform", "lz-workloads"])
        self.assertEqual([a["appId"] for a in settings["entra"]], ["a1", "a2"])

    def test_settings_failure_writes_state_runs_but_not_runs(self):
        cloud = FakeCloud()
        orig_graph = cloud._graph

        def failing_graph(path):
            if path == "/v1.0/applications":
                return 403, {}, b""
            return orig_graph(path)

        cloud._graph = failing_graph
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(RuntimeError, "settings:entra"):
            cloud.run()
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])



class DiscoveryLimits(unittest.TestCase):
    def test_loop_and_oversized_inventory(self):
        for entries in ([], [{}]*201):
            client = mock.Mock()
            client.request.return_value = json.dumps({"data": entries, "links": {"next":"https://app.terraform.io/api/v2/repeat"}}).encode()
            hcp = job.Hcp(client,"fake","org")
            with self.assertRaises(RuntimeError):
                list(hcp.pages("/repeat"))
            self.assertEqual(client.request.call_count, 1)

    def test_deadline_reserves_manifest_time(self):
        cloud = FakeCloud()
        with self.assertLogs("state-backup", level="WARNING") as captured:
            with mock.patch.object(backup, "monotonic", return_value=float("inf")), self.assertRaises(RuntimeError):
                cloud.run()
        self.assertCountEqual(captured.output, [
            "ERROR:state-backup:Backup failed for workspace governance: TimeoutError",
            "ERROR:state-backup:Backup failed for workspace management: TimeoutError",
        ])
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertFalse(cloud.paths("runs/"))


if __name__ == "__main__":
    unittest.main()
