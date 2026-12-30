import copy
import json
import pathlib
import sys
import unittest

SCRIPTS_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = SCRIPTS_DIR.parents[1]
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from check_membership import check  # noqa: E402
from render_catalogue import (  # noqa: E402
    CATALOGUE_PATH,
    PUBLIC_ALIAS_PLACEHOLDER,
    PUBLIC_SUBSCRIPTION_PLACEHOLDER,
    REGISTRY_PATH,
    load_registry,
    parse_registry_yaml,
    render_markdown,
    validate_registry,
)


class RegistryTests(unittest.TestCase):
    def test_unsafe_registry_values(self):
        for char in ("\x1b", "\x07", "\b", "\x9b", "\u202e", "\u2066"):
            self.registry["org"] = "a"+char
            self.assertEqual(validate_registry(self.registry), ["Registry contains unsafe control or format characters"])

    def setUp(self) -> None:
        self.marker = {
            "schema_version": "1.0",
            "platform": "erritum-poc-ai/landing-zone-azure",
            "cloud": "azure",
            "workload": "sample-app",
            "environments": ["dev"],
        }
        self.registry = {
            "schema_version": "1.0",
            "org": "erritum-poc-ai",
            "repos": [
                {
                    "repo": "sample-app",
                    "status": "active",
                    "cloud": "azure",
                    "owner": "@erritum-poc-ai/platform",
                    "cost_centre": "cc-sample",
                    "data_classification": "public",
                    "primary_region": "australiaeast",
                    "environments": [
                        {
                            "name": "dev",
                            "onboarding_stage": "registered",
                            "subscription_alias": PUBLIC_ALIAS_PLACEHOLDER,
                            "subscription_id": PUBLIC_SUBSCRIPTION_PLACEHOLDER,
                            "resource_group": "rg-sample-app-dev-aue",
                            "workspace": "sample-app-dev",
                        }
                    ],
                }
            ],
        }

    def test_repo_registry_is_valid_and_catalogue_is_current(self) -> None:
        data = load_registry(REGISTRY_PATH)
        self.assertEqual(validate_registry(data, public=True), [])
        self.assertTrue(CATALOGUE_PATH.exists(), "registry/catalogue.md must exist")
        self.assertEqual(
            CATALOGUE_PATH.read_text(encoding="utf-8"),
            render_markdown(data),
        )

    def test_example_marker_matches_expected_schema(self) -> None:
        example_path = REPO_ROOT / "examples" / "app-repo" / "landing-zone.example.json"
        marker = json.loads(example_path.read_text(encoding="utf-8"))
        sample_registry = copy.deepcopy(self.registry)
        sample_registry["repos"][0]["repo"] = marker["workload"]
        check(marker, sample_registry, f"erritum-poc-ai/{marker['workload']}")

    def test_registered_membership_does_not_require_live(self) -> None:
        self.assertEqual(validate_registry(self.registry, public=True), [])
        check(self.marker, self.registry, "erritum-poc-ai/sample-app")

    def test_retired_and_planned_environments_are_not_approved_membership(self) -> None:
        self.registry["repos"][0]["environments"].append(
            {
                "name": "sandbox",
                "onboarding_stage": "retired",
                "subscription_alias": PUBLIC_ALIAS_PLACEHOLDER,
                "subscription_id": PUBLIC_SUBSCRIPTION_PLACEHOLDER,
                "resource_group": "rg-sample-app-sandbox-aue",
                "workspace": "sample-app-sandbox",
            }
        )
        check(self.marker, self.registry, "erritum-poc-ai/sample-app")
        self.registry["repos"][0]["environments"][0]["onboarding_stage"] = "planned"
        with self.assertRaises(ValueError):
            check(self.marker, self.registry, "erritum-poc-ai/sample-app")

    def test_marker_rejects_mismatches_and_extra_fields(self) -> None:
        cases = [
            ({"environments": ["prod"]}, "erritum-poc-ai/sample-app"),
            ({}, "erritum-poc-ai/other-app"),
            ({"status": "live"}, "erritum-poc-ai/sample-app"),
            ({"subscription_id": "REPLACE_ME_SUBSCRIPTION_ID"}, "erritum-poc-ai/sample-app"),
            ({"cloud": "aws"}, "erritum-poc-ai/sample-app"),
            ({"platform": "erritum-poc-ai/landing-zone-aws"}, "erritum-poc-ai/sample-app"),
            ({"environments": ["dev", "dev"]}, "erritum-poc-ai/sample-app"),
        ]
        for changes, repo in cases:
            with self.subTest(changes=changes, repo=repo), self.assertRaises(ValueError):
                check({**self.marker, **changes}, self.registry, repo)

    def test_public_registry_rejects_real_ids_and_guids(self) -> None:
        env = self.registry["repos"][0]["environments"][0]
        fake_guid = "11111111-2222-3333-4444-555555555555"
        env["subscription_id"] = fake_guid
        env["subscription_alias"] = "live-sub-alias"
        errors = validate_registry(self.registry, public=True)
        self.assertTrue(any("REPLACE_ME_SUBSCRIPTION_ID" in e for e in errors))
        self.assertTrue(any("REPLACE_ME_SUBSCRIPTION_ALIAS" in e for e in errors))
        self.assertTrue(any("GUID-like" in e for e in errors))
        self.assertFalse(any(fake_guid in e for e in errors))

    def test_private_registry_allows_real_ids_but_isolates_prod(self) -> None:
        shared_prod_sub = "11111111-2222-3333-4444-555555555555"
        self.registry["repos"].append(copy.deepcopy(self.registry["repos"][0]))
        self.registry["repos"][0]["environments"][0].update(
            name="prod",
            subscription_id=shared_prod_sub,
            subscription_alias="app-a-prod",
        )
        self.registry["repos"][1]["repo"] = "second-app"
        self.registry["repos"][1]["environments"][0].update(
            name="dev",
            subscription_id=shared_prod_sub.upper(),
            subscription_alias="app-b-dev",
        )
        errors = validate_registry(self.registry, public=False)
        self.assertTrue(any("dedicated" in e for e in errors))
        self.assertFalse(any(shared_prod_sub in e for e in errors))

    def test_public_registry_rejects_unknown_fields_and_email_owner(self) -> None:
        self.registry["repos"][0]["owner"] = "operator@example.com"
        self.registry["repos"][0]["environments"][0]["tenant_id"] = "11111111-2222-3333-4444-555555555555"
        errors = validate_registry(self.registry, public=True)
        self.assertTrue(any("team handle" in e for e in errors))
        self.assertTrue(any("email address" in e for e in errors))
        self.assertTrue(any("unexpected field" in e for e in errors))
        self.assertFalse(any("operator@example.com" in e for e in errors))

    def test_region_stage_and_duplicate_validation(self) -> None:
        self.registry["repos"][0]["primary_region"] = "eastus"
        env = self.registry["repos"][0]["environments"][0]
        env["onboarding_stage"] = "invalid-stage"
        self.registry["repos"][0]["environments"].append(copy.copy(env))
        errors = validate_registry(self.registry, public=True)
        self.assertTrue(any("australiaeast" in e for e in errors))
        self.assertTrue(any("onboarding_stage" in e for e in errors))
        self.assertTrue(any("duplicate environment" in e for e in errors))

    def test_parser_rejects_tabs_and_bad_indentation(self) -> None:
        with self.assertRaises(ValueError):
            parse_registry_yaml("schema_version: \"1.0\"\n\torg: \"erritum-poc-ai\"\n")
        with self.assertRaises(ValueError):
            parse_registry_yaml("schema_version: \"1.0\"\n   bad_indent: \"x\"\n")
        with self.assertRaises(ValueError):
            parse_registry_yaml('schema_version: "1.0"\nrepos:\n  - repo: "a"\n    environments:\nrepos:\n')
        with self.assertRaises(ValueError):
            parse_registry_yaml('schema_version: "1.0"\nrepos:\n  - repo: "a"\n    environments:\n      - name: "dev"\n    environments:\n')


if __name__ == "__main__":
    unittest.main()
