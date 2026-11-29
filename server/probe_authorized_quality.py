"""Read-only quality audit through the existing production playback API.
No audio download, credential changes, entitlement override or playback configuration changes.
Only test higher qualities advertised by the original catalog row.
"""
import json
import os
import sqlite3
import time
from pathlib import Path
from urllib.parse import urlencode, quote, urlsplit
from urllib.request import urlopen
from urllib.error import HTTPError
from collections import Counter
from server.lx_catalog_metadata import quality_map

PLATFORMS = ("wy", "tx", "kg", "kw")
QUALITIES = ("128k", "320k", "flac")
BASE = "http://127.0.0.1:8734"

def audit():
    dbpath = Path(os.environ.get("STUDIO_DB", "/var/lib/musicxstudio/studio.db"))
    with sqlite3.connect(dbpath.resolve().as_uri() + "?mode=ro", uri=True) as db:
        for platform in PLATFORMS:
            candidates = []
            for original, raw in db.execute("SELECT original,payload FROM variant WHERE kind='song' AND platform=? ORDER BY original", (platform,)):
                item = json.loads(raw)
                if not item.get("title") or not item.get("artist"):
                    continue
                if platform == "kg" and not item.get("hash"):
                    continue
                if platform == "tx" and not (item.get("songId") and item.get("strMediaMid")):
                    continue
                candidates.append((str(original), item, quality_map(item)))
            candidates.sort(key=lambda row: (-sum(q in row[2] for q in QUALITIES[1:]), row[0]))
            print("QUALITY_CATALOG", platform, len(candidates), {q: sum(q in row[2] for row in candidates) for q in QUALITIES}, flush=True)
            stats = Counter()
            for original, item, advertised in candidates[:3]:
                for quality in QUALITIES:
                    if quality != "128k" and quality not in advertised:
                        stats[(quality, "not_advertised")] += 1
                        continue
                    params = dict(quality=quality, title=item["title"], artist=item["artist"])
                    start = time.monotonic()
                    actual = None
                    try:
                        endpoint = BASE + "/api/v1/playback/" + platform + "/" + quote(original, safe="") + "?" + urlencode(params)
                        with urlopen(endpoint, timeout=22) as response:
                            answer = json.load(response)
                        actual = answer.get("quality")
                        url = urlsplit(answer.get("url", ""))
                        valid = (answer.get("track_id") == original and answer.get("resolved_source") == platform
                                 and url.scheme in ("http", "https") and bool(url.hostname)
                                 and not url.username and not url.password)
                        status = "exact_url" if valid and actual == quality else "different_quality" if valid else "invalid_reply"
                    except HTTPError as exc:
                        status = "http_" + str(exc.code)
                        # No alternative provider or entitlement override on rejection.
                    except (OSError, ValueError, TypeError):
                        status = "unavailable"
                    stats[(quality, status)] += 1
                    print("QUALITY_PROBE", platform, original, quality, actual, status, round((time.monotonic()-start)*1000), "ms", flush=True)
                    time.sleep(.25)
            print("QUALITY_SUMMARY", platform, json.dumps({q+":"+s:n for (q,s),n in stats.items()}), flush=True)
    print("QUALITY_AUDIT_DONE", flush=True)

if __name__ == "__main__":
    audit()
