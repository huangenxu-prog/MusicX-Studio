"""Collect explicit track metadata from the existing catalog feeds into an isolated cache.

No playback endpoint, audio request, account credential, or production database write.
Quality entries describe upstream metadata, not playback entitlement.
"""
import argparse
import json
import os
import sqlite3
import stat
import time
from pathlib import Path
from . import providers

CACHE = Path("/var/lib/musicxstudio-reference-anylisten/studio-track-metadata.db")
CATALOG = Path("/var/lib/musicxstudio/studio.db")
PLATFORMS = ("wy", "tx", "kw", "kg")
KEYS = ("128k", "192k", "320k", "flac", "flac24bit")

def positive(value):
    if isinstance(value, bool):
        return None
    try:
        n = int(value)
        return n if n > 0 else None
    except (ValueError, TypeError, OverflowError):
        return None

def scalar(value):
    return value if isinstance(value, (str, int)) and not isinstance(value, bool) and str(value).strip() else None

def pick(row, *keys):
    return next((row[k] for k in keys if scalar(row.get(k)) is not None), None)

def size_quality(result, quality, size, **extra):
    size = positive(size)
    if quality not in KEYS or not size:
        return
    result[quality] = {"sizeStr": str(size), **{k:v for k,v in extra.items() if scalar(v) is not None}}

def wy_fields(row):
    result = {}
    for key in ("l", "m", "h", "sq", "hr", "lMusic", "mMusic", "hMusic", "bMusic"):
        data = row.get(key)
        if not isinstance(data, dict):
            continue
        bitrate = positive(data.get("br")) or positive(data.get("bitrate"))
        # Only label a compressed tier when the bitrate confirms it.
        quality = {128000:"128k", 192000:"192k", 320000:"320k"}.get(bitrate)
        if key == "sq":
            quality = "flac"
        elif key == "hr":
            quality = "flac24bit"
        if quality:
            size_quality(result, quality, data.get("size"))
    return {"qualitys":result} if result else {}

def qq_fields(row):
    result = {}
    file = row.get("file")
    if not isinstance(file, dict):
        file = {}
    song_id = pick(row, "songid", "songId", "id")
    media = pick(file, "media_mid", "mediaMid") or pick(row, "strMediaMid", "media_mid", "mediaMid")
    if positive(song_id):
        result["songId"] = positive(song_id)
    if isinstance(media, str) and media.strip():
        result["strMediaMid"] = media
    q = {}
    for quality, modern, old in (
        ("128k","size_128mp3","size128"),
        ("320k","size_320mp3","size320"),
        ("flac","size_flac","sizeflac"),
    ):
        size_quality(q,quality,file.get(modern) or row.get(old))
    if q:
        result["qualitys"] = q
    return result

def kw_fields(row):
    # Kuwo format labels vary by endpoint. Do not guess a bitrate from MP3H,
    # MP3, AL or other ambiguous capability labels.
    formats = row.get("formats") or row.get("format")
    if not isinstance(formats, str):
        return {}
    import re
    tokens = set(re.split(r"[^A-Z0-9]+", formats.upper()))
    q = {}
    for token, quality in (("MP3128","128k"),("MP3192","192k"),("MP3320","320k"),("FLAC","flac")):
        if token in tokens:
            q[quality] = {"sizeStr":None}
    return {"qualitys":q} if q else {}

def kg_fields(row):
    q = {}
    if positive(row.get("bitrate")) in (128, 128000):
        size_quality(q,"128k",row.get("filesize"),hash=row.get("hash"))
    size_quality(q,"320k",row.get("320filesize"),hash=row.get("320hash"))
    # sq can mean different lossless encodings; do not infer FLAC from sq alone.
    return {"qualitys":q} if q else {}

def extract(platform, row):
    if not isinstance(row, dict):
        return None, {}
    identity_keys = {
        "wy":("id",), "tx":("songmid","mid"),
        "kw":("id",), "kg":("audio_id",),
    }
    identity = pick(row,*identity_keys[platform])
    parser = {"wy":wy_fields,"tx":qq_fields,"kw":kw_fields,"kg":kg_fields}[platform]
    return str(identity) if identity is not None else None, parser(row)

def chart_rows(platform, feed):
    rid = providers.CHARTS[platform][feed]
    if platform == "wy":
        return providers.request(providers.WY+"playlist/detail",id=rid)["result"]["tracks"][:100]
    if platform == "tx":
        data = providers.request("https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg",topid=rid,format="json")
        return [r["data"] for r in data["songlist"][:100]]
    if platform == "kw":
        data = providers.request("https://kbangserver.kuwo.cn/ksong.s", **{
            "from":"pc","fmt":"json","pn":0,"rn":100,"type":"bang","data":"content","id":rid,"show_copyright_off":0})
        return data["musiclist"][:100]
    return providers.request(providers.KG+"rank/song",rankid=rid,page=1,pagesize=30)["data"]["info"]

def qq_playlist_rows():
    playlists = providers.collect("tx","playlists")
    if not playlists:
        return []
    return providers.qq_catalog("music.srfDissInfo.aiDissInfo","uniform_get_Dissinfo",{
        "disstid":int(playlists[0]["sourceID"]),"song_begin":0,"song_num":50})["songlist"][:50]

