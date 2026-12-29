"""Run the production worker against an in-memory cloud in a separate process."""

from test_job import FakeCloud

import workspace_worker

if __name__ == "__main__":
    cloud = FakeCloud(states={"invalid": b"invalid"})
    workspace_worker.Client = cloud.client
    raise SystemExit(workspace_worker.main())
