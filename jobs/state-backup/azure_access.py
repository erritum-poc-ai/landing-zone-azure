"""Managed identity tokens, Key Vault secret reads and new-blob uploads."""

import base64
import hashlib
import json
import urllib.parse

STORAGE_API_VERSION = "2023-11-03"


class ManagedIdentity:
    def __init__(self, client, endpoint, header, client_id):
        self._client = client
        self._endpoint = endpoint
        self._header = header
        self._client_id = client_id

    def token(self, resource):
        query = urllib.parse.urlencode(
            {"api-version": "2019-08-01", "resource": resource, "client_id": self._client_id}
        )
        # The identity endpoint is a local, plain HTTP address supplied by the
        # platform, so it bypasses the HTTPS-only client.
        status, _, data = self._client._send(
            "GET", f"{self._endpoint}?{query}", {"X-IDENTITY-HEADER": self._header}, None
        )
        if status != 200:
            raise RuntimeError(f"managed identity token request returned {status}")
        return json.loads(data)["access_token"]

    def bearer(self, resource):
        return {"Authorization": f"Bearer {self.token(resource)}"}


def read_secret(client, identity, secret_uri):
    url = f"{secret_uri}?api-version=7.4"
    return client.get_json(url, identity.bearer("https://vault.azure.net"))["value"]


class BlobWriter:
    """Creates new blobs. It never overwrites, reads or deletes."""

    def __init__(self, client, identity, endpoint, container):
        self._client = client
        self._identity = identity
        self._base = f"{endpoint.rstrip('/')}/{container}"

    def create(self, path, data, metadata=None):
        content_md5 = base64.b64encode(hashlib.md5(data, usedforsecurity=False).digest()).decode()
        self._create(path, data, len(data), content_md5, metadata)

    def create_file(self, path, source, size, content_md5, metadata=None):
        """Create a blob from a rewindable file without buffering its contents."""
        self._create(path, source, size, content_md5, metadata)

    def _create(self, path, data, size, content_md5, metadata):
        headers = self._identity.bearer("https://storage.azure.com/")
        headers.update(
            {
                "x-ms-version": STORAGE_API_VERSION,
                "x-ms-blob-type": "BlockBlob",
                "If-None-Match": "*",
                "Content-Type": "application/json",
                "Content-Length": str(size),
                # Storage rejects the upload if the bytes arrive damaged.
                "Content-MD5": content_md5,
            }
        )
        for name, value in (metadata or {}).items():
            headers[f"x-ms-meta-{name}"] = str(value)
        self._client.request("PUT", f"{self._base}/{urllib.parse.quote(path)}", headers, data)
