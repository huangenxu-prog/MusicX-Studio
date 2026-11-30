"""Read-only platform catalogue adapters. No audio requests or credentials."""
import html
import json
import time
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from .home_topics import TOPICS as HOME_TOPICS

WY = "https://music.163.com/api/"
CHARTS = {"wy": {"new": 3779629, "hot": 3778678}, "tx": {"new": 27, "hot": 26},
          "kw": {"new": 17, "hot": 16}, "kg": {"hot": 8888, "new": 33162}}
SCENES = {"drive": "驾车", "commute": "地铁", "scene": "夜晚", "study": "学习", "exercise": "运动"}
FEEDS = [(p, k) for p, charts in CHARTS.items() for k in charts]
FEEDS += [("wy", k) for k in ["artists", "playlists", "categories", *SCENES]]
FEEDS += [("kw", k) for k in ["playlists", "categories", *SCENES]]
FEEDS += [("tx", "playlists"), ("kg", "artists"), ("kg","categories")]
FEEDS += [(p, "daily") for p in ("wy", "tx", "kw")]
# The combined album feed executes once; QQ is an internal fallback, not a parallel fetch.
FEEDS += [(p,feed) for _,feed,_,_,platforms in HOME_TOPICS.values() if feed.startswith("home_") for p in platforms
          if feed!="home_hot_albums" or p=="wy"]
KW_LIST = "https://wapi.kuwo.cn/api/pc/classify/playlist/"
KG = "https://mobileservice.kugou.com/api/v3/"
KW_SCENES = {"drive": "376", "commute": "2202", "scene": "354", "study":"1876", "exercise":"366"}


def request(url, **params):
    if params:
        url += "?" + urlencode(params)
    for attempt in range(2):
        try:
            with urlopen(Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=8) as response:
                raw = response.read(6_000_001)
                if len(raw) > 6_000_000:
                    raise ValueError("response too large")
                return json.loads(raw)
        except (OSError, ValueError):
            if attempt:
                raise
            time.sleep(1)


def clean(value):
    return html.unescape(str(value or "")).strip()


def names(items, key="name"):
    return " / ".join(clean(x[key]) for x in items if x.get(key))


def entity(platform, kind, rid, title, artist="", cover=None, **extra):
    if not rid or not clean(title):
        raise ValueError("missing resource identity")
    obj = dict(source=platform, sourceID=str(rid), title=clean(title), kind=kind,
               artist=clean(artist), **extra)
    if cover and str(cover).startswith(("http://", "https://")):
        obj["artworkURL"] = cover.replace("http://", "https://", 1)
    return obj


def song_metadata(platform, row):
    # Same extraction logic that passed the isolated four-platform audit.
    # Import lazily: the collector also uses the catalogue adapters.
    from .lx_metadata_collect import extract
    return extract(platform, row)[1]


def wy_song(x):
    a = x.get("album") or x.get("al") or {}
    return entity("wy", "song", x["id"], x["name"], names(x.get("artists") or x.get("ar") or []),
                  a.get("picUrl"), album=clean(a.get("name")), albumID=str(a.get("id") or ""),
                  duration=(x.get("duration") or x.get("dt") or 0) / 1000, **song_metadata("wy", x))


def kugou_rank(rid):
    d=request(KG+"rank/song",rankid=rid,page=1,pagesize=30)
    return [entity("kg","song",x["audio_id"],x["songname"],names(x["authors"],"author_name"),
                   hash=x["hash"],album=x.get("remark"),albumID=str(x.get("album_id") or ""),
                   duration=x.get("duration"), **song_metadata("kg", x)) for x in d["data"]["info"]]


