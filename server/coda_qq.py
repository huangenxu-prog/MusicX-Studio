"""Experimental anonymous QQ direct-CDN resolver, standard MP3 only.

Protocol reference: Wow-CaiCai/Coda, commit 6bcc56c13a02091a90ef7bd1dc4d9104855700cd,
Sources/Coda/Core/API/Providers/QQMusicAPI.swift (songDetail, vkeyResult).
This limited Python implementation deliberately excludes credential renewal,
alternate filename retries, restricted tracks and audio downloads.
SPDX-License-Identifier: AGPL-3.0-or-later
"""
import json
import re
import secrets
from time import monotonic
from urllib.parse import urlencode, urlsplit, urljoin, urlunsplit
from urllib.request import Request, build_opener, HTTPRedirectHandler, ProxyHandler
from urllib.error import HTTPError

RPC = "https://u.y.qq.com/cgi-bin/musicu.fcg"
CDN_HOSTS = frozenset(("isure.stream.qqmusic.qq.com", "dl.stream.qqmusic.qq.com",
                       "ws.stream.qqmusic.qq.com", "streamoc.music.tc.qq.com",
                       "aqqmusic.tc.qq.com", "sjy6.stream.qqmusic.qq.com"))
MAX_JSON = 1024 * 1024
GUID = str(secrets.randbelow(9000000000) + 1000000000)


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def _approved_cdn(url):
    try:
        parsed = urlsplit(url)
        return (len(url) <= 4096 and not any(c.isspace() for c in url)
                and parsed.scheme == "https" and parsed.hostname in CDN_HOSTS
                and parsed.port in (None, 443) and not parsed.username
                and not parsed.password and not parsed.fragment)
    except (ValueError, TypeError):
        return False


def _https_base(base):
    """Normalize only known provider origins; never send a cleartext request."""
    try:
        u = urlsplit(base)
        if (u.scheme not in ("http", "https") or u.hostname not in CDN_HOSTS
                or u.username or u.password or u.query or u.fragment
                or u.path not in ("", "/")
                or u.port not in (None, 80 if u.scheme == "http" else 443)):
            return None
        result = urlunsplit(("https", u.hostname, "/", "", ""))
        return result if _approved_cdn(result) else None
    except (TypeError, ValueError, AttributeError):
        return None


def _candidates(path, bases, filename):
    try:
        p = urlsplit(path)
        if p.scheme or p.netloc:
            candidates = [path] if p.scheme == "https" else []
        else:
            # Accept the exact requested file only; no alternative filename,
            # path traversal, or host replacement.
            if p.path not in (filename, "/" + filename) or p.fragment:
                return []
            candidates = [urljoin(base, path) for raw in bases
                          if (base := _https_base(raw)) is not None]
        return list(dict.fromkeys(url for url in candidates
                                  if _approved_cdn(url)
                                  and urlsplit(url).path == "/" + filename))
    except (TypeError, ValueError):
        return []


def _transport(method, url, payload, timeout):
    headers = {"Accept": "application/json" if method != "HEAD" else "audio/*",
               "User-Agent": "MusicXStudio-Coda-Pilot/0.1"}
    if method == "POST":
        headers["Content-Type"] = "application/json"
    body = json.dumps(payload, separators=(",", ":")).encode() if method == "POST" else None
    if method == "GET":
        url += "?" + urlencode({"format": "json", "data": json.dumps(payload, separators=(",", ":"))})
    opener = build_opener(ProxyHandler({}), NoRedirect())
    with opener.open(Request(url, data=body, headers=headers, method=method), timeout=timeout) as response:
        if response.status != 200:
            raise ValueError("unexpected HTTP status")
        if method == "HEAD":
            return {"size": int(response.headers.get("Content-Length", "0")),
                    "type": response.headers.get_content_type()}
        data = response.read(MAX_JSON + 1)
        if len(data) > MAX_JSON:
            raise ValueError("oversized upstream response")
        return json.loads(data)


