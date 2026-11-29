"""Studio content gateway: metadata only. Playback is a separate service.
All requests have fixed upstream hosts and bounded, source-specific adapters.
A collection is cached only after its complete membership has been obtained.
"""
import json
import os
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from . import catalog as cat, providers as p, official_metadata as official

PLATFORMS = ("wy", "tx", "kg", "kw")
MAX_TRACKS = 10000
POOL = ThreadPoolExecutor(max_workers=4, thread_name_prefix="studio-catalog")
LOCK = threading.Lock()
FLIGHTS = {}
ADMISSION = threading.BoundedSemaphore(6)

def json_request(url, params, referer=None):
    headers = {"User-Agent":"Mozilla/5.0", "Accept":"application/json"}
    if referer: headers["Referer"] = referer
    with urlopen(Request(url+"?"+urlencode(params), headers=headers),timeout=8) as response:
        data=response.read(8_000_001)
    if len(data)>8_000_000: raise ValueError("metadata response too large")
    return json.loads(data)

def qq_song(row):
    album=row.get("album") or {}
    mid=album.get("mid") or row.get("albummid")
    identity=row.get("mid") or row.get("songmid")
    return p.entity("tx","song",identity,row.get("title") or row.get("name") or row.get("songname"),
        p.names(row.get("singer") or []),
        f"https://y.gtimg.cn/music/photo_new/T002R300x300M000{mid}.jpg" if mid else None,
        album=album.get("name") or row.get("albumname"),albumID=mid,
        pictureID=mid,lyricID=str(identity),duration=row.get("interval"),
        **p.song_metadata("tx",row))

def kw_song(row):
    rid=str(row.get("id") or row.get("rid") or row.get("musicrid") or "")
    rid=rid.removeprefix("MUSIC_")
    return p.entity("kw","song",rid,row.get("name") or row.get("SONGNAME"),
        row.get("artist") or row.get("ARTIST"),row.get("albumpic"),
        album=row.get("album") or row.get("ALBUM"),albumID=str(row.get("albumid") or ""),
        duration=int(row.get("duration") or row.get("song_duration") or 0),
        lyricID=rid,**p.song_metadata("kw",row))

def kg_song(row):
    h=row.get("hash") or row.get("FileHash")
    if not h: raise ValueError("missing track hash")
    filename=row.get("filename") or row.get("FileName") or ""
    artist,sep,title=filename.partition(" - ")
    rid=row.get("audio_id") or row.get("Audioid") or h
    cover=(row.get("trans_param") or {}).get("union_cover") or row.get("imgurl") or ""
    return p.entity("kg","song",rid,row.get("songname") or row.get("SongName") or (title if sep else filename),
        row.get("singername") or row.get("SingerName") or artist,
        cover.replace("{size}","480"),hash=h,album=row.get("album_name") or row.get("AlbumName"),
        albumID=str(row.get("album_id") or row.get("AlbumID") or ""),duration=row.get("duration") or row.get("Duration"),
        lyricID=str(rid),**p.song_metadata("kg",row))

def positive_total(obj, *fields):
    for field in fields:
        value=obj.get(field)
        try:
            if value is not None and int(value)>=0: return int(value)
        except (TypeError,ValueError): pass
    return None

