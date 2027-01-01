# Backup cost centre change window

The direct tag preview made the identity output unknown, including the
function's `AZURE_CLIENT_ID` and `AzureWebJobsStorage__clientId` settings.
Storage, virtual network and vault request bodies also omitted network fields
returned by Azure. Those omissions were not Terraform unknowns. Avoid sending
these bodies altogether. Keep Terraform's normal drift detection enabled.

1. Before staging recovery or additional backup alerts, reserve an exclusive
   window with auto-apply off. Confirm billing approval, tag write access at
   all 15 scopes and policy compatibility. Capture current tags, identity and
   client IDs, network rules and a successful backup. Stop on any mismatch.
2. Keep `cost_centre_tag` unchanged. Pass its current value as
   `backup_tag_migration_source` for one run only. Review a fresh plan for
   exactly 15 apply-time actions, one per existing tagged scope. Each must
   PATCH `providers/Microsoft.Resources/tags/default` with Merge and only
   `cost-centre=azure-platform`. Reject other changes, unknown request values,
   unexpected refresh differences or any modification of existing resources.
3. Only after separate approval, perform the merge. Verify every scope and
   unrelated tag, client IDs, subnet and firewall settings and backup health.
   Block unrelated runs throughout. The old persistent input could otherwise
   trigger a reversal. The merge is not atomic.
4. Once verified, set the persistent `cost_centre_tag` to `azure-platform`
   and leave the one-run input unset. Review a refreshed plan that only drops
   the 15 apply-only action records. No Azure delete should run. Obtain approval
   for cleanup and require an empty follow-up plan before reopening the queue.
5. On partial failure, stop. Reconcile live tags against the snapshot. With
   approval, merge the recorded value back only where this run changed it,
   restore the original input and reconcile action records as above. Never
   assume dropping an action reverses the tag. Check the next scheduled backup.
