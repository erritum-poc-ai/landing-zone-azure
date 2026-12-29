"""Small HTTPS client that never puts URLs, headers or bodies into errors."""

import base64
import hashlib
import json
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass

RETRY_STATUSES = {429, 500, 502, 503, 504}
REDIRECT_STATUSES = {301, 302, 303, 307, 308}
MAX_RESPONSE_BYTES = 16 * 1024 * 1024
HARD_MAX_RESPONSE_BYTES = 64 * 1024 * 1024
STREAM_CHUNK_BYTES = 64 * 1024


@dataclass(frozen=True)
class StreamedBody:
    """Properties calculated while a response is streamed to a file."""

    size: int
    sha256: str
    content_md5: str


class _ResponseTooLarge(Exception):
    pass


class _BoundedFileSink:
    """Write bounded chunks to a file and hash exactly the bytes written."""

    def __init__(self, destination, max_bytes):
        self._destination = destination
        self._max_bytes = max_bytes
        self.reset()

    def reset(self):
        self._destination.seek(0)
        self._destination.truncate(0)
        self._size = 0
        self._sha256 = hashlib.sha256()
        self._md5 = hashlib.md5(usedforsecurity=False)

    def write(self, chunk):
        if self._size + len(chunk) > self._max_bytes:
            raise _ResponseTooLarge
        self._destination.write(chunk)
        self._sha256.update(chunk)
        self._md5.update(chunk)
        self._size += len(chunk)

    def result(self):
        self._destination.flush()
        self._destination.seek(0)
        return StreamedBody(
            size=self._size,
            sha256=self._sha256.hexdigest(),
            content_md5=base64.b64encode(self._md5.digest()).decode(),
        )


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


def send_to_file_once(method, url, headers, body, sink):
    """Send one request and stream its response through a bounded sink."""
    request = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with _OPENER.open(request, timeout=60) as response:
            while True:
                chunk = response.read(STREAM_CHUNK_BYTES)
                if not chunk:
                    break
                sink.write(chunk)
            return response.status, dict(response.headers)
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers)
    except (urllib.error.URLError, TimeoutError):
        return 599, {}


class Client:
    def __init__(self, send=send_once, send_stream=send_to_file_once, sleep=time.sleep):
        self._send = send
        self._send_stream = send_stream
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

    def request_to_file(
        self,
        method,
        url,
        destination,
        headers=None,
        body=None,
        allowed_hosts=None,
        max_bytes=MAX_RESPONSE_BYTES,
    ):
        """Stream a successful response to a bounded, rewindable file."""
        headers = dict(headers or {})
        sink = _BoundedFileSink(destination, max_bytes)
        for _ in range(5):
            parts = urllib.parse.urlsplit(url)
            if parts.scheme != "https" or (allowed_hosts and parts.hostname not in allowed_hosts):
                raise HttpError(method, url, "a disallowed address")
            try:
                status, response_headers = self._attempt_to_file(method, url, headers, body, sink)
            except _ResponseTooLarge as error:
                raise HttpError(method, url, "response too large") from error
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
            return sink.result()
        raise HttpError(method, url, "too many redirects")

    def _attempt(self, method, url, headers, body):
        # Blob uploads use If-None-Match, so repeating a request is safe.
        for attempt in range(4):
            if hasattr(body, "seek"):
                body.seek(0)
            result = self._send(method, url, headers, body)
            if result[0] not in RETRY_STATUSES | {599} or attempt == 3:
                return result
            self._sleep(2**attempt * 2)
        raise AssertionError("unreachable")

    def _attempt_to_file(self, method, url, headers, body, sink):
        for attempt in range(4):
            if hasattr(body, "seek"):
                body.seek(0)
            sink.reset()
            result = self._send_stream(method, url, headers, body, sink)
            if result[0] not in RETRY_STATUSES | {599} or attempt == 3:
                return result
            self._sleep(2**attempt * 2)
        raise AssertionError("unreachable")

    def get_json(self, url, headers=None, allowed_hosts=None):
        return json.loads(self.request("GET", url, headers, allowed_hosts=allowed_hosts))
