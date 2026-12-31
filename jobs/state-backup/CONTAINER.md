# Platform backup jobs

See [platform administration backup rollout and verification](../../docs/platform-backups.md).

Use a separate operator for release. Routine Terraform must have no job write,
start, secret-list, registry push or identity assignment permission. Terraform
tracks the backup network and destinations. The operator owns the registry,
internal environment, role assignments and jobs outside that workspace.

1. In the backup resource group create a dedicated Basic registry named
   `crlzbk<SUFFIX>`, with anonymous and admin access disabled. Use the same
   ten-character suffix as the existing Function. Grant the job identity
   AcrPull here. Use an independent, temporary AcrPush publisher.
2. Create `cae-lz-backup-aue` in Australia East with an internal Consumption
   workload profile on `snet-backup-aca` and Azure Monitor as log destination.
   Confirm both endpoints, default-deny ACLs, existing access exceptions,
   identity permissions and the Function's reviewed workspace inventory.
3. Run `python -m unittest discover -s tests` here. Build for linux/amd64
   with `docker build -t backup-scopes:review .`. Push to the registry's
   state-backup repository. Verify the manifest digest against the release
   receipt and revoke temporary push. Keep the source and digest for rollback.
4. Run `python render_jobs.py SUFFIX sha256:DIGEST > manual.json` outside
   source control and deploy in incremental mode. ARM resolves selected
   configuration from the existing Function, including private bindings
   stored as a job secret. Keep that configuration source for redeployment.
   Re-render after inventory changes. Never export app settings to disk.
5. Run each job once. Verify successful exits, settings, both completion
   records and a fresh copied result for every bound workspace in StorageBlobLogs.
   Stop the Function outside its execution window. Deploy the same template
   rendered with `--scheduled`. Verify platform at 16:30 UTC and workload
   at 17:00 UTC. Verify the next daily results independently.
6. To roll back, redeploy manual mode first, wait for any active jobs to
   finish and restart the preserved Function. Verify the original timer.
   Keep monitoring gaps visible until both scopes have fresh evidence.
