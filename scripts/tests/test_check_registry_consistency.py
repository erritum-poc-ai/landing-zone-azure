import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    'check_registry_consistency',
    Path(__file__).resolve().parents[1] / 'check_registry_consistency.py',
)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)

APPROVED = {'registered', 'provisioned', 'validated', 'live'}


def sample_registry():
    return {
        'repos': [
            {
                'repo': 'app-live',
                'status': 'active',
                'environments': [
                    {'name': 'dev', 'onboarding_stage': 'live', 'workspace': 'app-live-dev'},
                    {'name': 'prod', 'onboarding_stage': 'planned', 'workspace': 'app-live-prod'},
                ],
            },
            {
                'repo': 'app-retired',
                'status': 'active',
                'environments': [
                    {'name': 'dev', 'onboarding_stage': 'retired', 'workspace': 'app-retired-dev'},
                ],
            },
            {
                'repo': 'app-archived',
                'status': 'archived',
                'environments': [
                    {'name': 'dev', 'onboarding_stage': 'live', 'workspace': 'app-archived-dev'},
                ],
            },
        ]
    }


class RegistryConsistencyTest(unittest.TestCase):
    def test_ignores_planned_retired_and_archived(self):
        ok, missing = checker.check_consistency(sample_registry(), APPROVED, ['app-live-dev', 'private-ws'])
        self.assertEqual(ok, [('app-live', 'dev', 'app-live-dev')])
        self.assertEqual(missing, [])

    def test_detects_missing_or_renamed_workspace_without_leaking_unrelated(self):
        ok, missing = checker.check_consistency(sample_registry(), APPROVED, ['app-live-wrong', 'secret-other'])
        self.assertEqual(ok, [])
        self.assertEqual(missing, [('app-live', 'dev', 'app-live-dev')])

    def test_cli_offline_json_passes_and_fails(self):
        reg_text = (
            'schema_version: "1.0"\n'
            'org: "erritum-poc-ai"\n'
            'repos:\n'
            '  - repo: "example-app"\n'
            '    status: "active"\n'
            '    cloud: "azure"\n'
            '    owner: "@erritum-poc-ai/platform"\n'
            '    cost_centre: "cc-example-app"\n'
            '    data_classification: "public"\n'
            '    primary_region: "australiaeast"\n'
            '    environments:\n'
            '      - name: "dev"\n'
            '        onboarding_stage: "provisioned"\n'
            '        subscription_alias: "REPLACE_ME_SUBSCRIPTION_ALIAS"\n'
            '        subscription_id: "REPLACE_ME_SUBSCRIPTION_ID"\n'
            '        resource_group: "rg-example-app-dev-aue"\n'
            '        workspace: "example-app-dev"\n'
        )
        with tempfile.TemporaryDirectory() as tmp:
            reg_path = Path(tmp) / 'repos.yaml'
            reg_path.write_text(reg_text, encoding='utf-8')
            ws_ok = Path(tmp) / 'ok.json'
            ws_ok.write_text(json.dumps(['example-app-dev', 'unrelated-private']), encoding='utf-8')
            ws_bad = Path(tmp) / 'bad.json'
            ws_bad.write_text(json.dumps(['wrong-name', 'unrelated-private']), encoding='utf-8')

            with patch('sys.stdout', new_callable=io.StringIO) as out_ok:
                rc_ok = checker.main(['--registry', str(reg_path), '--workspaces-json', str(ws_ok)])
            self.assertEqual(rc_ok, 0)
            self.assertNotIn('unrelated-private', out_ok.getvalue())

            with patch('sys.stdout', new_callable=io.StringIO) as out_bad:
                rc_bad = checker.main(['--registry', str(reg_path), '--workspaces-json', str(ws_bad)])
            self.assertEqual(rc_bad, 1)
            self.assertIn('DRIFT DETECTED', out_bad.getvalue())
            self.assertNotIn('unrelated-private', out_bad.getvalue())
