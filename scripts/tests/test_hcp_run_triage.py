import copy
import importlib.util
import io
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('hcp_run_triage', Path(__file__).resolve().parents[1] / 'hcp_run_triage.py')
triage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(triage)


def fixtures(locked=False, auto=False, status='discarded'):
    return {
        '/organizations/org/workspaces/smoke': {
            'attributes': {'locked': locked, 'auto-apply': auto},
            'relationships': {'current-run': {'data': {'id': 'run-example'}}},
        },
        '/runs/run-example': {
            'attributes': {'status': status},
            'relationships': {'plan': {'data': {'id': 'plan-example'}}},
        },
        '/plans/plan-example': {
            'attributes': {'status': 'finished', 'resource-additions': 3,
                           'resource-changes': 0, 'resource-destructions': 0},
        },
    }


class FakeHcp:
    def __init__(self, data):
        self.data = copy.deepcopy(data)
        self.paths = []

    def get(self, path):
        self.paths.append(path)
        return copy.deepcopy(self.data[path])


class RunTriageTest(unittest.TestCase):
    def test_discarded_run_is_historical_and_unlocked(self):
        client = FakeHcp(fixtures())
        lines, alert = triage.inspect(client, 'org', 'smoke')
        self.assertFalse(alert)
        self.assertIn('Plan summary (add/change/destroy): 3/0/0', lines)
        self.assertNotIn('run-example', '\n'.join(lines))
        self.assertEqual(client.paths.count('/organizations/org/workspaces/smoke'), 2)

    def test_locked_pending_run_alerts(self):
        lines, alert = triage.inspect(FakeHcp(fixtures(locked=True, status='planned')), 'org', 'smoke')
        self.assertTrue(alert)
        self.assertIn('Workspace locked: yes', lines)

    def test_auto_apply_and_errors_alert(self):
        self.assertTrue(triage.inspect(FakeHcp(fixtures(auto=True)), 'org', 'smoke')[1])
        self.assertTrue(triage.inspect(FakeHcp(fixtures(status='errored')), 'org', 'smoke')[1])

    def test_missing_fields_and_unsafe_ids_fail_closed(self):
        for change in ('locked', 'counts', 'run_id', 'status'):
            data = fixtures()
            if change == 'locked':
                del data['/organizations/org/workspaces/smoke']['attributes']['locked']
            elif change == 'counts':
                data['/plans/plan-example']['attributes']['resource-additions'] = None
            elif change == 'run_id':
                data['/organizations/org/workspaces/smoke']['relationships']['current-run']['data']['id'] = '../../other'
            else:
                data['/runs/run-example']['attributes']['status'] = 'unexpected'
            with self.subTest(change=change), self.assertRaises(triage.Unknown):
                triage.inspect(FakeHcp(data), 'org', 'smoke')

    def test_concurrent_workspace_change_is_unknown(self):
        client = FakeHcp(fixtures())
        original = client.get
        def changing(path):
            data = original(path)
            if path.endswith('/workspaces/smoke') and client.paths.count(path) == 2:
                data['attributes']['locked'] = True
            return data
        client.get = changing
        with self.assertRaises(triage.Unknown):
            triage.inspect(client, 'org', 'smoke')

    def test_no_run_is_supported(self):
        data = fixtures()
        data['/organizations/org/workspaces/smoke']['relationships']['current-run']['data'] = None
        lines, alert = triage.inspect(FakeHcp(data), 'org', 'smoke')
        self.assertFalse(alert)
        self.assertIn('Current run: none', lines)

    def test_http_client_only_uses_get_and_rejects_redirects(self):
        class Opener:
            def open(self, request, timeout):
                self.request = request
                self.timeout = timeout
                raise OSError('sensitive response')
        opener = Opener()
        with self.assertRaises(triage.Unknown):
            triage.Hcp('sensitive-token', opener).get('/runs/run-example')
        self.assertEqual(opener.request.get_method(), 'GET')
        self.assertEqual(opener.timeout, 30)
        self.assertIsNone(triage.NoRedirect().redirect_request(None, None, None, None, None, None))

    def test_error_output_never_exposes_secrets(self):
        with patch.object(triage.Path, 'read_text', side_effect=OSError('secret')), patch('sys.stderr', new_callable=io.StringIO) as err:
            result = triage.main(['--organization', 'org', '--workspace', 'smoke', '--token-file', 'private'])
        self.assertEqual(result, 2)
        self.assertNotIn('secret', err.getvalue())

    def test_discover_project_workspaces_paginates_and_sorts(self):
        class PagedHcp:
            def pages(self, path):
                if '/projects?' in path:
                    yield {'id': 'prj-abc123', 'attributes': {'name': 'azure-platform'}}
                elif 'filter%5Bproject%5D%5Bid%5D=prj-abc123' in path:
                    yield {'id': 'ws-2', 'attributes': {'name': 'beta'}}
                    yield {'id': 'ws-1', 'attributes': {'name': 'alpha'}}
        self.assertEqual(triage.discover_project_workspaces(PagedHcp(), 'org', 'azure-platform'), ['alpha', 'beta'])

    def test_discover_project_workspaces_fails_when_missing_or_empty(self):
        class EmptyHcp:
            def pages(self, path):
                if '/projects?' in path:
                    yield {'id': 'prj-abc123', 'attributes': {'name': 'azure-platform'}}
                return
        with self.assertRaises(triage.Unknown):
            triage.discover_project_workspaces(EmptyHcp(), 'org', 'missing')
        with self.assertRaises(triage.Unknown):
            triage.discover_project_workspaces(EmptyHcp(), 'org', 'azure-platform')
