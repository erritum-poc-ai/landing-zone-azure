import importlib.util
import io
import json
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    'offboard_preflight',
    Path(__file__).resolve().parents[1] / 'offboard_preflight.py',
)
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


class FakeHcp:
    def __init__(self, *, locked=False, auto=False, status='applied', managed_count=0, has_state=True, serial_mismatch=False):
        self.locked = locked
        self.auto = auto
        self.status = status
        self.managed_count = managed_count
        self.has_state = has_state
        self.serial_mismatch = serial_mismatch

    def get(self, path):
        if path == '/organizations/org/workspaces/app-dev':
            return {
                'id': 'ws-123',
                'attributes': {'locked': self.locked, 'auto-apply': self.auto},
                'relationships': {'current-run': {'data': {'id': 'run-123'} if self.status else None}},
            }
        if path == '/runs/run-123':
            return {'attributes': {'status': self.status}}
        if path == '/workspaces/ws-123/current-state-version':
            if not self.has_state:
                raise FileNotFoundError()
            return {'attributes': {'serial': 2, 'hosted-state-download-url': 'https://app.terraform.io/state'}}
        raise AssertionError(f'unexpected path: {path}')

    def download_state(self, url):
        serial = 99 if self.serial_mismatch else 2
        resources = [
            {'mode': 'managed', 'instances': [{} for _ in range(self.managed_count)]},
            {'mode': 'data', 'instances': [{}]},
        ]
        return json.dumps({'serial': serial, 'resources': resources}).encode('utf-8')


class OffboardPreflightTest(unittest.TestCase):
    def test_empty_unlocked_workspace_passes(self):
        lines, blocked = preflight.check_workspace(FakeHcp(), 'org', 'app-dev')
        self.assertFalse(blocked)
        self.assertIn('Managed resources in current state: 0', lines)
        self.assertIn('PREFLIGHT OK: no HCP lock, active run, or auto-apply blocker detected.', lines)

    def test_counts_only_managed_resources(self):
        lines, blocked = preflight.check_workspace(FakeHcp(managed_count=3), 'org', 'app-dev')
        self.assertFalse(blocked)
        self.assertIn('Managed resources in current state: 3', lines)
        self.assertTrue(any('retire remaining resources' in l for l in lines))

    def test_blocks_on_lock_auto_apply_active_or_errored_run(self):
        for kwargs in (
            {'locked': True},
            {'auto': True},
            {'status': 'planned'},
            {'status': 'errored'},
        ):
            with self.subTest(**kwargs):
                _, blocked = preflight.check_workspace(FakeHcp(**kwargs), 'org', 'app-dev')
                self.assertTrue(blocked)

    def test_no_state_version_is_zero_managed(self):
        lines, blocked = preflight.check_workspace(FakeHcp(has_state=False, status=None), 'org', 'app-dev')
        self.assertFalse(blocked)
        self.assertIn('Managed resources in current state: 0 (no state version yet)', lines)

    def test_serial_mismatch_fails_closed(self):
        with self.assertRaises(preflight.Unknown):
            preflight.check_workspace(FakeHcp(serial_mismatch=True), 'org', 'app-dev')

    def test_error_output_never_leaks_secrets(self):
        with patch.object(preflight.Path, 'read_text', side_effect=OSError('secret-token')), \
             patch('sys.stderr', new_callable=io.StringIO) as err:
            rc = preflight.main(['--organization', 'org', '--workspace', 'app-dev', '--token-file', 'private'])
        self.assertEqual(rc, 2)
        self.assertNotIn('secret-token', err.getvalue())
