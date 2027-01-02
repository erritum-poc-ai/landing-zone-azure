"""Offline regression tests for narrowly documented Azure permission incidents."""

import copy
import importlib.util
import json
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from types import SimpleNamespace
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "permission_preflight.py"
spec = importlib.util.spec_from_file_location("permission_preflight", SCRIPT)
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


def run_cli(args):
    stdout, stderr = StringIO(), StringIO()
    with redirect_stdout(stdout), redirect_stderr(stderr):
        status = preflight.main(args)
    return SimpleNamespace(returncode=status, stdout=stdout.getvalue(), stderr=stderr.getvalue())


def context(scenario):
    requirements = preflight.REQUIREMENTS[scenario]
    return {
        "scenario": scenario,
        "run_id": "run-test123",
        "principals": {r[0]: "synthetic-principal" for r in requirements},
        "scopes": {r[1]: "synthetic-scope-" + r[1] for r in requirements},
    }


def confirmed(scenario):
    return {
        "schema_version": 1,
        "verified_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "context": context(scenario),
        "assessments": [
            {"principal": principal, "scope": scope, "operation": operation, "result": "confirmed"}
            for principal, scope, operation in preflight.REQUIREMENTS[scenario]
        ],
    }


def compare(scenario, evidence):
    return preflight.compare(scenario, evidence, context(scenario))


