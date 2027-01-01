import json
import pathlib
import sys
import tempfile
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
for p in (REPO_ROOT / "scripts", REPO_ROOT / "registry" / "scripts"):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

from check_membership import check as check_membership  # noqa: E402
from onboard_workload import (  # noqa: E402
    generate_bundle,
    isolation_mode,
    update_public_registry,
    validate_inputs,
)
from render_catalogue import load_registry, validate_registry  # noqa: E402


class OnboardWorkloadTests(unittest.TestCase):
    def test_generates_valid_dev_bundle_and_marker(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            bundle_dir, manifest = generate_bundle(
                pathlib.Path(tmp),
                repo="sample-api",
                envs=["dev"],
                cost_centre="cc-sample-api",
                data_classification="public",
                archetype="api-container",
                integrations=["external-api"],
                owner="@erritum-poc-ai/platform",
            )
            self.assertEqual(manifest["rbac_profile"], "lz-app-api-container")
            self.assertEqual(manifest["environments"][0]["isolation_mode"], "proposed-shared-nonprod-rg")
            self.assertFalse(manifest["environments"][0]["auto_apply"])
            self.assertEqual(
                set(manifest["required_tags"]),
                {"owner", "environment", "cost-centre", "data-classification", "org", "repo", "managed-by"},
            )
            self.assertEqual(manifest["required_tags"]["repo"], "sample-api")
            self.assertEqual(manifest["required_tags"]["managed-by"], "terraform")

            marker = json.loads((bundle_dir / ".landing-zone.json").read_text(encoding="utf-8"))
            self.assertEqual(marker["workload"], "sample-api")
            self.assertEqual(marker["environments"], ["dev"])

            self.assertTrue((bundle_dir / "README-section.md").exists())
            self.assertTrue((bundle_dir / "hcp-onboarding-snippet.md").exists())
            onboarding = (bundle_dir / "hcp-onboarding-snippet.md").read_text(encoding="utf-8")
            self.assertIn("workload-only `workload_log_analytics_workspace_id`", onboarding)
            self.assertIn("never use `platform_log_analytics_workspace_id`", onboarding)
            for tf_name in ("versions.tf", "providers.tf", "variables.tf", "README.md"):
                self.assertTrue((bundle_dir / "infra" / "dev" / tf_name).exists())

            # Update a temp copy of the registry and verify marker check passes once registered.
            reg_copy = pathlib.Path(tmp) / "repos.yaml"
            cat_copy = pathlib.Path(tmp) / "catalogue.md"
            reg_copy.write_text((REPO_ROOT / "registry" / "repos.yaml").read_text(encoding="utf-8"), encoding="utf-8")
            update_public_registry(
                reg_copy,
                cat_copy,
                repo="sample-api",
                envs=["dev"],
                cost_centre="cc-sample-api",
                data_classification="public",
                owner="@erritum-poc-ai/platform",
            )
            loaded = load_registry(reg_copy)
            self.assertEqual(validate_registry(loaded, public=True), [])
            with self.assertRaises(ValueError):
                check_membership(marker, loaded, "erritum-poc-ai/sample-api")
            loaded["repos"][-1]["environments"][0]["onboarding_stage"] = "registered"
            check_membership(marker, loaded, "erritum-poc-ai/sample-api")
            self.assertIn("sample-api", cat_copy.read_text(encoding="utf-8"))

    def test_isolation_mode_forces_dedicated_subscription_for_prod_and_sensitive(self) -> None:
        self.assertEqual(isolation_mode("dev", "public"), "proposed-shared-nonprod-rg")
        self.assertEqual(isolation_mode("dev", "internal"), "proposed-shared-nonprod-rg")
        self.assertEqual(isolation_mode("sandbox", "public"), "proposed-shared-nonprod-rg")
        self.assertEqual(isolation_mode("staging", "public"), "undecided")
        self.assertEqual(isolation_mode("prod", "public"), "proposed-dedicated-subscription")
        self.assertEqual(isolation_mode("dev", "confidential"), "proposed-dedicated-subscription")
        self.assertEqual(isolation_mode("dev", "restricted"), "proposed-dedicated-subscription")

    def test_public_mode_rejects_sensitive_classifications_and_identifiers(self) -> None:
        with self.assertRaises(ValueError):
            validate_inputs(
                repo="secret-app",
                envs=["dev"],
                cost_centre="cc-secret",
                data_classification="confidential",
                archetype="api-container",
                integrations=[],
                owner="@erritum-poc-ai/platform",
                public=True,
            )
        # Private mode allows confidential workloads.
        self.assertEqual(
            validate_inputs(
                repo="secret-app",
                envs=["dev"],
                cost_centre="cc-secret",
                data_classification="confidential",
                archetype="api-container",
                integrations=[],
                owner="@erritum-poc-ai/platform",
                public=False,
            ),
            [],
        )
        # Emails and GUIDs are rejected even in private mode.
        with self.assertRaises(ValueError):
            validate_inputs(
                repo="sample-app",
                envs=["dev"],
                cost_centre="cc-sample",
                data_classification="public",
                archetype="spa-static",
                integrations=[],
                owner="alice@example.com",
                public=True,
            )
        with self.assertRaises(ValueError):
            validate_inputs(
                repo="sample-app",
                envs=["dev"],
                cost_centre="11111111-2222-3333-4444-555555555555",
                data_classification="public",
                archetype="spa-static",
                integrations=[],
                owner="@erritum-poc-ai/platform",
                public=True,
            )

    def test_watchouts_and_integration_guidance_included(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _, manifest = generate_bundle(
                pathlib.Path(tmp),
                repo="stateful-app",
                envs=["dev", "prod"],
                cost_centre="cc-stateful",
                data_classification="internal",
                archetype="worker-with-db",
                integrations=["neon", "resend", "cloudflare"],
                owner="@erritum-poc-ai/platform",
            )
            self.assertTrue(any("SQLite WAL" in w for w in manifest["policy_watchouts"]))
            self.assertEqual(set(manifest["integration_guidance"]), {"cloudflare", "neon", "resend"})
            by_env = {e["name"]: e["isolation_mode"] for e in manifest["environments"]}
            self.assertEqual(by_env, {"dev": "proposed-shared-nonprod-rg", "prod": "proposed-dedicated-subscription"})
            for env in ("dev", "prod"):
                self.assertIn(f'name = "stateful-app-{env}"', (pathlib.Path(tmp) / "stateful-app" / "infra" / env / "versions.tf").read_text(encoding="utf-8"))
                variables_tf = (pathlib.Path(tmp) / "stateful-app" / "infra" / env / "variables.tf").read_text(encoding="utf-8")
                self.assertIn(f'default     = "{env}"', variables_tf)
                for key in ("org                 = var.org_tag", "repo                = var.repo_tag", "managed-by          = var.managed_by_tag"):
                    self.assertIn(key, variables_tf)

        with tempfile.TemporaryDirectory() as tmp:
            _, spa_manifest = generate_bundle(
                pathlib.Path(tmp),
                repo="web-app",
                envs=["staging"],
                cost_centre="cc-web",
                data_classification="public",
                archetype="spa-static",
                integrations=["cloudflare"],
                owner="@erritum-poc-ai/platform",
            )
            self.assertTrue(any("lz-audit-location" in w for w in spa_manifest["policy_watchouts"]))

    def test_duplicate_repo_in_registry_fails_safely(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reg_copy = pathlib.Path(tmp) / "repos.yaml"
            cat_copy = pathlib.Path(tmp) / "catalogue.md"
            reg_copy.write_text((REPO_ROOT / "registry" / "repos.yaml").read_text(encoding="utf-8"), encoding="utf-8")
            with self.assertRaises(ValueError):
                update_public_registry(
                    reg_copy,
                    cat_copy,
                    repo="stock-compare",
                    envs=["dev"],
                    cost_centre="cc-stock-compare",
                    data_classification="public",
                    owner="@erritum-poc-ai/platform",
                )

    def test_refuses_overwrite_and_owner_yaml_injection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            existing = pathlib.Path(tmp) / "sample-api" / "keep.txt"
            existing.parent.mkdir(parents=True)
            existing.write_text("keep", encoding="utf-8")
            with self.assertRaises(ValueError):
                generate_bundle(
                    pathlib.Path(tmp),
                    repo="sample-api",
                    envs=["dev"],
                    cost_centre="cc-sample-api",
                    data_classification="public",
                    archetype="api-container",
                    integrations=[],
                    owner="@erritum-poc-ai/platform",
                )
            self.assertEqual(existing.read_text(encoding="utf-8"), "keep")
            with self.assertRaises(ValueError):
                generate_bundle(
                    pathlib.Path(tmp),
                    repo="sample-api-2",
                    envs=["dev"],
                    cost_centre="cc-sample-api",
                    data_classification="public",
                    archetype="api-container",
                    integrations=[],
                    owner='@erritum-poc-ai/platform"\n    status: "archived',
                )
            self.assertFalse((pathlib.Path(tmp) / "sample-api-2").exists())

    def test_refuses_private_bundle_inside_public_repository(self) -> None:
        with tempfile.TemporaryDirectory(dir=REPO_ROOT) as tmp:
            with self.assertRaises(ValueError):
                generate_bundle(
                    pathlib.Path(tmp),
                    repo="private-sample",
                    envs=["dev"],
                    cost_centre="cc-private",
                    data_classification="confidential",
                    archetype="api-container",
                    integrations=[],
                    owner="@erritum-poc-ai/platform",
                    public=False,
                )


if __name__ == "__main__":
    unittest.main()
