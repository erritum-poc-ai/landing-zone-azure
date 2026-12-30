import datetime
import os
import pathlib
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import container_job  # noqa: E402


class ContainerJobTest(unittest.TestCase):
    @mock.patch("container_job.job.run")
    def test_one_utc_invocation_per_job(self, run):
        for scope in ("platform", "workload"):
            self.assertEqual(container_job.main([scope]), 0)
            run.assert_called_once_with(os.environ, mock.ANY, scope)
            self.assertIs(run.call_args.args[1].tzinfo, datetime.timezone.utc)
            run.reset_mock()

    @mock.patch("container_job.job.run")
    def test_reject_invalid_scope(self, run):
        for args in ([], ["all"], ["platform", "workload"]):
            self.assertEqual(container_job.main(args), 2)
        run.assert_not_called()

    @mock.patch("container_job.job.run", side_effect=RuntimeError("sensitive"))
    def test_failure_exit_code_and_redaction(self, run):
        with self.assertLogs(level="ERROR") as captured:
            self.assertEqual(container_job.main(["workload"]), 1)
        self.assertNotIn("sensitive", str(captured.output))
