"""Read-only audit of actual quality metadata returned by current search APIs.
Only call playback for catalog-advertised qualities; do not request media bytes.
"""
import json,time
from collections import Counter
from urllib.parse import urlencode,quote,urlsplit
from urllib.request import urlopen
from urllib.error import HTTPError
from server.lx_catalog_metadata import quality_map

BASE="http://127.0.0.1:8734"
PLATFORMS=("wy","tx","kg","kw")
KEYWORDS=("周杰伦","陈奕迅","轻音乐")
QUALITIES=("128k","320k","flac")

def get(path,params,timeout=25):
    with urlopen(BASE+path+"?"+urlencode(params),timeout=timeout) as r:
        return json.load(r)

def main():
    for p in PLATFORMS:
        candidates={}
        for keyword in KEYWORDS:
            try:
                rows=get("/api/v1/content",dict(operation="search",platform=p,keyword=keyword,page=1,limit=30),40)
                if not isinstance(rows,list):raise ValueError("unexpected search format")
                for item in rows:
                    if item.get("source")==p and item.get("sourceID"):
                        candidates[str(item["sourceID"])]=item
                print("LIVE_SEARCH",p,keyword,len(rows),flush=True)
            except (OSError,ValueError,TypeError) as exc:
                print("LIVE_SEARCH_ERROR",p,keyword,type(exc).__name__,flush=True)
        items=list(candidates.values())
        stats=Counter(q for row in items for q in quality_map(row))
        print("LIVE_QUALITY_METADATA",p,len(items),json.dumps(dict(stats)),flush=True)
        print("LIVE_IDENTITY",p,"songId",sum(bool(x.get("songId")) for x in items),"mediaMid",sum(bool(x.get("strMediaMid")) for x in items),"hash",sum(bool(x.get("hash")) for x in items),flush=True)
        items.sort(key=lambda x:-sum(q in quality_map(x) for q in QUALITIES[1:]))
        for item in items[:3]:
            original=str(item["sourceID"])
            advertised=quality_map(item)
            for q in QUALITIES:
                if q!="128k" and q not in advertised:continue
                params=dict(quality=q,title=item.get("title",""),artist=item.get("artist",""),album=item.get("album") or "",album_id=item.get("albumID") or "",duration=item.get("duration") or 0)
                if p=="tx":
                    params.update(song_number=item.get("songId") or 0,media_mid=item.get("strMediaMid") or "",album_mid=item.get("albumMid") or "")
                if p=="kg":params["track_hash"]=item.get("hash") or ""
                start=time.monotonic()
                actual=None
                try:
                    answer=get("/api/v1/playback/"+p+"/"+quote(original,safe=""),params)
                    actual=answer.get("quality")
                    url=urlsplit(answer.get("url",""))
                    ok=(answer.get("track_id")==original and answer.get("resolved_source")==p and url.scheme in ("http","https") and bool(url.hostname) and not url.username and not url.password)
                    status="exact_url" if ok and actual==q else "different_quality" if ok else "invalid_reply"
                except HTTPError as exc:status="http_"+str(exc.code)
                except (OSError,ValueError,TypeError):status="unavailable"
                print("LIVE_QUALITY_PROBE",p,original,q,actual,status,round((time.monotonic()-start)*1000),"ms",flush=True)
                time.sleep(.25)
    print("LIVE_QUALITY_AUDIT_DONE",flush=True)

if __name__=="__main__":main()
