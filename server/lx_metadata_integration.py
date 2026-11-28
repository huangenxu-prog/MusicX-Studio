"""Read-only enriched metadata integration and guarded NetEase A/B diagnostic.

No service changes. Use the existing isolated LX worker, not the official
reference player's audio proxy. Native authorization is required before each
attempt; an explicit denial is terminal. Never print playback URLs.
"""
import argparse
import json
import re
import sqlite3
import time
from pathlib import Path
from collections import Counter

from .lx_catalog_metadata import PLATFORMS, to_anylisten, to_lx, quality_map
from .lx_metadata_collect import merge_fields, CACHE, CATALOG

INVENTORY = Path("/var/lib/musicxstudio/lx-private/inventory.db")
BUNDLE = Path("/opt/musicxstudio/lx/engine.js")
MAX_AGE = 7 * 86400

def read_only(path):
    return sqlite3.connect(Path(path).resolve().as_uri()+"?mode=ro",uri=True,timeout=5)

def enrich(platform, original, item, cache, now=None):
    if platform not in PLATFORMS:
        raise ValueError("invalid platform")
    row = cache.execute("SELECT fields,checked FROM metadata WHERE platform=? AND original=?",
                        (platform,str(original))).fetchone() if cache is not None else None
    data = dict(item)
    data["qualitys"] = quality_map(item)
    status = "miss"
    if row:
        age = (int(time.time()) if now is None else now) - row[1]
        if not 0 <= age <= MAX_AGE:
            status = "stale"
        else:
            value = json.loads(row[0])
            if not isinstance(value,dict):
                raise ValueError("invalid cached metadata")
            allowed = {"qualitys":quality_map(value)}
            if platform == "tx":
                for key in ("songId","strMediaMid"):
                    if value.get(key):
                        allowed[key] = value[key]
            data = merge_fields(data,allowed)
            status = "hit"
    lx = to_lx(to_anylisten(platform, original, data))
    # These identity aliases were present in Studio's existing input contract.
    lx["id"] = lx["musicId"] = str(original)
    return lx,status

def audit(catalog, cache):
    stats = {p:Counter() for p in PLATFORMS}
    for platform,original,payload in catalog.execute(
        "SELECT platform,original,payload FROM variant WHERE kind='song'"
    ):
        if platform not in stats:
            continue
        result,status = enrich(platform,original,json.loads(payload),cache)
        if result["songmid"] != str(original) or result["source"] != platform:
            raise ValueError("metadata identity changed")
        counter = stats[platform]
        counter["songs"] += 1
        counter["cache_"+status] += 1
        for key in ("types","songId","strMediaMid","hash"):
            if result.get(key):
                counter["with_"+key] += 1
    for platform,counts in stats.items():
        print(json.dumps({"platform":platform,**counts},ensure_ascii=False),flush=True)
    print("METADATA_INTEGRATION_AUDIT_OK",flush=True)

def self_test():
    with sqlite3.connect(":memory:") as c:
        c.execute("CREATE TABLE metadata(platform,original,fields,checked)")
        c.execute("INSERT INTO metadata VALUES(?,?,?,?)",("tx","x",json.dumps({
            "songId":42,"strMediaMid":"media","qualitys":{"128k":{"sizeStr":"100"}},
            "sourceID":"wrong","title":"wrong"}),100))
        base={"title":"Right","duration":215,"albumID":"album"}
        row,status=enrich("tx","x",base,c,now=101)
        assert status=="hit" and row["songId"]==42 and row["strMediaMid"]=="media"
        assert row["songmid"]=="x" and row["name"]=="Right" and row["interval"]=="03:35"
        assert row["types"]=={"128k":{"size":"100"}}
        row,status=enrich("tx","x",base,c,now=100+MAX_AGE+1)
        assert status=="stale" and "songId" not in row
        row,status=enrich("kg","x",base,c,now=101)
        assert status=="miss" and "hash" not in row and "songId" not in row
    with sqlite3.connect(":memory:") as catalog, sqlite3.connect(":memory:") as cache:
        catalog.execute("CREATE TABLE variant(platform,kind,original,payload)")
        cache.execute("CREATE TABLE metadata(platform,original,fields,checked)")
        for song in ("1","2","3"):
            catalog.execute("INSERT INTO variant VALUES('wy','song',?,?)",(song,json.dumps({"title":"Fixture","duration":120})))
            cache.execute("INSERT INTO metadata VALUES('wy',?,?,?)",(song,json.dumps({"qualitys":{"128k":{"sizeStr":"100"}}}),int(time.time())))
        calls=[]
        def check(song):
            calls.append(song)
            return "allowed" if song=="2" else "not_explicitly_public"
        chosen,stats=select_sample(catalog,cache,check)
        assert chosen[0]=="2" and calls==["1","2"]
        assert stats=={"not_explicitly_public":1,"allowed":1}
        calls.clear()
        chosen,stats=select_sample(catalog,cache,check,limit=1)
        assert chosen is None and calls==["1"]
        assert classify_native({"code":200,"data":[{"id":1,"code":200,"fee":1}]},"1")=="not_explicitly_public"
        assert classify_native({"code":200,"data":[{"id":1,"code":200,"fee":0,"freeTrialInfo":{}}]},"1")=="trial_or_denial"
        assert classify_native({"code":200,"data":[{"id":1,"code":200,"fee":0,"br":320000}]},"1")=="quality_not_confirmed"
    print("METADATA_INTEGRATION_SELF_TEST_OK",flush=True)

