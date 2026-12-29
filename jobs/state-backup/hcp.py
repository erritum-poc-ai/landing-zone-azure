"""Read-only HCP Terraform API access."""

import urllib.parse

API = "https://app.terraform.io/api/v2"
API_HOSTS = {"app.terraform.io"}
# State downloads start on the API host and redirect to a signed archive link.
DOWNLOAD_HOSTS = {"app.terraform.io", "archivist.terraform.io"}


class Hcp:
    def __init__(self, client, token, organization):
        self._client = client
        self._headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/vnd.api+json",
        }
        self.organization = organization

    def get(self, path):
        return self._client.get_json(f"{API}{path}", self._headers, API_HOSTS)

    def pages(self, path):
        url = f"{API}{path}"
        while url:
            page = self._client.get_json(url, self._headers, API_HOSTS)
            yield from page["data"]
            url = (page.get("links") or {}).get("next")

    def project_id(self, name):
        query = urllib.parse.urlencode({"filter[names]": name})
        for project in self.pages(f"/organizations/{self.organization}/projects?{query}"):
            if project["attributes"]["name"] == name:
                return project["id"]
        raise RuntimeError("HCP project not found")

    def workspaces(self, project_id):
        query = urllib.parse.urlencode({"filter[project][id]": project_id, "page[size]": 100})
        return list(self.pages(f"/organizations/{self.organization}/workspaces?{query}"))

    def download(self, url, destination):
        """Stream a state download into a bounded, rewindable file."""
        return self._client.request_to_file(
            "GET",
            url,
            destination,
            self._headers,
            allowed_hosts=DOWNLOAD_HOSTS,
            max_bytes=64 * 1024 * 1024,
        )
