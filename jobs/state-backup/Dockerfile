FROM python:3.15.3-slim-bookworm@sha256:d774b04182cb28e408cc2857045ca7de23fcd4e813e901ea7c7038c0f43c8017
WORKDIR /app
COPY --chmod=0444 azure_access.py backup.py container_job.py hcp.py http_client.py job.py settings_export.py state_metadata.py workspace_process.py workspace_worker.py ./
USER 65532:65532
ENTRYPOINT ["python", "-B", "-u", "/app/container_job.py"]
