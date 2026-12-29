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

UNKNOWN_MESSAGE = 'UNKNOWN: offboarding preflight failed; check access and retry.\n'
REMOTE_DATA = 'attacker-controlled-state-value'
SIGNED_URL = 'https://archivist.terraform.io/state?signed=private'
TOKEN = 'private-hcp-token'


class FakeHcp:
    def __init__(
        self,
        *,
        locked=False,
        auto=False,
        status='applied',
        managed_count=0,
        has_state=True,
        serial_mismatch=False,
        state_body=None,
        download_error=None,
    ):
        self.locked = locked
        self.auto = auto
        self.status = status
        self.managed_count = managed_count
        self.has_state = has_state
        self.serial_mismatch = serial_mismatch
        self.state_body = state_body
        self.download_error = download_error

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
        if self.download_error is not None:
            raise self.download_error
        if self.state_body is not None:
            return self.state_body
        serial = 99 if self.serial_mismatch else 2
        resources = [
            {'mode': 'managed', 'instances': [{} for _ in range(self.managed_count)]},
            {'mode': 'data', 'instances': [{}]},
        ]
        return json.dumps({'serial': serial, 'resources': resources}).encode('utf-8')


class FakeResponse:
    def __init__(self, body, content_length=None):
        self.body = body
        self.headers = {} if content_length is None else {'Content-Length': content_length}
        self.read_sizes = []

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def read(self, size):
        self.read_sizes.append(size)
        return self.body


class FakeOpener:
    def __init__(self, response):
        self.response = response

    def open(self, request, timeout):
        return self.response


