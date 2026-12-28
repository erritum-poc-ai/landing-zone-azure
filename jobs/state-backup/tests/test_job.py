import base64
import datetime
import hashlib
import json
import pathlib
import sys
import unittest
import urllib.parse

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import job  # noqa: E402
from http_client import Client, HttpError  # noqa: E402

NOW = datetime.datetime(2026, 1, 2, 16, 30, 0, tzinfo=datetime.timezone.utc)
STATE = json.dumps({"version": 4, "serial": 7, "lineage": "line-1", "outputs": {"x": "STATE-SECRET"}}).encode()
VAULT_HOST = "kv.vault.azure.net"
ENVIRONMENT = {
    "IDENTITY_ENDPOINT": "http://localhost/token",
    "IDENTITY_HEADER": "identity-header",
    "AZURE_CLIENT_ID": "client",
    "BACKUP_BLOB_ENDPOINT": "https://acct.blob.core.windows.net/",
    "BACKUP_CONTAINER": "tfstate-backups",
    "HCP_TOKEN_SECRET_URI": f"https://{VAULT_HOST}/secrets/hcp-token",
    "HCP_ORGANIZATION": "org",
    "HCP_PROJECT": "azure-pilot",
    "EXPORT_SUBSCRIPTION_IDS": "sub-a,sub-b",
    "EXPORT_APP_NAME_PREFIX": "app-azure-pilot-",
}


def reply(document, status=200):
    return status, {}, json.dumps(document).encode()


class FakeCloud:
    """Answers the requests of one run and records what was sent."""

    def __init__(self, workspaces=("governance", "management"), broken=(), without_state=()):
        self.workspaces = workspaces
        self.broken = broken
        self.without_state = without_state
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
            self.blobs[urllib.parse.unquote(path)] = (headers, body)
            return 201, {}, b""
        if host == "archivist.terraform.io":
            return 200, {}, STATE
        if host == "graph.microsoft.com":
            return self._graph(path)
        if host == "management.azure.com":
            return self._arm(path)
        return self._hcp(path)

    def _graph(self, path):
        if path == "/v1.0/applications":
            return reply(
                {"value": [{"id": "o1", "appId": "a1", "displayName": "app-azure-pilot-x", "passwordCredentials": ["P"]}]}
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
            return reply({"data": [{"id": "prj-1", "attributes": {"name": "azure-pilot"}}]})
        if path == "/api/v2/organizations/org/workspaces":
            return reply({"data": [{"id": name, "attributes": {"name": name}} for name in self.workspaces]})
        if path.endswith("current-state-version"):
            name = path.split("/")[-2]
            if name in self.without_state:
                return 404, {}, b""
            if name in self.broken:
                return 403, {}, b""
            url = f"https://app.terraform.io/download/{name}"
            return reply({"data": {"id": f"sv-{name}", "attributes": {"serial": 7, "hosted-state-download-url": url}}})
        if path.startswith("/download/"):
            return 302, {"Location": "https://archivist.terraform.io/v1/object/SIGNED"}, b""
        if path.endswith("/vars"):
            return reply(
                {"data": [{"attributes": {"key": "k", "category": "env", "sensitive": False, "value": "VALUE"}}]}
            )
        if path == "/api/v2/team-projects":
            return 404, {}, b""
        return reply({"data": []})

    def run(self):
        job.run(ENVIRONMENT, NOW, Client(send=self.send, sleep=lambda seconds: None))

    def paths(self, prefix):
        return [path for path in self.blobs if path.startswith(f"/tfstate-backups/{prefix}")]


class JobTest(unittest.TestCase):
    def test_copies_every_state_and_marks_success(self):
        cloud = FakeCloud()
        with self.assertLogs("state-backup", "INFO") as logs:
            cloud.run()

        copies = cloud.paths("azure-pilot/")
        self.assertEqual(
            sorted(copies),
            [
                "/tfstate-backups/azure-pilot/governance/2026/01/02/163000Z-sv-governance.tfstate",
                "/tfstate-backups/azure-pilot/management/2026/01/02/163000Z-sv-management.tfstate",
            ],
        )
        headers, body = cloud.blobs[copies[0]]
        self.assertEqual(body, STATE)
        self.assertEqual(headers["If-None-Match"], "*")
        self.assertEqual(headers["x-ms-meta-sha256"], hashlib.sha256(STATE).hexdigest())
        self.assertEqual(headers["Content-MD5"], base64.b64encode(hashlib.md5(STATE, usedforsecurity=False).digest()).decode())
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

    def test_workspace_without_state_is_not_a_failure(self):
        cloud = FakeCloud(without_state=("management",))
        cloud.run()
        self.assertEqual(len(cloud.paths("azure-pilot/")), 1)
        self.assertEqual(len(cloud.paths("runs/")), 1)

    def test_one_failure_keeps_other_copies_and_writes_no_success_marker(self):
        cloud = FakeCloud(broken=("governance",))
        with self.assertLogs("state-backup", "ERROR"), self.assertRaisesRegex(RuntimeError, "governance"):
            cloud.run()
        self.assertEqual(len(cloud.paths("azure-pilot/management/")), 1)
        self.assertEqual(len(cloud.paths("settings/")), 1)
        self.assertEqual(cloud.paths("runs/"), [])

    def test_no_visible_workspaces_is_a_failure(self):
        with self.assertRaisesRegex(RuntimeError, "no workspaces"):
            FakeCloud(workspaces=()).run()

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
                            {"id": "prj-1", "attributes": {"name": "azure-pilot"}},
                            {"id": "prj-2", "attributes": {"name": "lz-workloads"}},
                        ]
                    }
                )
            return orig_hcp(path)

        def multi_graph(path):
            if path == "/v1.0/applications":
                return reply(
                    {
                        "value": [
                            {"id": "o1", "appId": "a1", "displayName": "app-azure-pilot-x"},
                            {"id": "o2", "appId": "a2", "displayName": "app-lz-y"},
                        ]
                    }
                )
            return orig_graph(path)

        cloud._hcp = multi_hcp
        cloud._graph = multi_graph
        env = {
            **ENVIRONMENT,
            "HCP_PROJECT": "azure-pilot,lz-workloads",
            "EXPORT_APP_NAME_PREFIX": "app-azure-pilot-,app-lz-",
        }
        job.run(env, NOW, Client(send=cloud.send, sleep=lambda seconds: None))
        self.assertEqual(len(cloud.paths("azure-pilot/")), 2)
        self.assertEqual(len(cloud.paths("lz-workloads/")), 2)
        self.assertEqual(len(cloud.paths("state-runs/")), 1)
        self.assertEqual(len(cloud.paths("runs/")), 1)
        _, body = cloud.blobs[cloud.paths("settings/")[0]]
        settings = json.loads(body.decode())
        self.assertEqual([p["project"] for p in settings["hcp"]["projects"]], ["azure-pilot", "lz-workloads"])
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


if __name__ == "__main__":
    unittest.main()
