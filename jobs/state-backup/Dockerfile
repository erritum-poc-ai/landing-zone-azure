FROM python:3.12-slim-bookworm@sha256:632b142d1919e68b62ff253ce73cec78dc0ea7ae7809f096f50e36311ac3d0b2
WORKDIR /app
COPY --chmod=0444 azure_access.py backup.py container_job.py hcp.py http_client.py job.py settings_export.py state_metadata.py workspace_process.py workspace_worker.py ./
USER 65532:65532
ENTRYPOINT ["python", "-B", "-u", "/app/container_job.py"]
