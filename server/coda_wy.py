"""Restricted anonymous NetEase EAPI experiment.
Protocol reference: Wow-CaiCai/Coda at 6bcc56c13a02091a90ef7bd1dc4d9104855700cd,
NeteaseCrypto.swift and NeteaseAPI.swift.
SPDX-License-Identifier: AGPL-3.0-or-later
No account credentials, profile switching, previews or paid playback.
"""
import hashlib
import errno
import logging
import socket
import json
import re
import subprocess
from time import monotonic
from urllib.parse import urlencode, urlsplit, urlunsplit
from urllib.request import Request, build_opener, ProxyHandler
from urllib.error import HTTPError, URLError
from .coda_qq import NoRedirect, MAX_JSON

PATH = "/api/song/enhance/player/url/v1"
ENDPOINT = "https://interface.music.163.com/eapi/song/enhance/player/url/v1"
VERIFIED_HTTP_ORIGINS = frozenset(("m10.music.126.net", "m701.music.126.net", "m801.music.126.net"))
STANDARD_BITRATE = 128000
BITRATE_TOLERANCE = 128
LOG = logging.getLogger(__name__)
MIN_RETRY_BUDGET = 0.25


def encode_request(source_id, timeout):
    payload = json.dumps({"ids": "[" + source_id + "]", "level": "standard",
                          "encodeType": "mp3", "e_r": False}, separators=(",", ":"))
    digest = hashlib.md5(("nobody" + PATH + "use" + payload + "md5forencrypt").encode()).hexdigest()
    message = "-36cd479b6b5-".join((PATH, payload, digest)).encode()
    encrypted = subprocess.run(["/usr/bin/openssl", "enc", "-aes-128-ecb",
                                "-K", b"e82ckenh8dichen8".hex(), "-nosalt"],
                               input=message, capture_output=True, check=True,
                               timeout=timeout).stdout
    return urlencode({"params": encrypted.hex().upper()}).encode()


def approved(url):
    try:
        u = urlsplit(url)
        host = u.hostname or ""
        return (len(url) <= 4096 and not any(c.isspace() for c in url)
                and u.scheme == "https" and host.endswith((".music.126.net", ".music.163.com"))
                and u.port in (None, 443) and not u.username and not u.password and not u.fragment)
    except (TypeError, ValueError):
        return False


def normalize_free_url(url):
    """Use TLS only on exact origins verified in free-track live audits."""
    if not isinstance(url, str) or len(url) > 4096 or any(c.isspace() for c in url):
        return None
    if approved(url):
        return url
    try:
        p = urlsplit(url)
        if (p.scheme != "http" or p.hostname not in VERIFIED_HTTP_ORIGINS
                or p.username or p.password or p.fragment
                or p.port not in (None, 80) or not p.path.startswith("/")):
            return None
        result = urlunsplit(("https", p.hostname, p.path, p.query, ""))
        return result if approved(result) else None
    except (TypeError, ValueError):
        return None


def request_song(source_id, timeout):
    deadline = monotonic() + timeout
    body = encode_request(source_id, timeout)
    remaining = deadline - monotonic()
    if remaining <= 0:
        raise TimeoutError()
    req = Request(ENDPOINT, data=body, headers={
        "Content-Type": "application/x-www-form-urlencoded",
        "Accept": "application/json", "User-Agent": "MusicXStudio-Coda-Pilot/0.1"})
    with build_opener(ProxyHandler({}), NoRedirect()).open(req, timeout=remaining) as response:
        data = response.read(MAX_JSON + 1)
        if len(data) > MAX_JSON:
            raise ValueError("oversized response")
        return json.loads(data)


def probe(url, timeout):
    req = Request(url, method="HEAD", headers={"Accept": "audio/*"})
    with build_opener(ProxyHandler({}), NoRedirect()).open(req, timeout=timeout) as r:
        return {"size": int(r.headers.get("Content-Length", "0")),
                "type": r.headers.get_content_type()}


def transient_network_error(error):
    if isinstance(error, HTTPError):
        return error.code in (502, 503, 504)
    reason = error.reason if isinstance(error, URLError) else error
    if isinstance(reason, socket.gaierror):
        return reason.errno == socket.EAI_AGAIN
    if isinstance(reason, TimeoutError):
        return True
    return isinstance(reason, OSError) and reason.errno in (
        errno.ECONNRESET, errno.ECONNABORTED, errno.ETIMEDOUT, errno.EPIPE)


