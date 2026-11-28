"""Experimental native playback resolution. No audio proxy, credentials or alternate unlocks."""
import argparse
import json
import re
import time
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen
from urllib.error import URLError
from . import catalog

ENDPOINT = "https://music.163.com/api/song/enhance/player/url"

def native_request(song_id):
    body = urlencode({"ids": "[" + song_id + "]", "br": 128000}).encode()
    req = Request(ENDPOINT, data=body, headers={"User-Agent": "Mozilla/5.0",
        "Referer": "https://music.163.com/", "Accept": "application/json"})
    with urlopen(req, timeout=5) as response:
        data = response.read(262145)
    if len(data) > 262144:
        raise ValueError("oversized response")
    return json.loads(data)

def parse_response(data, song_id):
    if not isinstance(data, dict) or data.get("code") != 200:
        return None
    for row in data.get("data") or []:
        if str(row.get("id")) != song_id or row.get("code") != 200:
            continue
        if row.get("freeTrialInfo") is not None or row.get("freeTrialPrivilege", {}).get("resConsumable") is False:
            continue
        url = row.get("url")
        if not isinstance(url, str):
            continue
        parts = urlsplit(url)
        if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
            continue
        if not (parts.hostname.endswith(".music.126.net") or parts.hostname.endswith(".music.163.com")):
            continue
        return {"url": url, "resolved_source": "wy", "track_id": song_id,
                "provider": "netease-native", "expires_in": min(60, max(0, int(row.get("expi") or 0)))}
    return None

def resolve(song_id, request=native_request):
    if not re.fullmatch(r"[1-9][0-9]{0,18}", song_id):
        raise ValueError("invalid song ID")
    return parse_response(request(song_id), song_id)

def diagnose(song_id):
    data = native_request(song_id)
    row = next((r for r in data.get("data", []) if str(r.get("id")) == song_id), {})
    url = row.get("url")
    parts = urlsplit(url) if isinstance(url, str) else None
    return {"api_code": data.get("code"), "track_code": row.get("code"),
            "fee": row.get("fee"), "has_url": bool(url),
            "scheme": parts.scheme if parts else None,
            "host": parts.hostname if parts else None,
            "trial": row.get("freeTrialInfo") is not None,
            "bitrate": row.get("br"), "duration_ms": row.get("time"),
            "size": row.get("size")}

def probe(limit):
    db = catalog.connect()
    try:
        rows = db.execute("SELECT original,payload FROM variant WHERE platform='wy' AND kind='song' ORDER BY original LIMIT ?", (limit,)).fetchall()
    finally:
        db.close()
    good = 0
    for row in rows:
        start = time.monotonic()
        status = "unavailable"
        try:
            result = diagnose(row[0])
            if result["track_code"] == 200 and result["has_url"] and not result["trial"]:
                good += 1
            status = result
        except (OSError, ValueError, TypeError, AttributeError, URLError) as exc:
            status = type(exc).__name__
        print(json.dumps({"id": row[0], "title": json.loads(row[1]).get("title"),
            "status": status, "ms": round((time.monotonic()-start)*1000)}, ensure_ascii=False), flush=True)
    print(json.dumps({"tested":len(rows),"full_url_candidates":good}), flush=True)

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, default=10)
    args = parser.parse_args()
    probe(max(1, min(30, args.limit)))