def board(platform, feed):
    rid = CHARTS[platform][feed]
    cover = None
    if platform == "wy":
        d = request(WY+"playlist/detail", id=rid)["result"]
        title, cover = d["name"], d.get("coverImgUrl")
        songs = [wy_song(x) for x in d["tracks"][:100]]
    elif platform == "tx":
        d = request("https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg", topid=rid, format="json")
        title = d["topinfo"]["ListName"]
        songs = []
        for item in d["songlist"][:100]:
            x = item["data"]
            aid = x.get("albummid")
            songs.append(entity("tx", "song", x["songmid"], x["songname"], names(x["singer"]),
                                f"https://y.gtimg.cn/music/photo_new/T002R300x300M000{aid}.jpg" if aid else None,
                                album=x.get("albumname"), albumID=aid, duration=x.get("interval"), **song_metadata("tx", x)))
    elif platform == "kw":
        d = request("https://kbangserver.kuwo.cn/ksong.s", **{"from": "pc", "fmt": "json",
                    "pn": 0, "rn": 100, "type": "bang", "data": "content", "id": rid, "show_copyright_off": 0})
        title, cover = d["name"], d.get("pic")
        songs = [entity("kw", "song", x["id"], x["name"], x["artist"], album=x.get("album"),
                        albumID=str(x.get("albumid") or ""), duration=int(x.get("song_duration") or 0), **song_metadata("kw", x))
                 for x in d["musiclist"][:100]]
    else:
        title = "酷狗 TOP500" if feed=="hot" else "酷狗 ACG新歌榜"
        songs = kugou_rank(rid)
    songs = [s for s in songs if s["artist"]]
    if not songs:
        raise ValueError("empty chart")
    return [entity(platform, "chart", rid, title, cover=cover, tracks=songs)]


def qq_catalog(module, method, params):
    body={"req_0":{"module":module,"method":method,"param":params},
          "comm":{"uin":"0","format":"json","ct":24,"cv":0}}
    response=request("https://u.y.qq.com/cgi-bin/musicu.fcg",data=json.dumps(body,separators=(",",":")))
    return response["req_0"]["data"]


def kuwo_lists(tag=None):
    if tag:
        rows=request(KW_LIST+"getTagPlayList",pn=1,id=tag,rn=20)["data"]["data"]
    else:
        rows=request(KW_LIST+"getRcmPlayList",loginUid=0,loginSid=0,appUid=76039576,pn=1,rn=20,order="hot")["data"]["data"]
    return [entity("kw","playlist",x["id"],x["name"],cover=x.get("img")) for x in rows]


def collect(platform, feed):
    if feed.startswith("home_"):
        from .home_topics import collect as collect_topic
        return collect_topic(platform,feed)
    if feed in CHARTS[platform]:
        return board(platform, feed)
    if feed=="daily":
        recommendations=collect(platform,"playlists")
        if not recommendations:
            raise ValueError("empty recommendations")
        return members(recommendations[0])
    if platform=="tx" and feed=="playlists":
        rows=qq_catalog("playlist.HotRecommendServer","get_hot_recommend",{"async":1,"cmd":2})["v_hot"]
        return [entity("tx","playlist",x["content_id"],x["title"],cover=x.get("cover")) for x in rows]
    if platform=="kw":
        if feed=="categories":
            groups=request(KW_LIST+"getTagList",cmd="rcm_keyword_playlist",prod="kwplayer_pc_9.0.5.0",
                           user=0,vipver="9.0.5.0",source="kwplayer_pc_9.0.5.0")["data"]
            return [entity("kw","category",x["id"],x["name"],cover=x.get("img"))
                    for g in groups for x in g.get("data",[]) if str(x.get("digest"))=="10000"]
        if feed in KW_SCENES or feed=="playlists":
            return kuwo_lists(KW_SCENES.get(feed))
    if platform=="kg" and feed=="categories":
        ranks=request(KG+"rank/list",plat=0,page=1,pagesize=50)["data"]["info"]
        genres={"民谣榜","电音榜","国乐榜","爵士榜","古典榜","粤剧榜","京剧榜","南音榜"}
        return [entity("kg","category",x["rankid"],x["rankname"],cover=(x.get("imgurl") or "").replace("{size}","240"))
                for x in ranks if x.get("rankname") in genres]
    if platform=="kg" and feed=="artists":
        groups=request(KG+"singer/list",type=1,showtype=2,page=1,pagesize=15)["data"]["info"]
        return [entity("kg","artist",x["singerid"],x["singername"],cover=x.get("imgurl","").replace("{size}","240"))
                for g in groups if g.get("title")=="热门" for x in g["singer"]]
    if platform != "wy":
        raise ValueError("unsupported feed")
    if feed == "artists":
        items = request(WY+"artist/top", offset=0, limit=30, total="true")["artists"]
        return [entity("wy", "artist", x["id"], x["name"], cover=x.get("picUrl")) for x in items]
    if feed == "categories":
        items = request(WY+"playlist/catalogue")["sub"]
        return [entity("wy", "category", x["name"], x["name"]) for x in items]
    if feed == "playlists":
        items = request(WY+"personalized/playlist", limit=20)["result"]
    else:
        items = request(WY+"playlist/list", cat=SCENES[feed], order="hot", limit=20)["playlists"]
    return [entity("wy", "playlist", x["id"], x["name"], cover=x.get("picUrl") or x.get("coverImgUrl"))
            for x in items]