def failure_kind(error):
    if isinstance(error, HTTPError):
        return "http_" + str(error.code)
    reason = error.reason if isinstance(error, URLError) else error
    if isinstance(reason, (TimeoutError, subprocess.TimeoutExpired)):
        return "timeout"
    if isinstance(reason, socket.gaierror):
        return "dns"
    if transient_network_error(error):
        return "transient_connection"
    if isinstance(error, OSError):
        return "network_or_os"
    if isinstance(error, subprocess.CalledProcessError):
        return "crypto_process"
    return "invalid_response"


def resolve_wy(source_id, quality, request=request_song, verify=probe, budget=1.8):
    if quality != "128k" or not re.fullmatch(r"[1-9][0-9]{0,18}", source_id):
        return {"status": "no_match"}
    started = monotonic()
    deadline = started + budget
    stage = "api"
    retried = False

    def call(fn, value):
        nonlocal retried
        while True:
            left = deadline - monotonic()
            if left <= 0:
                raise TimeoutError()
            try:
                return fn(value, left)
            except OSError as error:
                if (retried or not transient_network_error(error)
                        or deadline - monotonic() < MIN_RETRY_BUDGET):
                    raise
                retried = True
                LOG.warning("coda_wy stage=%s event=retry reason=%s", stage, failure_kind(error))

    try:
        data = call(request, source_id)
        stage = "api_metadata"
        if data.get("code") in (401, 403):
            return {"status": "denied"}
        if data.get("code") != 200:
            LOG.warning("coda_wy stage=%s event=failed reason=upstream_status", stage)
            return {"status": "error"}
        rows = data.get("data") or []
        if len(rows) != 1 or str(rows[0].get("id")) != source_id:
            return {"status": "no_match"}
        row = rows[0]
        if row.get("code") in (401, 403, 404) or row.get("freeTrialInfo") is not None:
            return {"status": "denied"}
        if row.get("fee") not in (0, 8) and row.get("fee") is not None:
            return {"status": "denied"}
        if type(row.get("fee")) is not int or row["fee"] != 0 or row.get("code") != 200:
            return {"status": "no_match"}
        url, size, duration = normalize_free_url(row.get("url")), row.get("size"), row.get("time")
        if (not isinstance(url, str) or not approved(url)
                or "freeTrialInfo" not in row or type(row.get("br")) is not int
                or abs(row["br"] - STANDARD_BITRATE) > BITRATE_TOLERANCE
                or row.get("type") != "mp3" or type(size) is not int
                or type(duration) is not int or not 1000 <= duration <= 7200000
                or not 112000 <= size * 8000 / duration <= 144000):
            return {"status": "no_match"}
        expiry = row.get("expi")
        if type(expiry) is not int or expiry <= 15:
            return {"status": "no_match"}
        left = budget - (monotonic() - started)
        if left <= 0:
            return {"status": "timeout"}
        stage = "cdn_head"
        header = call(verify, url)
        stage = "cdn_metadata"
        if header.get("size") != size or header.get("type") not in ("audio/mpeg", "audio/mp3"):
            LOG.warning("coda_wy stage=%s event=failed reason=header_mismatch", stage)
            return {"status": "no_match"}
        if monotonic() >= deadline:
            raise TimeoutError()
        ttl = min(30, expiry - 15 - int(monotonic() - started))
        if ttl <= 0:
            return {"status": "no_match"}
        return {"status": "ok", "url": url, "quality": "128k", "expires_in": ttl,
                "public_full_track_verified": True}
    except (TimeoutError, subprocess.TimeoutExpired) as error:
        LOG.warning("coda_wy stage=%s event=failed reason=%s", stage, failure_kind(error))
        return {"status": "timeout"}
    except HTTPError as error:
        LOG.warning("coda_wy stage=%s event=failed reason=%s", stage, failure_kind(error))
        return {"status": "denied" if error.code in (401, 403) else "error"}
    except (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.CalledProcessError) as error:
        kind = failure_kind(error)
        LOG.warning("coda_wy stage=%s event=failed reason=%s", stage, kind)
        return {"status": "timeout" if kind == "timeout" else "error"}
