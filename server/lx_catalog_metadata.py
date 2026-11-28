"""Read-only catalog audit and official Any Listen/LX metadata adapter.

No network access, no source execution, no audio URL requests, no database writes.
The field mapping follows Any Listen LX loader v0.1.7 (commit 1d88ccad).
"""
import argparse
import json
import math
import sqlite3
from collections import Counter
from pathlib import Path

PLATFORMS = ("wy", "tx", "kw", "kg")
QUALITY_KEYS = ("128k", "192k", "320k", "wav", "flac", "flac24bit", "dolby", "master")

def present(value):
    return value is not None and value != "" and value != {} and value != []

def first(item, *keys):
    for key in keys:
        if present(item.get(key)):
            return item[key]
    return None

def interval(value):
    try:
        seconds = float(value)
        if not math.isfinite(seconds) or seconds <= 0:
            return None
        seconds = int(seconds)
        return f"{seconds // 60:02d}:{seconds % 60:02d}"
    except (ValueError, TypeError, OverflowError):
        return None

def quality_map(item):
    source = first(item, "qualitys", "qualities", "types")
    if not isinstance(source, dict):
        return {}
    result = {}
    for quality, info in source.items():
        if quality not in QUALITY_KEYS or not isinstance(info, dict):
            continue
        row = dict(info)
        if "size" in row and "sizeStr" not in row:
            row["sizeStr"] = row.pop("size")
        result[quality] = row
    return result

def to_anylisten(platform, original, item):
    if platform not in PLATFORMS or not present(original) or not isinstance(item, dict):
        raise ValueError("invalid catalog song")
    original = str(original)
    meta = {
        "source": platform, "musicId": original,
        "albumName": str(first(item, "album", "albumName") or ""),
        "createTime": 0, "updateTime": 0, "posTime": 0,
        "qualitys": quality_map(item),
    }
    album_id = first(item, "albumID", "albumId")
    if present(album_id):
        meta["albumId"] = album_id
    if platform == "kg":
        # audio_id is not the Kugou content hash.
        actual_hash = first(item, "hash", "fileHash")
        if present(actual_hash):
            meta["hash"] = actual_hash
    elif platform == "tx":
        for key, aliases in {
            "strMediaMid": ("strMediaMid", "mediaMid", "media_mid"),
            "albumMid": ("albumMid", "albummid", "albumID", "albumId"),
            "songId": ("songId", "songid", "song_id"),
        }.items():
            value = first(item, *aliases)
            if present(value):
                meta[key] = value
    return {
        "id": platform + ":" + original,
        "name": str(first(item, "title", "name") or ""),
        "singer": str(first(item, "artist", "singer") or ""),
        "interval": interval(item.get("duration")),
        "isLocal": False,
        "meta": meta,
    }

def to_lx(music):
    meta = music["meta"]
    result = {
        "name": music["name"], "singer": music["singer"],
        "source": meta["source"], "songmid": meta["musicId"],
        "interval": music["interval"], "albumName": meta["albumName"],
        "typeUrl": {}, "types": {},
    }
    if "albumId" in meta:
        result["albumId"] = meta["albumId"]
    for quality, info in meta["qualitys"].items():
        row = dict(info)
        value = row.pop("sizeStr", None)
        if value is not None:
            row["size"] = value
        result["types"][quality] = row
    for key in ("hash", "strMediaMid", "albumMid", "songId"):
        if key in meta:
            result[key] = meta[key]
    return result

def audit(database):
    stats = {p: Counter() for p in PLATFORMS}
    fields = ("name", "singer", "interval", "albumName", "albumId", "types")
    with sqlite3.connect(Path(database).resolve().as_uri() + "?mode=ro", uri=True) as db:
        for platform, original, payload in db.execute(
            "SELECT platform, original, payload FROM variant WHERE kind='song'"
        ):
            if platform not in stats:
                continue
            counter = stats[platform]
            counter["songs"] += 1
            try:
                row = to_lx(to_anylisten(platform, original, json.loads(payload)))
            except (ValueError, TypeError, KeyError):
                counter["invalid"] += 1
                continue
            expected = fields + (("hash",) if platform == "kg" else
                                 ("strMediaMid", "albumMid", "songId") if platform == "tx" else ())
            for key in expected:
                if not present(row.get(key)):
                    counter["missing_" + key] += 1
    return {p: dict(c) for p, c in stats.items()}

def self_test():
    wy = to_lx(to_anylisten("wy", "123", {
        "title":"Fixture", "artist":"Artist", "duration":215.9, "albumID":"9",
        "qualitys":{"128k":{"sizeStr":"3 MB","hash":"x"}}
    }))
    assert wy["songmid"] == "123" and wy["interval"] == "03:35"
    assert wy["types"] == {"128k":{"hash":"x","size":"3 MB"}}
    assert wy["albumId"] == "9" and wy["typeUrl"] == {}
    kg = to_lx(to_anylisten("kg","123",{"title":"Fixture"}))
    assert "hash" not in kg and kg["songmid"] == "123"
    kg = to_lx(to_anylisten("kg","123",{"hash":"real-hash","duration":0}))
    assert kg["hash"] == "real-hash" and kg["interval"] is None
    tx = to_lx(to_anylisten("tx","mid",{"albumID":"album-mid","songId":42,"mediaMid":"media"}))
    assert tx["songmid"] == "mid" and tx["songId"] == 42
    assert tx["strMediaMid"] == "media" and tx["albumMid"] == "album-mid"
    assert "songId" not in to_lx(to_anylisten("tx","mid",{}))
    assert interval("nan") is None and interval(-5) is None
    assert interval(3600) == "60:00"
    print("METADATA_ADAPTER_SELF_TEST_OK")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", default="/var/lib/musicxstudio/studio.db")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    else:
        print(json.dumps(audit(args.db), ensure_ascii=False, indent=2))