def classify_native(data, song):
    """Require the existing public standard-quality authorization gate."""
    from .playback import authorized_url
    if not isinstance(data,dict) or data.get("code") != 200:
        return "api_not_confirmed"
    rows = data.get("data") or []
    row = next((r for r in rows if isinstance(r,dict) and str(r.get("id"))==song),{})
    if row.get("code") != 200:
        return "track_not_confirmed"
    if row.get("fee") != 0:
        return "not_explicitly_public"
    privilege = row.get("freeTrialPrivilege") or {}
    if row.get("freeTrialInfo") is not None or privilege.get("resConsumable") is False:
        return "trial_or_denial"
    if row.get("br") != 128000:
        return "quality_not_confirmed"
    if not authorized_url(data,song):
        return "native_url_not_confirmed"
    return "allowed"

def native_status(song):
    from .playback_probe import native_request
    try:
        return classify_native(native_request(song),song)
    except (OSError,ValueError,TypeError,AttributeError,KeyError):
        return "native_check_error"

def native_gate(song):
    return native_status(song) == "allowed"

def select_sample(catalog, cache, check=native_status, limit=12):
    """Check distinct songs with complete metadata, never retry rejected IDs."""
    stats = Counter()
    seen = set()
    for song,payload in catalog.execute(
        "SELECT original,payload FROM variant WHERE platform='wy' AND kind='song' ORDER BY original"
    ):
        song = str(song)
        if song in seen or not re.fullmatch(r"[1-9][0-9]{0,18}",song):
            continue
        enriched,status = enrich("wy",song,json.loads(payload),cache)
        if status != "hit" or "128k" not in enriched["types"]:
            continue
        if len(seen) >= limit:
            break
        seen.add(song)
        reason = check(song)
        stats[reason] += 1
        if reason == "allowed":
            return (song,enriched),dict(stats)
    return None,dict(stats)

def compare(catalog, cache):
    from .lx_dispatch import bundled_sources, eligible_sources
    from .lx_live_probe import music_info
    from .lx_local_worker import resolve_one, logged_verify
    with read_only(INVENTORY) as inv:
        names = {fp:json.loads(raw)["name"] for fp,raw in inv.execute(
            "SELECT source.fingerprint,source.metadata FROM source JOIN script USING(fingerprint)")}
    names.update({fp:meta["name"] for fp,(meta,_) in bundled_sources(INVENTORY).items()})
    candidates = eligible_sources(INVENTORY,list(names),"wy")
    selected = []
    for label in ("HYWmusic","非常刀"):
        matches = [fp for fp in candidates if label.lower() in names[fp].lower()]
        if len(matches)!=1:
            raise ValueError("Expected one configured source for "+label)
        selected.append(matches[0])
    chosen,stats=select_sample(catalog,cache)
    print(json.dumps({"native_sample_checks":stats,"checked":sum(stats.values()),"limit":12},ensure_ascii=False),flush=True)
    if not chosen:
        print("NO_AUTHORIZED_METADATA_SAMPLE; no LX requests performed",flush=True)
        return
    song,enriched=chosen
    baseline=music_info(song,catalog_path=CATALOG)
    print(json.dumps({"sample":song,"native_public_gate":True,"baseline_fields":sorted(baseline),
                      "enriched_fields":sorted(enriched)},ensure_ascii=False),flush=True)
    for fp in selected:
        for mode,info in (("baseline",baseline),("enriched",enriched)):
            if not native_gate(song):
                print("NATIVE_AUTHORIZATION_LOST; remaining attempts stopped",flush=True)
                return
            start=time.monotonic()
            try:
                result=resolve_one(INVENTORY,BUNDLE,song,fp,timeout=16,info=info)
                status="head_verified" if result and logged_verify(result) else "candidate_unverified" if result else "no_candidate"
            except Exception as exc:
                status="error:"+type(exc).__name__
            print(json.dumps({"source":names[fp],"mode":mode,"status":status,
                              "ms":round((time.monotonic()-start)*1000)},ensure_ascii=False),flush=True)
    print("AUTHORIZED_METADATA_AB_COMPLETE",flush=True)

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--audit",action="store_true")
    parser.add_argument("--compare",action="store_true")
    args=parser.parse_args()
    if args.self_test:
        self_test()
    if args.audit or args.compare:
        with read_only(CATALOG) as catalog, read_only(CACHE) as cache:
            if args.audit:
                audit(catalog,cache)
            if args.compare:
                compare(catalog,cache)
    if not (args.self_test or args.audit or args.compare):
        parser.error("select an action")
