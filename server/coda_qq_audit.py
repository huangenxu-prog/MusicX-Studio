"""Read-only QQ catalog eligibility audit. No vkey, CDN or playback calls."""
import argparse
import json
import random
import re
import sqlite3
from collections import Counter
from contextlib import closing
from pathlib import Path
from time import sleep
from urllib.error import HTTPError
from .coda_qq import _transport, RPC

PAY_FIELDS = ("pay_play", "pay_month", "price_track", "price_album")


def classify(detail, sid):
    if not isinstance(detail, dict) or detail.get("code") != 0:
        return "upstream_error"
    block = detail.get("songinfo")
    if not isinstance(block, dict) or block.get("code") != 0:
        return "upstream_error"
    data = block.get("data")
    track = data.get("track_info") if isinstance(data, dict) else None
    if not isinstance(track, dict) or track.get("mid") != sid:
        return "identity_mismatch"
    pay = track.get("pay")
    if not isinstance(pay, dict) or any(type(pay.get(k)) is not int for k in PAY_FIELDS):
        return "payment_metadata_missing"
    if pay["pay_play"] != 0:
        return "play_restricted"
    if any(pay[k] != 0 for k in PAY_FIELDS[1:]):
        return "payment_metadata_conflict"
    file = track.get("file")
    if not isinstance(file, dict):
        return "file_metadata_missing"
    media, size, seconds = file.get("media_mid"), file.get("size_128mp3"), track.get("interval")
    if (not isinstance(media, str) or not re.fullmatch(r"[A-Za-z0-9]{1,64}", media)
            or type(size) is not int or type(seconds) is not int
            or not 1 <= seconds <= 7200 or size <= 0
            or not 112000 <= size * 8 / seconds <= 144000):
        return "file_metadata_invalid"
    return "candidate"


def sample_ids(db_path, limit, seed):
    if not 1 <= limit <= 60:
        raise ValueError("limit must be 1..60")
    rng = random.Random(seed)
    reservoir = []
    seen = 0
    with closing(sqlite3.connect(Path(db_path).resolve().as_uri() + "?mode=ro", uri=True)) as db:
        for (sid,) in db.execute("SELECT DISTINCT original FROM variant WHERE platform='tx' AND kind='song' ORDER BY original"):
            if not isinstance(sid, str) or not re.fullmatch(r"[A-Za-z0-9]{1,64}", sid):
                continue
            seen += 1
            if len(reservoir) < limit:
                reservoir.append(sid)
            else:
                i = rng.randrange(seen)
                if i < limit:
                    reservoir[i] = sid
    return reservoir


def audit(ids, transport=_transport, pause=sleep):
    counts = Counter()
    candidates = []
    stopped = None
    failures = 0
    for sid in ids:
        try:
            result = transport("POST", RPC, {
                "comm": {"ct": 24, "cv": 0, "uin": "0"},
                "songinfo": {"module": "music.pf_song_detail_svr",
                             "method": "get_song_detail_yqq",
                             "param": {"song_mid": sid}}
            }, 3)
            label = classify(result, sid)
        except HTTPError as e:
            label = "http_" + str(e.code)
            if e.code in (401, 403, 429):
                stopped = label
        except (OSError, ValueError, TypeError, AttributeError):
            label = "transport_error"
        counts[label] += 1
        if label == "candidate":
            candidates.append(sid)
        if label == "upstream_error" or label == "transport_error" or label.startswith("http_"):
            failures += 1
        else:
            failures = 0
        if failures >= 3:
            stopped = stopped or "consecutive_errors"
        if stopped:
            break
        pause(0.35)
    return dict(requested=len(ids), checked=sum(counts.values()), reasons=dict(counts),
                candidates=candidates, stopped=stopped,
                scope="metadata only; not proof of playback entitlement")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--catalog", required=True)
    p.add_argument("--limit", type=int, default=60)
    p.add_argument("--seed", type=int, default=20261201)
    a = p.parse_args()
    if not 1 <= a.limit <= 60:
        p.error("limit must be 1..60")
    print("QQ_METADATA_AUDIT " + json.dumps(audit(sample_ids(a.catalog, a.limit, a.seed))), flush=True)


if __name__ == "__main__":
    main()
