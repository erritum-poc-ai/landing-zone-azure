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

    def test_cutover_inputs_are_identical_across_scopes_and_trigger_modes(self):
        # Both modes must read the operator's singular settings. A stale plural
        # override can silently select the wrong inventory or export prefix.
        settings = {
            "HCP_PROJECT", "EXPECTED_WORKSPACES", "PLATFORM_WORKSPACES",
            "EXPORT_APP_NAME_PREFIX", "WORKSPACE_BINDINGS",
        }
        source = ("list(resourceId('Microsoft.Web/sites/config',"
                  "'func-lz-backup-aaaaaaaaaa','appsettings'),'2024-04-01').properties")
        for scheduled in (False, True):
            template = render_jobs.render("a" * 10, "sha256:" + "b" * 64, scheduled)
            for job in template["resources"]:
                with self.subTest(scheduled=scheduled, job=job["name"]):
                    props = job["properties"]
                    container, = props["template"]["containers"]
                    env = {entry["name"]: entry for entry in container["env"]}
                    self.assertEqual(len(env), len(container["env"]))
                    self.assertTrue(settings.issubset(env))
                    self.assertFalse({"HCP_PROJECTS", "EXPORT_APP_NAME_PREFIXES"}.intersection(env))
                    for key in settings - {"WORKSPACE_BINDINGS"}:
                        self.assertEqual(env[key], {"name": key, "value": f"[{source}.{key}]"})
                    self.assertEqual(env["WORKSPACE_BINDINGS"],
                                     {"name": "WORKSPACE_BINDINGS", "secretRef": "bindings"})
                    self.assertEqual(props["configuration"]["secrets"], [
                        {"name": "bindings", "value": f"[{source}.WORKSPACE_BINDINGS]"}
                    ])

    def test_trigger_switch_does_not_leave_a_second_trigger_or_retry(self):
        for scheduled in (False, True):
            template = render_jobs.render("a" * 10, "sha256:" + "b" * 64, scheduled)
            for job in template["resources"]:
                config = job["properties"]["configuration"]
                expected = "scheduleTriggerConfig" if scheduled else "manualTriggerConfig"
                self.assertEqual([k for k in config if k.endswith("TriggerConfig")], [expected])
                self.assertEqual(config[expected]["parallelism"], 1)
                self.assertEqual(config[expected]["replicaCompletionCount"], 1)
                self.assertEqual(config["replicaRetryLimit"], 0)

    def test_no_tag_or_expression_injection(self):
        for suffix, digest in (("a" * 10, "latest"), ("bad']", "sha256:" + "b" * 64)):
            with self.assertRaises(ValueError):
                render_jobs.render(suffix, digest)
