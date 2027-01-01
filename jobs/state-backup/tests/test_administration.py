import json
import unittest

from test_job import ENVIRONMENT, FakeCloud, reply

ADMIN = "platform-administration"
NAMES = ["cloudflare-credentials", "github-admin"]


class AdministrationCloud(FakeCloud):
    readable = True
    current = None

    def _hcp(self, path):
        if path == "/api/v2/organizations/org/projects":
            return reply({"data": [{"id": "prj-1", "attributes": {"name": "azure-platform"}},
                                   {"id": "prj-2", "attributes": {"name": ADMIN}}]})
        name = path.split("/")[-1]
        if name in NAMES and path.startswith("/api/v2/workspaces/"):
            self.admin_requests.append(name)
            return reply({"data": {
                "id": name,
                "attributes": {"name": name, "permissions": {"can-read-state-versions": self.readable}},
                "relationships": {"project": {"data": {"id": "prj-2"}},
                                  "current-state-version": {"data": self.current}},
            }})
        return super()._hcp(path)


class AdministrationTests(unittest.TestCase):
    def setUp(self):
        self.cloud = AdministrationCloud()
        self.cloud.admin_requests = []
        self.env = dict(ENVIRONMENT, HCP_PROJECT="azure-platform," + ADMIN)
        for key in ("EXPECTED_WORKSPACES", "PLATFORM_WORKSPACES"):
            self.env[key] = json.dumps({**json.loads(self.env[key]), ADMIN: NAMES})
        self.bind(None)

    def bind(self, lineage):
        self.env["WORKSPACE_BINDINGS"] = json.dumps({
            **json.loads(ENVIRONMENT["WORKSPACE_BINDINGS"]),
            f"{ADMIN}/{NAMES[0]}": {"id": NAMES[0], "lineage": "line-1"},
            f"{ADMIN}/{NAMES[1]}": {"id": NAMES[1], "lineage": lineage},
        })

    def test_empty_workspace_is_observed_without_claiming_a_copy(self):
        self.cloud.run(environment=self.env)
        self.assertTrue(self.cloud.paths(f"{ADMIN}/cloudflare-credentials/"))
        self.assertTrue(self.cloud.paths("azure-platform/governance/"))
        self.assertFalse(self.cloud.paths(f"{ADMIN}/github-admin/"))
        self.assertTrue(self.cloud.paths(f"workspace-runs/{ADMIN}/github-admin/github-admin/awaiting-first-state/"))

    def test_first_state_requires_approval(self):
        self.cloud.current = {"id": "sv-github-admin"}
        with self.assertLogs("state-backup", level="WARNING") as captured:
            with self.assertRaisesRegex(RuntimeError, "github-admin"):
                self.cloud.run(environment=self.env)
        self.assertCountEqual(captured.output, [
            "ERROR:state-backup:Backup failed for workspace github-admin: RuntimeError",
        ])
        self.assertFalse(self.cloud.paths("runs/"))
        self.assertTrue(self.cloud.paths(f"{ADMIN}/cloudflare-credentials/"))
        self.assertTrue(self.cloud.paths(f"workspace-runs/{ADMIN}/github-admin/github-admin/failed/"))
        self.bind("line-1")
        self.cloud.run(environment=self.env)
        for name in NAMES:
            self.assertTrue(self.cloud.paths(f"{ADMIN}/{name}/"))
            self.assertTrue(self.cloud.paths(f"workspace-runs/{ADMIN}/{name}/{name}/copied/"))

    def test_hidden_state_is_not_empty(self):
        self.cloud.readable = False
        with self.assertLogs("state-backup", level="WARNING") as captured:
            with self.assertRaisesRegex(RuntimeError, "github-admin"):
                self.cloud.run(environment=self.env)
        self.assertCountEqual(captured.output, [
            "ERROR:state-backup:Backup failed for workspace github-admin: RuntimeError",
        ])

    def test_workload_skips_administration(self):
        self.cloud.run(environment=self.env, scope="workload")
        self.assertFalse(self.cloud.admin_requests)

    def test_reject_misrouted_workspace(self):
        self.env["PLATFORM_WORKSPACES"] = json.dumps({"azure-platform": [], ADMIN: NAMES[:1]})
        with self.assertRaisesRegex(RuntimeError, "administration scope"):
            self.cloud.run(environment=self.env, scope="workload")
