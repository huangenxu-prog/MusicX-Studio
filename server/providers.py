"""Read-only platform catalogue adapters. No audio requests or credentials."""
import html
import json
import time
from urllib.parse import urlencode
from urllib.request import Request, urlopen

WY = "https://music.163.com/api/"
CHARTS = {"wy": {"new": 3779629, "hot": 3778678}, "tx": {"new": 27, "hot": 26},
          "kw": {"new": 17, "hot": 16}, "kg": {"hot": 8888}}
SCENES = {"drive": "驾车", "commute": "地铁", "scene": "夜晚"}
FEEDS = [(p, k) for p, charts in CHARTS.items() for k in charts]
FEEDS += [("wy", k) for k in ["artists", "playlists", "categories", *SCENES]]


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


def wy_song(x):
    a = x.get("album") or x.get("al") or {}
    return entity("wy", "song", x["id"], x["name"], names(x.get("artists") or x.get("ar") or []),
                  a.get("picUrl"), album=clean(a.get("name")), albumID=str(a.get("id") or ""),
                  duration=(x.get("duration") or x.get("dt") or 0) / 1000)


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
                                album=x.get("albumname"), albumID=aid, duration=x.get("interval")))
    elif platform == "kw":
        d = request("https://kbangserver.kuwo.cn/ksong.s", **{"from": "pc", "fmt": "json",
                    "pn": 0, "rn": 100, "type": "bang", "data": "content", "id": rid, "show_copyright_off": 0})
        title, cover = d["name"], d.get("pic")
        songs = [entity("kw", "song", x["id"], x["name"], x["artist"], album=x.get("album"),
                        albumID=str(x.get("albumid") or ""), duration=int(x.get("song_duration") or 0))
                 for x in d["musiclist"][:100]]
    else:
        d = request("https://mobileservice.kugou.com/api/v3/rank/song", rankid=rid, page=1, pagesize=30)
        title = "酷狗 TOP500"
        songs = [entity("kg", "song", x["audio_id"], x["songname"], names(x["authors"], "author_name"),
                        hash=x["hash"], album=x.get("remark"), albumID=str(x.get("album_id") or ""),
                        duration=x.get("duration")) for x in d["data"]["info"]]
    songs = [s for s in songs if s["artist"]]
    if not songs:
        raise ValueError("empty chart")
    return [entity(platform, "chart", rid, title, cover=cover, tracks=songs)]


def collect(platform, feed):
    if feed in CHARTS[platform]:
        return board(platform, feed)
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
    if item["source"]!="wy":
        raise ValueError("unsupported membership")
    kind,rid=item["kind"],item["sourceID"]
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
