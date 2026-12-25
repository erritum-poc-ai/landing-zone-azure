"""Small HTTPS client that never puts URLs, headers or bodies into errors."""

import json
import time
import urllib.error
import urllib.parse
import urllib.request

RETRY_STATUSES = {429, 500, 502, 503, 504}
REDIRECT_STATUSES = {301, 302, 303, 307, 308}
MAX_RESPONSE_BYTES = 16 * 1024 * 1024
HARD_MAX_RESPONSE_BYTES = 64 * 1024 * 1024


class HttpError(Exception):
    """A failed request, described only by method, host and status."""

    def __init__(self, method, url, status):
        host = urllib.parse.urlsplit(url).hostname
        super().__init__(f"{method} {host} returned {status}")
        self.status = status


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


_OPENER = urllib.request.build_opener(_NoRedirect)


def send_once(method, url, headers, body):
    """Send one request and return (status, headers, body) without redirects."""
    request = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with _OPENER.open(request, timeout=60) as response:
            return response.status, dict(response.headers), response.read(HARD_MAX_RESPONSE_BYTES + 1)
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers), b""
    except (urllib.error.URLError, TimeoutError):
        return 599, {}, b""


class Client:
    def __init__(self, send=send_once, sleep=time.sleep):
        self._send = send
        self._sleep = sleep

    def request(self, method, url, headers=None, body=None, allowed_hosts=None, max_bytes=MAX_RESPONSE_BYTES):
        """Return the body of a successful response.

        Follows redirects for GET, and drops the Authorization header as soon
        as the host changes. `allowed_hosts` limits every hop. `max_bytes` caps
        response memory usage.
        """
        headers = dict(headers or {})
        for _ in range(5):
            parts = urllib.parse.urlsplit(url)
            if parts.scheme != "https" or (allowed_hosts and parts.hostname not in allowed_hosts):
                raise HttpError(method, url, "a disallowed address")
            status, response_headers, data = self._attempt(method, url, headers, body)
            if status in REDIRECT_STATUSES and method == "GET":
                location = {k.lower(): v for k, v in response_headers.items()}.get("location")
                if not location:
                    raise HttpError(method, url, status)
                target = urllib.parse.urljoin(url, location)
                if urllib.parse.urlsplit(target).hostname != parts.hostname:
                    headers.pop("Authorization", None)
                url = target
                continue
            if not 200 <= status < 300:
                raise HttpError(method, url, status)
            if len(data) > max_bytes:
                raise HttpError(method, url, "response too large")
            return data
        raise HttpError(method, url, "too many redirects")

    def _attempt(self, method, url, headers, body):
        # Blob uploads use If-None-Match, so repeating a request is safe.
        for attempt in range(4):
            result = self._send(method, url, headers, body)
            if result[0] not in RETRY_STATUSES | {599} or attempt == 3:
                return result
            self._sleep(2**attempt * 2)
        raise AssertionError("unreachable")

    def get_json(self, url, headers=None, allowed_hosts=None):
        return json.loads(self.request("GET", url, headers, allowed_hosts=allowed_hosts))
