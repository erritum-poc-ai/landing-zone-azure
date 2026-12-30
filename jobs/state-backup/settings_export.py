"""Export identity, permission and HCP settings that state does not cover.

Only listed fields are kept, so a new field in an API response is never
exported by accident.
"""

import urllib.parse

from http_client import HttpError

GRAPH = "https://graph.microsoft.com/v1.0"
ARM = "https://management.azure.com"
GRAPH_HOSTS = {"graph.microsoft.com"}
ARM_HOSTS = {"management.azure.com"}

WORKSPACE_FIELDS = (
    "name",
    "auto-apply",
    "execution-mode",
    "terraform-version",
    "working-directory",
    "trigger-patterns",
    "speculative-enabled",
    "file-triggers-enabled",
)
VARIABLE_FIELDS = ("key", "category", "hcl", "sensitive")


def pick(source, fields):
    return {field: source.get(field) for field in fields}


def export_entra(client, identity, name_prefixes):
    headers = identity.bearer("https://graph.microsoft.com")
    prefixes = [name_prefixes] if isinstance(name_prefixes, str) else list(name_prefixes)

    def items(path):
        url = f"{GRAPH}{path}"
        while url:
            page = client.get_json(url, headers, GRAPH_HOSTS)
            yield from page["value"]
            url = page.get("@odata.nextLink")

    def query(**parameters):
        return urllib.parse.urlencode({f"${key}": value for key, value in parameters.items()})

    applications = []
    seen_app_ids = set()
    for name_prefix in prefixes:
        matching = query(
            filter=f"startswith(displayName,'{name_prefix}')",
            select="id,appId,displayName,signInAudience,requiredResourceAccess",
        )
        for application in items(f"/applications?{matching}"):
            if application["appId"] in seen_app_ids:
                continue
            seen_app_ids.add(application["appId"])
            entry = pick(application, ("appId", "displayName", "signInAudience", "requiredResourceAccess"))
            entry["federatedCredentials"] = [
                pick(item, ("name", "issuer", "subject", "audiences"))
                for item in items(f"/applications/{application['id']}/federatedIdentityCredentials")
            ]
            principals = query(
                filter=f"appId eq '{application['appId']}'",
                select="id,displayName,accountEnabled",
            )
            entry["servicePrincipals"] = [
                {
                    **pick(principal, ("id", "displayName", "accountEnabled")),
                    "appRoleAssignments": [
                        pick(item, ("appRoleId", "resourceId", "resourceDisplayName"))
                        for item in items(f"/servicePrincipals/{principal['id']}/appRoleAssignments")
                    ],
                }
                for principal in items(f"/servicePrincipals?{principals}")
            ]
            applications.append(entry)
    if not applications:
        raise RuntimeError("no app registrations matched the configured name prefixes")
    return applications


def export_rbac(client, identity, subscription_ids):
    headers = identity.bearer(ARM)

    def items(url):
        while url:
            page = client.get_json(url, headers, ARM_HOSTS)
            yield from page["value"]
            url = page.get("nextLink")

    result = []
    for subscription in subscription_ids:
        base = f"{ARM}/subscriptions/{subscription}/providers/Microsoft.Authorization"
        custom = urllib.parse.quote("type eq 'CustomRole'")
        result.append(
            {
                "subscriptionId": subscription,
                # Includes assignments inherited from management groups.
                "roleAssignments": [
                    pick(
                        item["properties"],
                        ("principalId", "principalType", "roleDefinitionId", "scope", "condition"),
                    )
                    for item in items(f"{base}/roleAssignments?api-version=2022-04-01")
                ],
                "customRoles": [
                    {
                        "id": item["id"],
                        **pick(item["properties"], ("roleName", "description", "permissions", "assignableScopes")),
                    }
                    for item in items(f"{base}/roleDefinitions?api-version=2022-04-01&$filter={custom}")
                ],
            }
        )
    return result


def export_hcp_projects(hcp, projects, selected):
    """Export one project in the original shape, or a list under `projects`."""
    if len(projects) == 1:
        return export_hcp(hcp, projects[0], selected[projects[0]])
    return {"projects": [export_hcp(hcp, project, selected[project]) for project in projects]}


def export_hcp(hcp, project, names):
    project_id = hcp.project_id(project)
    workspaces = []
    # Resolve by pinned ID. Never enumerate an unrelated trust scope here.
    for name in sorted(names):
        binding = hcp.bindings[f"{project}/{name}"]
        workspace = hcp.get(f"/workspaces/{binding['id']}")["data"]
        attributes = workspace["attributes"]
        if (binding["id"] != workspace["id"] or attributes["name"] != name
                or workspace["relationships"]["project"]["data"]["id"] != project_id):
            raise RuntimeError("untrusted workspace metadata")
        repo = attributes.get("vcs-repo") or {}
        workspaces.append(
            {
                **pick(attributes, WORKSPACE_FIELDS),
                "vcsRepository": pick(repo, ("identifier", "branch")),
                # Names and flags only. Values are never exported.
                "variables": [
                    pick(item["attributes"], VARIABLE_FIELDS)
                    for item in hcp.pages(f"/workspaces/{workspace['id']}/vars")
                ],
            }
        )

    def optional(path, convert):
        # A team token may not be allowed to read team settings. Record a
        # refusal in the export instead of leaving the section out silently.
        try:
            return [convert(item) for item in hcp.pages(path)]
        except HttpError as error:
            if error.status not in (403, 404):
                raise
            return {"unavailable": error.status}

    query = urllib.parse.urlencode({"filter[project][id]": project_id})
    return {
        "project": project,
        "workspaces": workspaces,
        # HCP shows a team token only what its own team may see, so these
        # lists can be incomplete even when the requests succeed.
        "visibleToBackupTeam": {
            "teams": optional(
                f"/organizations/{hcp.organization}/teams",
                lambda item: pick(item["attributes"], ("name", "visibility", "organization-access")),
            ),
            "teamProjectAccess": optional(
                f"/team-projects?{query}",
                lambda item: {
                    "teamId": item["relationships"]["team"]["data"]["id"],
                    **pick(item["attributes"], ("access", "project-access", "workspace-access")),
                },
            ),
        },
    }
