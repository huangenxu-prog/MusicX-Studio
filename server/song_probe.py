"""Live native authorization probe for a named recording; no media retrieval."""
import json
from time import monotonic
from .providers import request, WY, wy_song
from .playback_probe import native_request
from .playback import authorized_url, verify_https

def probe(title, artist):
    data=request(WY+"search/get",s=title+" "+artist,type=1,limit=20)
    songs=[wy_song(x) for x in data.get("result",{}).get("songs",[])]
    matches=[x for x in songs if x["title"]==title and artist in x["artist"].split(" / ")]
    if not matches:
        return {"status":"no_exact_match"}
    item=next((x for x in matches if x.get("album")=="十一月的萧邦"),matches[0])
    start=monotonic()
    payload=native_request(item["sourceID"])
    row=next((r for r in payload.get("data",[]) if str(r.get("id"))==item["sourceID"]),{})
    result=authorized_url(payload,item["sourceID"])
    verified=False
    if result:
        try:
            verified=verify_https(result)
        except OSError:
            pass
    return {"title":item["title"],"artist":item["artist"],"album":item.get("album"),
            "id":item["sourceID"],"api_code":payload.get("code"),"track_code":row.get("code"),
            "fee":row.get("fee"),"authorized_url":bool(result),"audio_head_verified":verified,
            "ms":round((monotonic()-start)*1000),
            "status":"ok" if verified else "not_verified" if result else "not_authorized_or_unavailable"}

if __name__=="__main__":
    print(json.dumps(probe("夜曲","周杰伦"),ensure_ascii=False))
