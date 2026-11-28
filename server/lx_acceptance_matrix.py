"""Acceptance of configured LX sources. Reuses the existing isolated resolver.

Read-only inventory/catalogue. No duplicate provider manifest, no modified
scripts, no media GET, no signed URLs in logs. Source/platform preferences
are the same as the mobile configuration. HEAD is not device playback.
"""
import argparse
import hashlib
import json
import re
import sqlite3
from collections import Counter
from pathlib import Path
from contextlib import closing

from .lx_dispatch import bundled_sources
from .lx_live_probe import resolve_script, check_candidate
from .lx_metadata_integration import enrich
from .lx_metadata_collect import CACHE, CATALOG
from .playback import authorized_url
from .playback_probe import native_request

INVENTORY=Path("/var/lib/musicxstudio/lx-private/inventory.db")
PLATFORMS=("wy","tx","kw","kg")

def read_only(path):
    return sqlite3.connect(Path(path).resolve().as_uri()+"?mode=ro",uri=True,timeout=5)

def sources():
    with closing(read_only(INVENTORY)) as db:
        rows={fp:(json.loads(meta),body) for fp,meta,body in db.execute(
            "SELECT source.fingerprint,source.metadata,script.body FROM source JOIN script USING(fingerprint)")}
    rows.update(bundled_sources(INVENTORY))
    result=[]
    for fp,(meta,body) in rows.items():
        enabled=[p for p in PLATFORMS if p in meta.get("requested_platforms",[])]
        if not enabled or meta.get("requested_enabled",True) is False:
            continue
        if hashlib.sha256(body).hexdigest()!=fp:
            raise ValueError("Configured script hash mismatch")
        result.append((dict(meta,fingerprint=fp),body,enabled))
    return result

def select_sample(catalog,cache,platform,requested=None,title=None,artist=None):
    rows=catalog.execute("SELECT original,payload FROM variant WHERE platform=? AND kind='song' ORDER BY original",(platform,))
    candidates=[]
    for original,payload in rows:
        original=str(original)
        if requested is not None and original!=requested:
            continue
        item=json.loads(payload)
        if title and str(item.get("title") or "").strip()!=title:
            continue
        if artist and artist not in str(item.get("artist") or ""):
            continue
        info,hit=enrich(platform,original,item,cache)
        if platform=="tx" and not (info.get("songId") and info.get("strMediaMid")):
            continue
        if platform=="kg" and not info.get("hash"):
            continue
        if not info.get("name") or not info.get("singer"):
            continue
        # Retain the existing source identity; never search for a substitute
        # version or retry an explicitly denied track through another source.
        candidates.append((original,info,item))
    if requested is not None:
        candidates=[x for x in candidates if x[0]==requested]
    if platform=="wy":
        candidates.sort(key=lambda x:(x[0]!="3460493895","128k" not in x[1]["types"],x[0]))
        for original,info,item in candidates[:20]:
            if not re.fullmatch(r"[1-9][0-9]{0,18}",original):
                continue
            try:
                data=native_request(original)
                # The freeTrialPrivilege object describes trial eligibility, not
                # whether an already returned full standard-quality URL is usable.
                # Keep the existing native full-track authorization and reject
                # trial-only results, explicit denial reasons and higher bitrates.
                row=next((r for r in data.get("data",[]) if str(r.get("id"))==original),{})
                if (authorized_url(data,original) and row.get("br")==128000
                        and not (row.get("freeTrialPrivilege") or {}).get("cannotListenReason")):
                    return original,info
            except (OSError,ValueError,TypeError,AttributeError):
                continue
        return None
    # Use one fixed catalogue sample per platform, preferring complete metadata.
    # The source's original access checks remain intact; never override a denial.
    candidates.sort(key=lambda x:("128k" not in x[1]["types"],x[0]))
    return (candidates[0][0],candidates[0][1]) if candidates else None

def run(platforms, ids, source_filters=(), wy_title=None, wy_artist=None):
    configured=sources()
    totals=Counter()
    with closing(read_only(CATALOG)) as catalog, closing(read_only(CACHE)) as cache:
        for platform in platforms:
            group=[(meta,body) for meta,body,enabled in configured if platform in enabled
                   and (not source_filters or any(meta["name"].startswith(prefix) for prefix in source_filters))]
            sample=select_sample(catalog,cache,platform,ids.get(platform),
                                 title=wy_title if platform=="wy" else None,
                                 artist=wy_artist if platform=="wy" else None)
            print(json.dumps({"platform":platform,"enabled_sources":len(group),
                              "sample":sample[0] if sample else None,
                              "title":sample[1].get("name") if sample else None,
                              "artist":sample[1].get("singer") if sample else None},ensure_ascii=False),flush=True)
            for meta,body in group:
                if not sample:
                    result={"status":"no_test_sample"}
                else:
                    _,info=sample
                    result=resolve_script(body,meta,info,platform)
                    if result.get("status")=="candidate":
                        result["status"]="head_verified" if check_candidate(result) else ("http_head_verified" if result.get("head_checks",{}).get("http_verified") else "candidate_unverified")
                status=result.get("status","error")
                totals[status]+=1
                # Do not expose URLs, tokens, script contents or upstream bodies.
                print(json.dumps({"source":meta["name"],"platform":platform,"status":status,
                                  "failure":result.get("failure"),"scheme":result.get("scheme"),"ms":result.get("ms"),
                                  "head":result.get("head_checks",{}),"broker":result.get("broker_statuses",{}),
                                  "request_failures":result.get("request_failures",[])},ensure_ascii=False),flush=True)
    print("ACCEPTANCE_SUMMARY "+json.dumps({"sources":len(configured),"enabled_pairs":sum(totals.values()),
        "statuses":dict(totals),"device_playback_verified":0},ensure_ascii=False),flush=True)

def self_test():
    with sqlite3.connect(":memory:") as cat, sqlite3.connect(":memory:") as cache:
        cat.execute("CREATE TABLE variant(platform,kind,original,payload)")
        cache.execute("CREATE TABLE metadata(platform,original,fields,checked)")
        cat.execute("INSERT INTO variant VALUES('tx','song','a',?)",(json.dumps(
            {"title":"test","artist":"artist","songId":42,"strMediaMid":"mid"}),))
        assert select_sample(cat,cache,"tx")[0]=="a"
        assert select_sample(cat,cache,"tx","a")[0]=="a"
        assert select_sample(cat,cache,"tx","not-present") is None
        assert select_sample(cat,cache,"tx",title="test",artist="artist")[0]=="a"
        assert select_sample(cat,cache,"tx",title="other") is None
    print("ACCEPTANCE_SELF_TEST_OK")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--platform",choices=PLATFORMS,action="append")
    parser.add_argument("--source",action="append",default=[],help="Retest only named source prefixes")
    parser.add_argument("--wy")
    parser.add_argument("--wy-title",help="Exact NetEase catalog title")
    parser.add_argument("--wy-artist",help="NetEase catalog artist filter")
    parser.add_argument("--tx")
    parser.add_argument("--kw")
    parser.add_argument("--kg")
    parser.add_argument("--self-test",action="store_true")
    args=parser.parse_args()
    if args.self_test:
        self_test()
    else:
        run(tuple(dict.fromkeys(args.platform or PLATFORMS)),{p:getattr(args,p) for p in PLATFORMS},args.source,args.wy_title,args.wy_artist)