def pages(fetch,convert,size, *, zero_based=False):
    output=[]; offset=0; signatures=set(); total=None
    while offset<=MAX_TRACKS:
        rows,reported,more=fetch(offset, offset//size + (0 if zero_based else 1))
        if not isinstance(rows,list): raise ValueError("missing playlist rows")
        if reported is not None:
            if total is not None and reported!=total: raise ValueError("playlist changed during refresh")
            total=reported
            if total>MAX_TRACKS: raise ValueError("collection exceeds safe limit")
        if not rows:
            if more or (total is not None and offset<total): raise ValueError("incomplete playlist")
            return output
        converted=[convert(row) for row in rows]
        signature=tuple(s["sourceID"] for s in converted)
        if signature in signatures: raise ValueError("upstream repeated a playlist page")
        signatures.add(signature); output.extend(converted); offset+=len(rows)
        if len(output)>MAX_TRACKS: raise ValueError("collection exceeds safe limit")
        if total is not None:
            if offset>=total:
                if offset!=total: raise ValueError("playlist count mismatch")
                return output
        elif more is False or (more is None and len(rows)<size):
            return output
    raise ValueError("incomplete playlist")

def full_playlist(platform,rid):
    if not re.fullmatch(r"[1-9][0-9]{0,19}",rid): raise ValueError("invalid playlist id")
    if platform=="wy":
        root=p.request(p.WY+"v6/playlist/detail",id=rid,n=100,s=0)
        item=root.get("playlist") or root.get("result")
        if not isinstance(item,dict): raise ValueError("missing playlist")
        rows=item.get("tracks") or []
        ids=[str(x["id"]) for x in (item.get("trackIds") or [])]
        expected=positive_total(item,"trackCount")
        if ids:
            if len(ids)>MAX_TRACKS or (expected is not None and len(ids)!=expected): raise ValueError("incomplete track ids")
            known={str(x["id"]):x for x in rows}
            missing=list(dict.fromkeys(x for x in ids if x not in known))
            for start in range(0,len(missing),100):
                batch=missing[start:start+100]
                result=p.request(p.WY+"song/detail",ids=json.dumps([int(x) for x in batch],separators=(",",":")))
                known.update({str(x["id"]):x for x in result["songs"]})
            if any(x not in known for x in ids): raise ValueError("missing song metadata")
            rows=[known[x] for x in ids]
        elif expected is not None and expected!=len(rows): raise ValueError("incomplete playlist")
        if len(rows)>MAX_TRACKS: raise ValueError("collection exceeds safe limit")
        return [p.wy_song(x) for x in rows]
    if platform=="tx":
        def fetch(offset,page):
            result=p.qq_catalog("music.srfDissInfo.aiDissInfo","uniform_get_Dissinfo",
                {"disstid":int(rid),"song_begin":offset,"song_num":50})
            more=result.get("hasmore")
            return result["songlist"],positive_total(result,"total_song_num","songnum","song_num_total"),None if more is None else str(more).lower() in ("1","true")
        return pages(fetch,qq_song,50)
    if platform=="kw":
        def fetch(offset,page):
            result=p.request("https://nplserver.kuwo.cn/pl.svc",op="getlistinfo",pid=rid,pn=page,rn=100,
                encode="utf8",keyset="pl2012",identity="kuwo",pcmp4=1,vipver="MUSIC_9.0.5.0_W1",newver=1)
            return result["musiclist"],positive_total(result,"total","totalnum","musicnum"),None
        return pages(fetch,kw_song,100,zero_based=True)
    if platform=="kg":
        def fetch(offset,page):
            result=json_request("https://mobilecdn.kugou.com/api/v3/special/song",
                {"specialid":rid,"page":page,"pagesize":100,"version":"9108","area_code":"1"},"https://www.kugou.com/")
            data=result["data"]; rows=data.get("info")
            if rows is None: rows=data.get("songs")
            return rows,positive_total(data,"total","total_count","songcount"),None
        return pages(fetch,kg_song,100)
    raise ValueError("unsupported platform")

def gd_search(platform,keyword,page,limit,album=False):
    names={"wy":"netease","tx":"tencent","kg":"kugou","kw":"kuwo"}
    rows=json_request("https://music-api.gdstudio.xyz/api.php",
        {"types":"search","source":names[platform]+("_album" if album else ""),"name":keyword,"count":limit,"pages":page},
        "https://music.gdstudio.xyz/")
    if not isinstance(rows,list): raise ValueError("invalid search response")
    result=[]
    for row in rows:
        rid=row.get("id"); title=row.get("name"); artist=row.get("artist") or []
        if isinstance(artist,list): artist=" / ".join(str(x) for x in artist)
        if not rid or not title: continue
        if platform=="kg" and not row.get("hash"): continue
        result.append(p.entity(platform,"song",rid,title,artist,
            album=row.get("album"),pictureID=str(row.get("pic_id") or ""),lyricID=str(row.get("lyric_id") or rid),
            **({"hash":row["hash"]} if platform=="kg" else {}),**p.song_metadata(platform,row)))
    return result

def search(platform,keyword,page,limit,album=False):
    if platform=="wy" and not album:
        try:
            root=p.request(p.WY+"search/get/web",s=keyword,type=1,offset=(page-1)*limit,limit=limit)
            if root.get("code",200)!=200: raise ValueError("search failed")
            return [p.wy_song(x) for x in root["result"]["songs"]]
        except (OSError,ValueError,TypeError,KeyError): pass
    if platform=="tx" and not album:
        try:
            result=p.qq_catalog("music.search.SearchCgiService","DoSearchForQQMusicDesktop",
                {"query":keyword,"num_per_page":min(limit,30),"page_num":page,"search_type":0})
            rows=result["body"]["song"]["list"]
            songs=[qq_song(row) for row in rows]
            if songs:return songs
        except (OSError,ValueError,TypeError,KeyError): pass
    if platform=="kg" and not album:
        try:
            root=json_request("https://songsearch.kugou.com/song_search_v2",
                {"keyword":keyword,"page":page,"pagesize":limit,"platform":"WebFilter","filter":2})
            rows=[]
            for row in root["data"]["lists"]:
                try: rows.append(kg_song(row))
                except (ValueError,KeyError,TypeError,AttributeError):continue
            if rows:return rows
        except (OSError,ValueError,TypeError,KeyError): pass
    return gd_search(platform,keyword,page,limit,album)

def playlist_search(platform,keyword,limit):
    if platform=="wy":
        if keyword:
            root=p.request(p.WY+"search/get/web",s=keyword,type=1000,offset=0,limit=limit)
            rows=root["result"]["playlists"]
            items=[p.entity("wy","playlist",x["id"],x["name"],cover=x.get("coverImgUrl"),trackCount=x.get("trackCount")) for x in rows]
        else: items=p.collect("wy","playlists")
    elif platform=="tx":
        if keyword:
            result=p.qq_catalog("music.search.SearchCgiService","DoSearchForQQMusicDesktop",
                {"query":keyword,"num_per_page":min(limit,30),"page_num":1,"search_type":3})
            body=result["body"]
            container=body.get("songlist",body.get("list",[]))
            rows=container.get("list",[]) if isinstance(container,dict) else container
            items=[p.entity("tx","playlist",x.get("dissid") or x.get("id") or x.get("tid") or x.get("dirid"),
                x.get("dissname") or x.get("name") or x.get("title"),
                cover=x.get("imgurl") or x.get("picurl") or x.get("cover") or x.get("cover_url"),
                trackCount=x.get("songnum") or x.get("song_count")) for x in rows]
        else: items=p.collect("tx","playlists")
    elif platform=="kg":
        root=json_request("https://mobilecdn.kugou.com/api/v3/search/special",
            {"keyword":keyword or "热门","platform":"WebFilter","format":"json","page":1,"pagesize":min(limit,30),"filter":0},"https://www.kugou.com/")
        items=[p.entity("kg","playlist",x["specialid"],x["specialname"],cover=(x.get("imgurl") or "").replace("{size}","480"),trackCount=x.get("songcount")) for x in root["data"]["info"]]
    else:
        if keyword:
            groups=p.request(p.KW_LIST+"getTagList",cmd="rcm_keyword_playlist",prod="kwplayer_pc_9.0.5.0",user=0,vipver="9.0.5.0",source="kwplayer_pc_9.0.5.0")["data"]
            tags=[x for g in groups for x in g.get("data",[]) if str(x.get("digest"))=="10000" and (keyword in x.get("name","") or x.get("name","") in keyword)]
            items=p.kuwo_lists(tags[0]["id"]) if tags else []
        else: items=p.kuwo_lists()
    return [dict(source=x["source"],sourceID=x["sourceID"],name=x["title"],artworkURL=x.get("artworkURL"),
        trackCount=int(x["trackCount"]) if x.get("trackCount") is not None else None) for x in items[:limit]]

def merge(groups,limit):
    output=[]; seen=set()
    for i in range(max(map(len,groups),default=0)):
        for group in groups:
            if i>=len(group):continue
            row=group[i]; key=(row["source"],row["sourceID"])
            if key not in seen:
                seen.add(key);output.append(row)
            if len(output)>=limit:return output
    return output

def collect_sources(fn,limit,platforms=PLATFORMS):
    jobs=[POOL.submit(fn,x) for x in platforms]; groups=[]; successes=0
    for job in jobs:
        try: groups.append(job.result());successes+=1
        except (OSError,ValueError,KeyError,TypeError) as exc: print("studio-content",type(exc).__name__,flush=True)
    if not successes: raise ValueError("all metadata providers failed")
    return merge(groups,limit)

def official_enabled(operation,keyword):
    # Only audited capabilities are switched. Daily and album search retain their original semantics.
    return os.environ.get("STUDIO_OFFICIAL_METADATA")=="1" and (
        operation in ("playlist","search","genre","scene","chart") or
        (operation=="playlists" and bool(keyword)))

def official_query(operation,platform,identity,keyword,page,limit):
    if operation=="playlist":
        if platform=="kg" and identity.isdecimal():identity="id_"+identity
        return official.full_playlist(platform,identity)
    if operation=="search":
        if platform!="kg":return official.search(platform,keyword,page,limit)
        # Same platform and exact query; metadata only.
        try:
            rows=official.search(platform,keyword,page,min(limit,30))
            if rows:return rows
        except (OSError,ValueError,KeyError,TypeError):pass
        return search(platform,keyword,page,min(limit,30),False)
    if operation=="playlists":
        if platform!="all":return official.playlist_search(platform,keyword,limit)
        return collect_sources(lambda s:official.playlist_search(s,keyword,limit),limit)
    if operation=="genre":return collect_sources(lambda s:official.search(s,keyword,1,limit),limit)
    if operation=="scene":
        # Editorial labels are not necessarily upstream playlist-search keywords.
        aliases={"清晨醒脑":("早晨","晨间音乐"),"午后咖啡":("咖啡馆","午后"),
                 "夜读时光":("阅读","夜读"),"海边漫听":("海边",),"山野远行":("旅行",),
                 "雨天听歌":("雨天",),"深夜助眠":("助眠",),"运动健身":("健身",),
                 "工作专注":("学习工作","专注"),"驾车随听":("驾车",),
                 "华语经典金曲":("华语经典","经典老歌"),"纯音乐 钢琴":("钢琴纯音乐","纯音乐")}
        def one(s):
            for word in dict.fromkeys((keyword,*aliases.get(keyword,()))):
                try:
                    lists=official.playlist_search(s,word,3)
                except (OSError,ValueError,KeyError,TypeError):continue
                for item in lists[:2]:
                    try:
                        # A scene is a bounded selection, not a full playlist-detail request.
                        raw=official.request("songlistDetail",s,id=item["sourceID"],page=1,limit=min(limit,100))
                        tracks=[official.song(s,row) for row in official.list_rows(raw)]
                        if tracks:return tracks[:limit]
                    except (OSError,ValueError,KeyError,TypeError):continue
            return []
        return collect_sources(one,limit)
    if operation=="chart":
        ids={"热歌榜":("3778678","26"),"新歌榜":("3779629","27"),"飙升榜":("19723756","62")}
        wy,tx=ids.get(keyword,ids["热歌榜"])
        return collect_sources(lambda s:official.chart_detail(s,wy if s=="wy" else tx,limit),limit,("wy","tx"))
    raise ValueError("unsupported official operation")

def query(operation,platform,identity,keyword,page,limit):
    if official_enabled(operation,keyword):
        return official_query(operation,platform,identity,keyword,page,limit)
    if operation=="playlist":return full_playlist(platform,identity)
    if operation=="search":return search(platform,keyword,page,limit,False)
    if operation=="album-search":
        if os.environ.get("STUDIO_ALBUM_CATALOG")=="1":
            from .album_catalog import search as album_search
            return album_search(platform,keyword,page,limit)
        return search(platform,keyword,page,limit,True)
    if operation=="playlists":
        return playlist_search(platform,keyword,limit) if platform!="all" else collect_sources(lambda s:playlist_search(s,keyword,limit),limit)
    if operation=="genre":return collect_sources(lambda s:search(s,keyword,1,limit),limit)
    if operation=="scene":
        def one(s):
            rows=playlist_search(s,keyword,6)
            return full_playlist(s,rows[0]["sourceID"])[:limit] if rows else []
        return collect_sources(one,limit)
    if operation=="chart":
        name={"热歌榜":"hot","新歌榜":"new","飙升榜":"rising"}.get(keyword,"hot")
        if name=="rising":
            def rising(s):
                rid={"wy":"19723756","tx":"62"}.get(s)
                if not rid:return []
                if s=="wy":return [p.wy_song(x) for x in p.request(p.WY+"playlist/detail",id=rid)["result"]["tracks"][:limit]]
                rows=p.request("https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg",topid=rid,format="json")["songlist"]
                return [qq_song(x["data"]) for x in rows[:limit]]
            return collect_sources(rising,limit,("wy","tx"))
        return collect_sources(lambda s:p.board(s,name)[0]["tracks"],limit,("wy","tx"))
    if operation=="daily":
        return collect_sources(lambda s:p.collect(s,"daily")[:limit],limit,("wy","tx"))
    raise ValueError("unsupported content operation")

def snapshot(key):
    with closing(cat.connect()) as db:
        db.execute("CREATE TABLE IF NOT EXISTS studio_content_cache(key TEXT PRIMARY KEY,updated INTEGER NOT NULL,body TEXT NOT NULL)")
        return db.execute("SELECT updated,body FROM studio_content_cache WHERE key=?",(key,)).fetchone()

def content(operation,platform,identity,keyword,page,limit,refresh=False):
    key=cat.dump([operation,platform,identity,keyword,page,limit])
    if official_enabled(operation,keyword):key="official-v2:"+key
    if operation=="album-search" and os.environ.get("STUDIO_ALBUM_CATALOG")=="1":key="album-v1:"+key
    old=snapshot(key); now=int(time.time())
    # Mutable data may refresh but last-good snapshots are never time-deleted.
    ttl=3600 if operation in ("playlist","scene","genre","chart","daily") else 300
    if old and not refresh and now-old[0]<ttl:return json.loads(old[1])
    with LOCK:
        flight=FLIGHTS.get(key)
        if flight is None:
            flight=threading.Event();FLIGHTS[key]=flight;owner=True
        else: owner=False
    if not owner:
        if old:return json.loads(old[1])
        flight.wait(50)
        saved=snapshot(key)
        if saved:return json.loads(saved[1])
        raise ValueError("content refresh pending")
    try:
        if not ADMISSION.acquire(blocking=False):
            if old:return json.loads(old[1])
            raise ValueError("content gateway busy")
        try:
            fresh=query(operation,platform,identity,keyword,page,limit)
            if not fresh and old:return json.loads(old[1])
            if not fresh and operation in ("genre","scene","chart","daily"):raise ValueError("empty content")
            with closing(cat.connect()) as db,db:
                db.execute("INSERT OR REPLACE INTO studio_content_cache VALUES(?,?,?)",(key,now,cat.dump(fresh)))
            return fresh
        finally:ADMISSION.release()
    except (OSError,ValueError,TypeError,KeyError):
        if old:return json.loads(old[1])
        raise
    finally:
        with LOCK:
            FLIGHTS.pop(key,None);flight.set()
