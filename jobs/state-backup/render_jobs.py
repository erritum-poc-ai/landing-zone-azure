"""Render owner-operated ARM deployments without copying bindings into files."""

import argparse
import json
import re

SCHEDULES = {"platform": "30 16 * * *", "workload": "0 17 * * *"}
SETTINGS = (
    "AZURE_CLIENT_ID", "BACKUP_BLOB_ENDPOINT", "BACKUP_CONTAINER", "HCP_TOKEN_SECRET_URI",
    "HCP_ORGANIZATION", "HCP_PROJECT", "EXPECTED_WORKSPACES", "PLATFORM_WORKSPACES",
    "EXPORT_SUBSCRIPTION_IDS", "EXPORT_APP_NAME_PREFIX",
)


def render(suffix, digest, scheduled=False):
    if not re.fullmatch("[0-9a-f]{10}", suffix) or not re.fullmatch("sha256:[0-9a-f]{64}", digest):
        raise ValueError("Expected a backup account suffix and immutable SHA-256 manifest digest")
    server = f"crlzbk{suffix}.azurecr.io"
    identity = "resourceId('Microsoft.ManagedIdentity/userAssignedIdentities','id-lz-state-backup-job')"
    source = f"list(resourceId('Microsoft.Web/sites/config','func-lz-backup-{suffix}','appsettings'),'2024-04-01').properties"
    resources = []
    for scope, cron in SCHEDULES.items():
        trigger = "Schedule" if scheduled else "Manual"
        policy = {"parallelism": 1, "replicaCompletionCount": 1}
        if scheduled:
            policy["cronExpression"] = cron
        env = [{"name": key, "value": f"[{source}.{key}]"} for key in SETTINGS]
        env.append({"name": "WORKSPACE_BINDINGS", "secretRef": "bindings"})
        resources.append({
            "type": "Microsoft.App/jobs",
            "apiVersion": "2025-07-01",
            "location": "australiaeast",
            "tags": "[resourceGroup().tags]",
            "name": f"job-lz-backup-{scope}",
            "identity": {"type": "UserAssigned", "userAssignedIdentities": {f"[{identity}]": {}}},
            "properties": {
                "environmentId": "[resourceId('Microsoft.App/managedEnvironments','cae-lz-backup-aue')]",
                "workloadProfileName": "Consumption",
                "configuration": {
                    "triggerType": trigger,
                    f"{trigger.lower()}TriggerConfig": policy,
                    "replicaTimeout": 1500,
                    "replicaRetryLimit": 0,
                    "registries": [{"server": server, "identity": f"[{identity}]"}],
                    "secrets": [{"name": "bindings", "value": f"[{source}.WORKSPACE_BINDINGS]"}],
                },
                "template": {"containers": [{
                    "name": "backup", "image": f"{server}/state-backup@{digest}",
                    "args": [scope], "env": env, "resources": {"cpu": 0.5, "memory": "1Gi"},
                }]},
            },
        })
    return {
        "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentTemplate.json#",
        "contentVersion": "1.0.0.0", "resources": resources,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("suffix")
    parser.add_argument("digest")
    parser.add_argument("--scheduled", action="store_true")
    args = parser.parse_args()
    print(json.dumps(render(args.suffix, args.digest, args.scheduled), indent=2))
