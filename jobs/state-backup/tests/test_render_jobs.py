import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import render_jobs  # noqa: E402


class JobReleaseTest(unittest.TestCase):
    def test_manual_then_scheduled(self):
        digest = "sha256:" + "b" * 64
        for scheduled in (False, True):
            resources = render_jobs.render("a" * 10, digest, scheduled)["resources"]
            self.assertEqual(len(resources), 2)
            for resource, scope, cron in zip(resources, ("platform", "workload"), ("30 16 * * *", "0 17 * * *")):
                self.assertEqual(resource["name"], "job-lz-backup-" + scope)
                props = resource["properties"]
                config = props["configuration"]
                self.assertEqual(config["triggerType"], "Schedule" if scheduled else "Manual")
                self.assertEqual(config.get("scheduleTriggerConfig", {}).get("cronExpression"), cron if scheduled else None)
                self.assertEqual(list(resource["identity"]["userAssignedIdentities"]), [config["registries"][0]["identity"]])
                container, = props["template"]["containers"]
                self.assertEqual(container["args"], [scope])
                self.assertTrue(container["image"].endswith("@" + digest))
                bindings, = [v for v in container["env"] if v["name"] == "WORKSPACE_BINDINGS"]
                self.assertEqual(bindings, {"name": "WORKSPACE_BINDINGS", "secretRef": "bindings"})

    def test_no_tag_or_expression_injection(self):
        for suffix, digest in (("a" * 10, "latest"), ("bad']", "sha256:" + "b" * 64)):
            with self.assertRaises(ValueError):
                render_jobs.render(suffix, digest)