class OffboardPreflightTest(unittest.TestCase):
    def assert_cli_unknown(self, client, *, loads_error=None):
        with patch.object(preflight.Path, 'read_text', return_value=TOKEN), \
             patch.object(preflight, 'ReadOnlyHcp', return_value=client), \
             patch('sys.stdout', new_callable=io.StringIO) as out, \
             patch('sys.stderr', new_callable=io.StringIO) as err:
            if loads_error is None:
                rc = preflight.main([
                    '--organization', 'org', '--workspace', 'app-dev', '--token-file', 'private'
                ])
            else:
                with patch.object(preflight.json, 'loads', side_effect=loads_error):
                    rc = preflight.main([
                        '--organization', 'org', '--workspace', 'app-dev', '--token-file', 'private'
                    ])
        self.assertEqual(rc, 2)
        self.assertEqual(out.getvalue(), '')
        self.assertEqual(err.getvalue(), UNKNOWN_MESSAGE)
        for sensitive in (REMOTE_DATA, SIGNED_URL, TOKEN, 'Traceback'):
            self.assertNotIn(sensitive, err.getvalue())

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

    def test_download_rejects_declared_oversize_before_reading(self):
        response = FakeResponse(b'', content_length='6')
        client = preflight.ReadOnlyHcp('token', opener=FakeOpener(response))
        with patch.object(preflight, 'MAX_STATE_BYTES', 5), self.assertRaises(preflight.Unknown):
            client.download_state('https://app.terraform.io/state')
        self.assertEqual(response.read_sizes, [])

    def test_download_rejects_malformed_length_before_reading(self):
        response = FakeResponse(b'', content_length='not-a-decimal')
        client = preflight.ReadOnlyHcp('token', opener=FakeOpener(response))
        with self.assertRaisesRegex(preflight.Unknown, '^State download too large or invalid$'):
            client.download_state('https://app.terraform.io/state')
        self.assertEqual(response.read_sizes, [])

    def test_download_rejects_undeclared_oversize_with_bounded_read(self):
        response = FakeResponse(b'123456')
        client = preflight.ReadOnlyHcp('token', opener=FakeOpener(response))
        with patch.object(preflight, 'MAX_STATE_BYTES', 5), self.assertRaises(preflight.Unknown):
            client.download_state('https://app.terraform.io/state')
        self.assertEqual(response.read_sizes, [6])

    def test_download_accepts_body_at_size_limit(self):
        response = FakeResponse(b'12345', content_length='5')
        client = preflight.ReadOnlyHcp('token', opener=FakeOpener(response))
        with patch.object(preflight, 'MAX_STATE_BYTES', 5):
            body = client.download_state('https://app.terraform.io/state')
        self.assertEqual(body, b'12345')
        self.assertEqual(response.read_sizes, [6])

    def test_download_memory_error_becomes_unknown(self):
        response = FakeResponse(b'')
        client = preflight.ReadOnlyHcp(TOKEN, opener=FakeOpener(response))
        detail = f'{REMOTE_DATA} {SIGNED_URL} {TOKEN}'
        with patch.object(response, 'read', side_effect=MemoryError(detail)) as read, \
             self.assertRaisesRegex(preflight.Unknown, '^State download unavailable$'):
            client.download_state('https://app.terraform.io/state')
        read.assert_called_once_with(preflight.MAX_STATE_BYTES + 1)

    def test_state_rejects_invalid_and_non_object_json(self):
        bodies = {
            'invalid': f'{{"serial": 2, "value": "{REMOTE_DATA}"'.encode(),
            'non-object': json.dumps([REMOTE_DATA, SIGNED_URL]).encode(),
        }
        for name, body in bodies.items():
            with self.subTest(name=name), self.assertRaisesRegex(
                preflight.Unknown, '^Downloaded state invalid$'
            ):
                preflight.check_workspace(FakeHcp(state_body=body), 'org', 'app-dev')

    def test_deeply_nested_json_recursion_error_becomes_unknown(self):
        deeply_nested = b'[' * 2048 + b'0' + b']' * 2048
        detail = f'{REMOTE_DATA} {SIGNED_URL}'
        with patch.object(preflight.json, 'loads', side_effect=RecursionError(detail)) as loads, \
             self.assertRaisesRegex(preflight.Unknown, '^Downloaded state invalid$'):
            preflight.check_workspace(FakeHcp(state_body=deeply_nested), 'org', 'app-dev')
        loads.assert_called_once_with(deeply_nested)

    def test_json_decode_memory_error_becomes_unknown(self):
        state_body = b'{"serial": 2, "resources": []}'
        detail = f'{REMOTE_DATA} {SIGNED_URL}'
        with patch.object(preflight.json, 'loads', side_effect=MemoryError(detail)) as loads, \
             self.assertRaisesRegex(preflight.Unknown, '^Downloaded state invalid$'):
            preflight.check_workspace(FakeHcp(state_body=state_body), 'org', 'app-dev')
        loads.assert_called_once_with(state_body)

    def test_cli_parse_failures_are_fixed_unknown(self):
        detail = f'{REMOTE_DATA} {SIGNED_URL} {TOKEN}'
        cases = (
            ('invalid-json', FakeHcp(state_body=f'{{"value":"{REMOTE_DATA}"'.encode()), None),
            ('non-object-json', FakeHcp(state_body=json.dumps([SIGNED_URL]).encode()), None),
            ('download-memory', FakeHcp(download_error=MemoryError(detail)), None),
            ('decode-memory', FakeHcp(state_body=b'{}'), MemoryError(detail)),
            ('decode-recursion', FakeHcp(state_body=b'[' * 2048), RecursionError(detail)),
        )
        for name, client, loads_error in cases:
            with self.subTest(name=name):
                self.assert_cli_unknown(client, loads_error=loads_error)

    def test_error_output_never_leaks_secrets(self):
        with patch.object(preflight.Path, 'read_text', side_effect=OSError('secret-token')), \
             patch('sys.stderr', new_callable=io.StringIO) as err:
            rc = preflight.main(['--organization', 'org', '--workspace', 'app-dev', '--token-file', 'private'])
        self.assertEqual(rc, 2)
        self.assertNotIn('secret-token', err.getvalue())