def merge_fields(old, new):
    merged = dict(old)
    for key, value in new.items():
        if key == "qualitys":
            qualities = dict(merged.get(key,{}))
            for quality, fields in value.items():
                previous = qualities.get(quality,{})
                qualities[quality] = {**previous, **{k:v for k,v in fields.items() if v is not None}}
                if not qualities[quality]:
                    qualities[quality] = {"sizeStr":None}
            merged[key] = qualities
        else:
            merged[key] = value
    return merged

def open_cache():
    os.umask(0o077)
    info = CACHE.parent.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_mode & 0o077:
        raise PermissionError("reference directory not private")
    fd = os.open(CACHE,os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_mode & 0o077 or st.st_uid != os.geteuid():
            raise PermissionError("reference cache not private or wrong owner")
    finally:
        os.close(fd)
    db = sqlite3.connect(CACHE,timeout=5)
    db.execute("CREATE TABLE IF NOT EXISTS metadata(platform TEXT, original TEXT, fields TEXT NOT NULL, checked INTEGER NOT NULL, PRIMARY KEY(platform,original))")
    return db

def collect():
    with sqlite3.connect(CATALOG.as_uri()+"?mode=ro",uri=True) as prod:
        ids = {p:{str(r[0]) for r in prod.execute("SELECT original FROM variant WHERE platform=? AND kind='song'",(p,))} for p in PLATFORMS}
    all_fields = {}
    for platform in PLATFORMS:
        feeds = [(feed,lambda p=platform,f=feed:chart_rows(p,f)) for feed in ("new","hot")]
        if platform == "tx":
            feeds.append(("playlist",qq_playlist_rows))
        for feed, load in feeds:
            try:
                rows = load()
                count = 0
                matched = 0
                for row in rows:
                    identity, fields = extract(platform,row)
                    if identity not in ids[platform]:
                        continue
                    matched += 1
                    if not fields:
                        continue
                    key = (platform,identity)
                    all_fields[key] = merge_fields(all_fields.get(key,{}),fields)
                    count += 1
                print(json.dumps({"platform":platform,"feed":feed,"rows":len(rows),"catalog_match":matched,"metadata_rows":count}),flush=True)
            except (OSError,ValueError,TypeError,KeyError,AttributeError) as exc:
                print(json.dumps({"platform":platform,"feed":feed,"error":type(exc).__name__}),flush=True)
            time.sleep(0.3)
    db = open_cache()
    try:
        with db:
            for (platform, identity), fields in all_fields.items():
                db.execute("INSERT OR REPLACE INTO metadata VALUES(?,?,?,?)",(platform,identity,json.dumps(fields,ensure_ascii=False),int(time.time())))
        for p in PLATFORMS:
            rows = [fields for (platform,_),fields in all_fields.items() if platform==p]
            print(json.dumps({"platform":p,"catalog_songs":len(ids[p]),"matched_with_metadata":len(rows),
                              "with_qualitys":sum(bool(r.get("qualitys")) for r in rows),
                              "with_songId":sum(bool(r.get("songId")) for r in rows),
                              "with_strMediaMid":sum(bool(r.get("strMediaMid")) for r in rows)}),flush=True)
        print("ISOLATED_METADATA_CACHE_READY",flush=True)
    finally:
        db.close()

def self_test():
    assert wy_fields({"l":{"br":128000,"size":100},"h":{"bitrate":320000,"size":500},"sq":{"size":900}})=={"qualitys":{"128k":{"sizeStr":"100"},"320k":{"sizeStr":"500"},"flac":{"sizeStr":"900"}}}
    assert not wy_fields({"h":{"br":96000,"size":10}})
    assert qq_fields({"songid":42,"strMediaMid":"m","size128":100})=={"songId":42,"strMediaMid":"m","qualitys":{"128k":{"sizeStr":"100"}}}
    assert qq_fields({"id":43,"file":{"media_mid":"mm","size_320mp3":300}})["strMediaMid"]=="mm"
    assert not qq_fields({"songmid":"not-numeric","sizeflac":0})
    assert not kw_fields({"formats":"MP3H|AL"})
    assert kw_fields({"formats":"MP3128|FLAC"})=={"qualitys":{"128k":{"sizeStr":None},"flac":{"sizeStr":None}}}
    assert kg_fields({"bitrate":128,"filesize":100,"hash":"a","320filesize":300,"320hash":"b","sqfilesize":500})=={"qualitys":{"128k":{"sizeStr":"100","hash":"a"},"320k":{"sizeStr":"300","hash":"b"}}}
    assert not kg_fields({"filesize":100})
    assert extract("tx",{"songmid":"real","songid":42})==("real",{"songId":42})
    assert merge_fields({"qualitys":{"128k":{"sizeStr":"100"}}},{"qualitys":{"128k":{"sizeStr":None},"flac":{"sizeStr":None}}})["qualitys"]=={"128k":{"sizeStr":"100"},"flac":{"sizeStr":None}}
    print("METADATA_COLLECT_SELF_TEST_OK")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--collect",action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    if args.collect:
        collect()
    if not args.self_test and not args.collect:
        parser.error("select --self-test or --collect")
