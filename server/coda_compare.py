"""Read-only comparison of the running playback API and isolated Coda pilot.
No audio transfers or signed URLs in reports. Only compare baseline-approved
tracks, so this measures overlap, not recovery of failed or denied requests.
"""
import argparse
import json
import re
import sqlite3
from collections import Counter
from contextlib import closing
from pathlib import Path
from time import monotonic
from urllib.error import HTTPError
from urllib.request import Request, build_opener, ProxyHandler
from .coda_engine import CodaEngine
from .coda_qq import NoRedirect
from .engine_contract import Result, Status, Track, valid_result

MAX_REPLY = 16384


def baseline(track, port, transport=None):
    url = f"http://127.0.0.1:{port}/api/v1/playback/{track.platform}/{track.source_id}?quality=128k"
    if transport is None:
        def transport(url):
            with build_opener(ProxyHandler({}), NoRedirect()).open(
                    Request(url, headers={"Accept": "application/json"}), timeout=22) as r:
                body = r.read(MAX_REPLY + 1)
                if len(body) > MAX_REPLY:
                    raise ValueError("oversized reply")
                return json.loads(body)
    try:
        data = transport(url)
        if data.get("track_id") != track.source_id or data.get("resolved_source") != track.platform:
            return Result(Status.ERROR)
        quality = data.get("quality")
        if track.platform == "wy" and quality is None and data.get("bitrate") == 128000:
            quality = "128k"
        result = Result(Status.OK, data.get("url"), quality, data.get("expires_in", 0))
        return result if quality == "128k" and valid_result(result) else Result(Status.ERROR)
    except HTTPError as e:
        return Result(Status.DENIED if e.code in (401, 403, 404) else Status.ERROR)
    except TimeoutError:
        return Result(Status.TIMEOUT)
    except (OSError, TypeError, ValueError, AttributeError):
        return Result(Status.ERROR)


def compare(tracks, current, coda):
    records = []
    for track in tracks:
        start = monotonic()
        first = current(track)
        ms_a = round((monotonic() - start) * 1000)
        # Existing HTTP 404 is ambiguous; never use it as an unlock trigger.
        status_b, ms_b = "skipped", None
        if first.status == Status.OK and valid_result(first) and first.quality == track.quality:
            start = monotonic()
            second = coda.resolve(track)
            status_b = second.status.value
            ms_b = round((monotonic() - start) * 1000)
        records.append(dict(platform=track.platform, source_id=track.source_id,
                            baseline=first.status.value, baseline_ms=ms_a,
                            coda=status_b, coda_ms=ms_b))
    return records


def catalog_tracks(db_path, limit):
    # Existing catalog is read-only; never mutate production data.
    with closing(sqlite3.connect(Path(db_path).resolve().as_uri() + "?mode=ro", uri=True)) as db:
        for platform, pattern in (("wy", r"[1-9][0-9]{0,18}"), ("tx", r"[A-Za-z0-9]{1,64}")):
            rows = db.execute("SELECT DISTINCT original FROM variant WHERE platform=? AND kind='song' ORDER BY original LIMIT ?",
                              (platform, limit * 3))
            count = 0
            for (source_id,) in rows:
                source_id = str(source_id)
                if not re.fullmatch(pattern, source_id):
                    continue
                yield Track(platform, source_id, quality="128k")
                count += 1
                if count >= limit:
                    break


def summarize(records):
    counts = {}
    for platform in ("wy", "tx"):
        rows = [r for r in records if r["platform"] == platform]
        tested = [r for r in rows if r["coda"] != "skipped"]
        counts[platform] = dict(samples=len(rows), baseline=dict(Counter(r["baseline"] for r in rows)),
                                coda_tested=len(tested), coda=dict(Counter(r["coda"] for r in tested)),
                                coda_overlap_ok=sum(r["coda"] == "ok" for r in tested),
                                coda_ms=[r["coda_ms"] for r in tested])
    return {"platforms": counts, "device_playback_verified": 0,
            "coverage": "baseline-approved overlap only"}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--catalog", required=True)
    p.add_argument("--port", type=int, default=8734)
    p.add_argument("--socket", default="/run/musicxstudio-coda/resolve.sock")
    p.add_argument("--limit", type=int, default=5)
    args = p.parse_args()
    if not 1 <= args.limit <= 30 or not 1 <= args.port <= 65535:
        p.error("invalid limit or port")
    if not Path(args.socket).is_socket():
        p.error("Coda socket not ready")
    engine = CodaEngine(path=args.socket, enabled=True, timeout=3)
    rows = compare(catalog_tracks(args.catalog, args.limit), lambda t: baseline(t, args.port), engine)
    for row in rows:
        print(json.dumps(row), flush=True)
    print("CODA_COMPARISON " + json.dumps(summarize(rows)), flush=True)


if __name__ == "__main__":
    main()