def resolve_qq(source_id, quality, transport=_transport, budget=1.8):
    """Return status and validated URL fields; ambiguous authorization fails closed."""
    if quality != "128k" or not re.fullmatch(r"[A-Za-z0-9]{1,64}", source_id):
        return {"status": "no_match"}
    deadline = monotonic() + budget

    def call(method, url, payload=None):
        left = deadline - monotonic()
        if left <= 0:
            raise TimeoutError("deadline")
        return transport(method, url, payload, left)

    try:
        detail = call("POST", RPC, {
            "comm": {"ct": 24, "cv": 0, "uin": "0"},
            "songinfo": {"module": "music.pf_song_detail_svr",
                         "method": "get_song_detail_yqq",
                         "param": {"song_mid": source_id}},
        })
        block = detail.get("songinfo") or {}
        if detail.get("code") != 0 or block.get("code") != 0:
            return {"status": "error"}
        track = (block.get("data") or {}).get("track_info") or {}
        if track.get("mid") != source_id:
            return {"status": "no_match"}
        pay = track.get("pay") or {}
        # Require explicit free-play metadata. Do not infer entitlement from a URL.
        if type(pay.get("pay_play")) is not int:
            return {"status": "no_match"}
        if pay["pay_play"] != 0:
            return {"status": "denied"}
        # Conflicting or incomplete paid-track metadata is not evidence of
        # anonymous full-track entitlement. Skip before requesting playback.
        if any(type(pay.get(k)) is not int or pay[k] != 0
               for k in ("pay_month", "price_track", "price_album")):
            return {"status": "no_match"}
        file = track.get("file") or {}
        media = file.get("media_mid")
        size = file.get("size_128mp3")
        seconds = track.get("interval")
        if (not isinstance(media, str) or not re.fullmatch(r"[A-Za-z0-9]{1,64}", media)
                or type(size) is not int or type(seconds) is not int
                or not 1 <= seconds <= 7200 or size <= 0
                or not 112000 <= size * 8 / seconds <= 144000):
            return {"status": "no_match"}
        filename = "M500" + source_id + media + ".mp3"
        response = call("GET", RPC, {
            "comm": {"uin": 0, "format": "json", "ct": 24, "cv": 0},
            "req_0": {"module": "vkey.GetVkeyServer", "method": "CgiGetVkey",
                      "param": {"filename": [filename], "guid": GUID,
                                "songmid": [source_id], "songtype": [0],
                                "uin": "0", "loginflag": 0, "platform": "20"}},
        })
        req = response.get("req_0") or {}
        if response.get("code") != 0 or req.get("code") != 0:
            return {"status": "error"}
        data = req.get("data") or {}
        infos = data.get("midurlinfo") or []
        if len(infos) != 1:
            return {"status": "no_match"}
        info = infos[0]
        if info.get("songmid") != source_id or info.get("filename") != filename:
            return {"status": "no_match"}
        if info.get("result") == 104003:
            return {"status": "denied"}
        if info.get("result") != 0:
            return {"status": "error"}
        path = info.get("purl")
        if not isinstance(path, str) or not path:
            return {"status": "denied"}
        if info.get("freeTrialInfo") or info.get("trial") or info.get("isTrial"):
            return {"status": "denied"}
        # The successful response echoes the exact requested filename, but
        # may return a canonical single-MID relative path when both IDs agree.
        # Accept only the actual returned path; never rewrite it or issue a
        # second vkey request. All entitlement and HEAD checks still apply.
        path_filename = filename
        parsed_path = urlsplit(path)
        if media == source_id and not parsed_path.scheme and not parsed_path.netloc:
            canonical = "M500" + source_id + ".mp3"
            if parsed_path.path in (canonical, "/" + canonical):
                path_filename = canonical
        for url in _candidates(path, data.get("sip") or [], path_filename):
            try:
                header = call("HEAD", url)
            except HTTPError as error:
                if error.code in (401, 403):
                    return {"status": "denied"}
                continue
            if header.get("size") == size and header.get("type") in ("audio/mpeg", "audio/mp3"):
                return {"status": "ok", "url": url, "quality": "128k", "expires_in": 30,
                        "public_full_track_verified": True}
        return {"status": "no_match"}
    except TimeoutError:
        return {"status": "timeout"}
    except HTTPError as error:
        return {"status": "denied" if error.code in (401, 403) else "error"}
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return {"status": "error"}