class PermissionRegressionTests(unittest.TestCase):
    def test_operator_access_never_substitutes_for_backup_identity_denials(self):
        scenario = "routine-identity-isolation"
        for scope, operation in (
            ("backup-function", "Microsoft.Web/sites/config/write"),
            ("platform-log-workspace", "Microsoft.OperationalInsights/workspaces/sharedKeys/action"),
        ):
            with self.subTest(scope=scope):
                evidence = confirmed(scenario)
                for row in evidence["assessments"]:
                    row["result"] = "denied"
                target, = [row for row in evidence["assessments"]
                           if row["principal"] == "state-backup-apply"
                           and row["scope"] == scope and row["operation"] == operation]
                target["principal"] = "backup-operator"
                self.assertEqual(compare(scenario, evidence),
                                 [("state-backup-apply", scope, operation, "missing")])

    def test_workspace_read_does_not_establish_key_isolation(self):
        scenario = "stock-compare-log-isolation"
        evidence = confirmed(scenario)
        for row in evidence["assessments"]:
            row["result"] = "denied"
        selected = evidence["assessments"][0]
        required = selected["operation"]
        selected["operation"] = "Microsoft.OperationalInsights/workspaces/read"
        selected["result"] = "confirmed"
        self.assertEqual(compare(scenario, evidence),
                         [(selected["principal"], selected["scope"], required, "missing")])

    def test_routine_access_fails_closed(self):
        scenario = "routine-identity-isolation"
        evidence = confirmed(scenario)
        for row in evidence["assessments"]:
            row["result"] = "denied"
        self.assertEqual(compare(scenario, evidence), [])
        for row in evidence["assessments"]:
            for result in ("confirmed", "unknown"):
                row["result"] = result
                self.assertTrue(compare(scenario, evidence))
            row["result"] = "denied"

    def test_management_group_read_after_create_is_not_omitted(self):
        scenario = "governance-root-create"
        expected = ("governance-apply", "new-management-group", "Microsoft.Management/managementGroups/read")
        self.assertIn(expected, preflight.REQUIREMENTS[scenario])
        evidence = confirmed(scenario)
        self.assertEqual(compare(scenario, evidence), [])
        evidence["assessments"][0]["result"] = "denied"
        self.assertEqual(compare(scenario, evidence), [(*expected, "denied")])

    def test_linked_workspace_permission_is_separate_from_source_write(self):
        scenario = "workload-smoke-blob-diagnostics"
        destination = ("workload-smoke-apply", "destination-log-analytics-workspace", "Microsoft.OperationalInsights/workspaces/sharedKeys/action")
        source = ("workload-smoke-apply", "source-blob-service", "Microsoft.Insights/diagnosticSettings/write")
        self.assertEqual(set(preflight.REQUIREMENTS[scenario]), {source, destination})
        evidence = confirmed(scenario)
        self.assertEqual(compare(scenario, evidence), [])
        evidence["assessments"][1]["scope"] = "source-blob-service"
        self.assertEqual(compare(scenario, evidence), [(*destination, "missing")])

    def test_stock_compare_workload_identities_cannot_retrieve_workspace_keys(self):
        scenario = "stock-compare-log-isolation"
        requirements = preflight.REQUIREMENTS[scenario]
        expected = {
            (principal, scope, preflight.SHARED_KEYS_ACTION)
            for principal in preflight.STOCK_COMPARE_WORKLOAD_PRINCIPALS
            for scope in preflight.STOCK_COMPARE_PROTECTED_WORKSPACES
        }
        self.assertEqual(set(requirements), expected)
        self.assertFalse(any(requirement[2].endswith("/read") for requirement in requirements))
        self.assertTrue(all(preflight.expected_result(scenario, *requirement) == "denied" for requirement in requirements))

        evidence = confirmed(scenario)
        self.assertEqual(compare(scenario, evidence), [(*requirement, "confirmed") for requirement in requirements])
        for assessment in evidence["assessments"]:
            assessment["result"] = "denied"
        self.assertEqual(compare(scenario, evidence), [])
        evidence["assessments"][3]["result"] = "unknown"
        self.assertEqual(compare(scenario, evidence), [(*requirements[3], "unknown")])

    def test_missing_unknown_and_wrong_principal_do_not_pass(self):
        scenario = "workload-smoke-blob-diagnostics"
        expected = preflight.REQUIREMENTS[scenario][1]
        for mutate in ("missing", "unknown", "principal"):
            with self.subTest(mutate=mutate):
                evidence = confirmed(scenario)
                if mutate == "missing":
                    evidence["assessments"].pop()
                elif mutate == "unknown":
                    evidence["assessments"][1]["result"] = "unknown"
                else:
                    evidence["assessments"][1]["principal"] = "workload-smoke-plan"
                self.assertEqual(compare(scenario, evidence), [(*expected, "unknown" if mutate == "unknown" else "missing")])

    def test_wildcards_do_not_substitute_for_reviewed_operations(self):
        scenario = "governance-root-create"
        evidence = confirmed(scenario)
        evidence["assessments"][0]["operation"] = "*"
        self.assertEqual(compare(scenario, evidence)[0][3], "missing")

    def test_invalid_or_ambiguous_input_is_rejected(self):
        scenario = "governance-root-create"
        for mode in ("duplicate", "schema", "result", "extra", "scenario"):
            with self.subTest(mode=mode):
                evidence = confirmed(scenario)
                selected = scenario
                if mode == "duplicate":
                    evidence["assessments"].append(copy.deepcopy(evidence["assessments"][0]))
                elif mode == "schema":
                    evidence["schema_version"] = True
                elif mode == "result":
                    evidence["assessments"][0]["result"] = "maybe"
                elif mode == "extra":
                    evidence["assessments"][0]["id"] = "unexpected"
                else:
                    selected = "not-a-scenario"
                with self.assertRaises(ValueError):
                    preflight.compare(selected, evidence, context(scenario))

    def test_evidence_cannot_be_reused_for_another_run_identity_or_scope(self):
        scenario = "workload-smoke-blob-diagnostics"
        for field in ("run_id", "principals", "scopes"):
            with self.subTest(field=field):
                evidence = confirmed(scenario)
                if field == "run_id":
                    evidence["context"][field] = "run-different"
                else:
                    alias = next(iter(evidence["context"][field]))
                    evidence["context"][field][alias] = "different-binding"
                with self.assertRaises(ValueError):
                    compare(scenario, evidence)

    def test_expired_future_and_malformed_times_fail_closed(self):
        scenario = "governance-root-create"
        now = datetime(2026, 12, 22, 12, 0, 0, tzinfo=timezone.utc)
        for timestamp in (now - timedelta(minutes=31), now + timedelta(seconds=1)):
            evidence = confirmed(scenario)
            evidence["verified_at"] = timestamp.strftime("%Y-%m-%dT%H:%M:%SZ")
            with self.subTest(timestamp=timestamp), self.assertRaises(ValueError):
                preflight.compare(scenario, evidence, context(scenario), now=now)
        evidence = confirmed(scenario)
        evidence["verified_at"] = "invalid"
        with self.assertRaises(ValueError):
            preflight.compare(scenario, evidence, context(scenario), now=now)
        evidence["verified_at"] = (now - timedelta(minutes=30)).strftime("%Y-%m-%dT%H:%M:%SZ")
        self.assertEqual(preflight.compare(scenario, evidence, context(scenario), now=now), [])

    def test_cli_fails_closed_without_echoing_untrusted_evidence(self):
        scenario = "governance-root-create"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "evidence.json"
            context_path = Path(tmp) / "context.json"
            evidence = confirmed(scenario)
            context_path.write_text(json.dumps(context(scenario)), encoding="utf-8")
            path.write_text(json.dumps(evidence), encoding="utf-8")
            command = ["--scenario", scenario, "--evidence", str(path), "--context", str(context_path)]
            ok = run_cli(command)
            self.assertEqual(ok.returncode, 0)
            self.assertIn("does not establish Azure authorization", ok.stdout)
            evidence["assessments"][0]["result"] = "unknown"
            path.write_text(json.dumps(evidence), encoding="utf-8")
            gap = run_cli(command)
            self.assertEqual(gap.returncode, 1)
            self.assertIn("unknown", gap.stdout)
            path.write_text('{"secret-input-should-not-appear":', encoding="utf-8")
            invalid = run_cli(command)
            self.assertEqual(invalid.returncode, 2)
            self.assertNotIn("secret-input-should-not-appear", invalid.stderr + invalid.stdout)

    def test_cli_rejects_duplicate_json_keys(self):
        scenario = "governance-root-create"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "evidence.json"
            context_path = Path(tmp) / "context.json"
            context_path.write_text(json.dumps(context(scenario)), encoding="utf-8")
            raw = json.dumps(confirmed(scenario)).replace('"result": "confirmed"', '"result": "denied", "result": "confirmed"')
            path.write_text(raw, encoding="utf-8")
            result = run_cli(
                ["--scenario", scenario, "--evidence", str(path), "--context", str(context_path)],
            )
            self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
