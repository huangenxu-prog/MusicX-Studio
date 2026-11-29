"""Thin client and normalization for official metadata; no provider URLs or audio."""
import json
import os
import socket
import re

SOCKET = "/run/musicxstudio-metadata/query.sock"
PLATFORMS = ("wy", "tx", "kg", "kw")
MAX_BYTES = 16_000_000
MAX_TRACKS = 10000

def request(action, source, **params):
    if source not in PLATFORMS:
        raise ValueError("unsupported platform")
    payload = json.dumps(dict(action=action, source=source, **params), ensure_ascii=False).encode()+b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(40)
        conn.connect(os.environ.get("STUDIO_METADATA_SOCKET", SOCKET))
        conn.sendall(payload)
        with conn.makefile("rb") as stream:
            raw = stream.readline(MAX_BYTES+2)
    if not raw.endswith(b"\n") or len(raw)>MAX_BYTES+1:
        raise ValueError("incomplete metadata response")
    result=json.loads(raw)
    if result.get("ok") is not True or "result" not in result:
        raise ValueError("official metadata unavailable")
    return result["result"]

def duration(value):
    if isinstance(value,str) and re.fullmatch(r"\d+:\d{2}",value):
        a,b=map(int,value.split(":"))
        if b<60:return a*60+b
    if not isinstance(value,bool) and isinstance(value,(int,float)) and 0<=value<=86400:return value
    return None

def artwork(value):
    if isinstance(value,str) and value.startswith(("https://","http://")):
        return value

def song(source,row):
    meta=row["meta"]
    if row.get("isLocal") is not False or meta.get("source")!=source or not meta.get("musicId") or not row.get("name"):
        raise ValueError("invalid official song identity")
    rid=str(meta["musicId"])
    if not isinstance(row["name"],str) or not row["name"].strip():raise ValueError("invalid song title")
    def string(value):return value if isinstance(value,str) else ""
    out=dict(source=source,sourceID=rid,kind="song",title=row["name"],artist=string(row.get("singer")),
             album=string(meta.get("albumName")),duration=duration(row.get("interval")),lyricID=rid)
    # Match the Swift Codable contract: songId is Int?, while IDs/hash/mids are String?.
    raw_id=meta.get("songId")
    if not isinstance(raw_id,bool) and isinstance(raw_id,(str,int)):
        try:
            song_id=int(raw_id)
            if 0<song_id<=9223372036854775807:out["songId"]=song_id
        except ValueError:pass
    for key in ("strMediaMid","albumMid","hash"):
        value=meta.get(key)
        if isinstance(value,str) and value:out[key]=value
    for key in ("albumAudioId","qualitys"):
        if meta.get(key) is not None:out[key]=meta[key]
    if meta.get("albumId") is not None:out["albumID"]=str(meta["albumId"])
    if artwork(meta.get("picUrl")):out["artworkURL"]=meta["picUrl"]
    return out

def list_rows(data):
    rows=data.get("list") if isinstance(data,dict) else data
    if not isinstance(rows,list):raise ValueError("invalid official list")
    return rows

def search(source, keyword, page=1, limit=50):
    rows=list_rows(request("musicSearch",source,name=keyword,page=page,limit=limit))
    out=[]
    for row in rows:
        try: out.append(song(source,row))
        except (ValueError,KeyError,TypeError,AttributeError): continue
        if len(out)>=limit:break
    return out

def playlist_search(source, keyword, limit=50):
    rows=list_rows(request("songlistSearch",source,keyword=keyword,page=1,limit=limit))
    out=[]
    for r in rows[:limit]:
        if not r.get("id") or not isinstance(r.get("name"),str) or not r["name"].strip():continue
        count=r.get("total")
        try: count=int(count) if not isinstance(count,bool) and isinstance(count,(str,int)) else None
        except ValueError: count=None
        if count is not None and count<0:count=None
        out.append(dict(source=source,sourceID=str(r["id"]),name=r["name"],
            artworkURL=artwork(r.get("img")),trackCount=count,
            creator=r.get("author") if isinstance(r.get("author"),str) else None,
            description=r.get("desc") if isinstance(r.get("desc"),str) else None))
    return out

def collection(source, action, identity, date=""):
    output=[]; signatures=set(); total=None
    for page in range(1,101):
        params=dict(id=identity,page=page,limit=100)
        if action=="topSongsDetail":params["date"]=date
        result=request(action,source,**params)
        rows=list_rows(result)
        reported=result.get("total")
        if not isinstance(reported,int) or reported<0 or reported>MAX_TRACKS:
            raise ValueError("unverified collection size")
        if total is not None and total!=reported:raise ValueError("collection changed")
        total=reported
        converted=[song(source,r) for r in rows]
        sig=tuple(r["sourceID"] for r in converted)
        if sig in signatures or (not rows and len(output)<total):raise ValueError("incomplete collection")
        signatures.add(sig);output.extend(converted)
        if len(output)==total:return output
        if len(output)>total:raise ValueError("collection count mismatch")
    raise ValueError("collection pagination limit")

def full_playlist(source, identity):
    return collection(source,"songlistDetail",identity)

def chart_list(source):
    return list_rows(request("topSongs",source))

def chart_detail(source, identity, limit=50):
    dates=list_rows(request("topSongsDate",source,id=identity))
    date=str(dates[0].get("id") or "") if dates else ""
    result=request("topSongsDetail",source,id=identity,date=date,page=1,limit=limit)
    return [song(source,r) for r in list_rows(result)][:limit]

def smoke():
    from concurrent.futures import ThreadPoolExecutor
    def probe(source):
        tracks=search(source,"hello",1,10)
        lists=playlist_search(source,"流行",10)
        assert tracks and lists
        songs=full_playlist(source,lists[0]["sourceID"])
        charts=chart_list(source)
        assert songs and charts
        ranked=chart_detail(source,str(charts[0]["id"]),10)
        assert ranked
        print("OFFICIAL_ADAPTER_OK",source,len(tracks),len(lists),len(songs),len(charts),len(ranked),flush=True)
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(probe,PLATFORMS))

if __name__=="__main__":
    smoke()