def members(item):
    """Resolve catalogue membership by upstream ID, only for published resources."""
    kind,rid=item["kind"],item["sourceID"]
    if item["source"]=="tx" and kind=="playlist":
        rows=qq_catalog("music.srfDissInfo.aiDissInfo","uniform_get_Dissinfo",
                        {"disstid":int(rid),"song_begin":0,"song_num":50})["songlist"]
        result=[]
        for row in rows:
            a=row.get("album") or {}
            mid=a.get("mid")
            result.append(entity("tx","song",row["mid"],row.get("title") or row["name"],names(row["singer"]),
                                 f"https://y.gtimg.cn/music/photo_new/T002R300x300M000{mid}.jpg" if mid else None,
                                 album=a.get("name"),albumID=mid,duration=row.get("interval"), **song_metadata("tx", row)))
        return result
    if item["source"]=="kw":
        if kind=="category":
            lists=kuwo_lists(rid)
            if not lists:
                raise ValueError("empty category")
            rid=lists[0]["sourceID"]
        rows=request("https://nplserver.kuwo.cn/pl.svc",op="getlistinfo",pid=rid,pn=0,rn=50,encode="utf8",
                     keyset="pl2012",identity="kuwo",pcmp4=1,vipver="MUSIC_9.0.5.0_W1",newver=1)["musiclist"]
        return [entity("kw","song",x["id"],x["name"],x["artist"],x.get("albumpic"),
                       album=x.get("album"),albumID=str(x.get("albumid") or ""),duration=int(x.get("duration") or 0), **song_metadata("kw", x))
                for x in rows]
    if item["source"]=="kg" and kind=="category":
        return kugou_rank(rid)
    if item["source"]=="kg" and kind=="artist":
        rows=request(KG+"singer/song",singerid=rid,page=1,pagesize=30,sorttype=2)["data"]["info"]
        result=[]
        for x in rows:
            artist,separator,title=x["filename"].partition(" - ")
            if separator and x.get("audio_id") and x.get("hash"):
                result.append(entity("kg","song",x["audio_id"],title,artist,hash=x["hash"],album=x.get("album_name"),
                                     albumID=str(x.get("album_id") or ""),duration=x.get("duration"), **song_metadata("kg", x)))
        return result
    if item["source"]!="wy":
        raise ValueError("unsupported membership")
    if kind=="artist":
        if not rid.isdecimal():
            raise ValueError("invalid artist ID")
        rows=request(WY+"artist/"+rid)["hotSongs"]
    else:
        if kind=="category":
            lists=request(WY+"playlist/list",cat=rid,order="hot",limit=1)["playlists"]
            rid=lists[0]["id"] if lists else None
        elif kind!="playlist":
            raise ValueError("unsupported kind")
        if not rid:
            raise ValueError("empty category")
        rows=request(WY+"playlist/detail",id=rid)["result"]["tracks"]
    return [wy_song(x) for x in rows[:80]]
