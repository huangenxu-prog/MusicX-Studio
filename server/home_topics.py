"""Additional home shelves: real platform metadata, independent of frozen home sections."""
# Feed IDs are separate from the existing catalogue, except recommendation lists.
TOPICS = {
    "home_recommended": ("推荐歌单", "playlists", "playlist", 12, ("wy","tx","kw")),
    "home_classic": ("经典怀旧", "home_classic", "song", 24, ("wy","tx")),
    "home_hot_albums": ("热门专辑", "home_hot_albums", "album", 12, ("wy","tx")),
    "home_cantonese": ("粤语经典", "home_cantonese", "song", 24, ("wy","tx")),
    "home_live": ("Live现场", "home_live", "song", 24, ("wy","tx")),
    "home_folk": ("民谣精选", "home_folk", "song", 24, ("wy","tx")),
    "home_film": ("影视原声", "home_film", "playlist", 12, ("wy","tx")),
    "home_healing": ("治愈音乐", "home_healing", "playlist", 12, ("wy","tx")),
    "home_era": ("年代金曲", "home_era", "playlist", 6, ("wy",)),
    "home_treasure": ("宝藏歌单", "home_treasure", "playlist", 12, ("wy","tx")),
    "home_hidden_gems": ("私藏好歌", "home_hidden_gems", "song", 24, ("wy","tx")),
}
SEARCHES = {
    "home_classic": (("经典老歌","怀旧金曲"), ("怀旧","经典","老歌","金曲")),
    "home_cantonese": (("粤语经典","粤语金曲"), ("粤语","港乐","广东歌")),
    "home_live": (("Live现场","演唱会现场"), ("live","现场","演唱会")),
    "home_folk": (("华语民谣","民谣精选"), ("民谣",)),
    "home_film": (("影视原声","电影原声"), ("影视","电影","电视剧","原声","ost")),
    "home_healing": (("治愈音乐","治愈系"), ("治愈","疗愈","舒缓")),
    "home_treasure": (("宝藏歌单","小众音乐"), ("宝藏","小众","私藏")),
    "home_hidden_gems": (("小众好歌","私藏好歌"), ("宝藏","小众","私藏","冷门")),
}
ERAS = (
    ("70年代金曲",("70年代","七十年代","70后")),
    ("80年代金曲",("80年代","八十年代","80后")),
    ("90年代金曲",("90年代","九十年代","90后")),
    ("00年代金曲",("00年代","千禧","2000年代")),
    ("10年代金曲",("10年代","2010年代","2010-2019")),
    ("20年代金曲",("2020年代","2020-2029","2020年代金曲")),
)

def seed(db):
    """Explicit additive migration. Existing drafts, live settings and positions stay intact."""
    from . import catalog as c
    order=max((s["position"] for col in ("draft","active") for s in c.configs(db,col)),default=-1)+1
    added=[]
    with db:
        for kind in TOPICS:
            if db.execute("SELECT 1 FROM section WHERE id=?",(kind,)).fetchone():continue
            raw=c.dump(c.defaults(kind,order))
            db.execute("INSERT INTO section VALUES(?,?,?)",(kind,raw,raw))
            added.append(kind);order+=1
    return added

def playlists(platform,keyword,tokens):
    from . import studio_content as gateway, providers as p, catalog as c
    rows=gateway.playlist_search(platform,keyword,24)
    result=[];seen=set()
    for row in rows:
        title=row.get("name") or ""
        key=c.norm(title)
        if not any(c.norm(token) in key for token in tokens) or key in seen:continue
        identity=str(row.get("sourceID") or "")
        if not identity.isdecimal() or row.get("source")!=platform:continue
        seen.add(key)
        result.append(p.entity(platform,"playlist",identity,title,cover=row.get("artworkURL"),
                               trackCount=row.get("trackCount")))
    return result

def unique(rows):
    from . import catalog as c
    seen=set();out=[]
    for row in rows:
        key=(row.get("kind"),c.norm(row.get("title")),c.norm(row.get("artist")))
        if not key[1] or key in seen:continue
        seen.add(key);out.append(row)
    return out

def netease_album(rid):
    from . import providers as p
    data=p.request(p.WY+"album/"+rid)
    album=data["album"]
    rows=data.get("songs") or album.get("songs") or []
    expected=int(album.get("size") or 0)
    if not rows or not expected or len(rows)!=expected or len(rows)>500:raise ValueError("incomplete album")
    tracks=[p.wy_song(row) for row in rows]
    artist=p.names(album.get("artists") or []) or p.clean((album.get("artist") or {}).get("name"))
    if not artist or any(str(row.get("albumID"))!=rid for row in tracks):raise ValueError("album identity mismatch")
    return p.entity("wy","album",rid,album["name"],artist,album.get("picUrl"),tracks=tracks,homeFullAlbum=True)

def qq_album(rid):
    from . import providers as p
    root=p.request("https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_info_cp.fcg",albummid=rid,format="json",platform="yqq")
    data=root["data"]
    if root.get("code",0)!=0 or str(data.get("mid") or data.get("albummid") or "")!=rid:
        raise ValueError("QQ album identity mismatch")
    rows=data["list"]
    expected=int(data.get("total_song_num") or data.get("songnum") or data.get("total") or 0)
    if not expected or len(rows)!=expected or len(rows)>500:raise ValueError("incomplete QQ album")
    title=p.clean(data.get("name") or data.get("albumname"))
    artist=p.clean(data.get("singername")) or p.names(data.get("singer") or [])
    if not title or not artist:raise ValueError("missing QQ album metadata")
    cover=f"https://y.gtimg.cn/music/photo_new/T002R300x300M000{rid}.jpg"
    tracks=[]
    for entry in rows:
        row=entry.get("musicData") or entry.get("songInfo") or entry
        album=row.get("album") or {}
        if str(row.get("albummid") or album.get("mid") or "")!=rid:raise ValueError("QQ track album mismatch")
        tracks.append(p.entity("tx","song",row.get("songmid") or row.get("mid"),
            row.get("songname") or row.get("title") or row.get("name"),p.names(row.get("singer") or []),
            cover,album=title,albumID=rid,duration=row.get("interval"),**p.song_metadata("tx",row)))
    return p.entity("tx","album",rid,title,artist,cover,tracks=tracks,homeFullAlbum=True)

def albums():
    """Single ordered collection: NetEase first, QQ only for a shortfall."""
    import re
    from . import providers as p, catalog as c
    output=[];seen=set()
    for platform,loader in (("wy",netease_album),("tx",qq_album)):
        if len(output)>=12:break
        try:
            chart=p.board(platform,"hot")[0]["tracks"]
        except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError) as exc:
            print("HOME_ALBUM_CHART_FAILED",platform,type(exc).__name__,flush=True)
            continue
        ids=list(dict.fromkeys(str(s.get("albumID") or "") for s in chart))
        candidates=[x for x in ids if (x.isdecimal() and int(x)>0 if platform=="wy" else re.fullmatch(r"[A-Za-z0-9]{5,64}",x))]
        checked=0;accepted=0
        for rid in candidates[:60]:
            checked+=1
            try:
                item=loader(rid)
                key=(c.norm(item["title"]),c.norm(item["artist"]))
                tracks=item.get("tracks") or []
                if key in seen or not tracks or len({s["sourceID"] for s in tracks})!=len(tracks):continue
                seen.add(key);output.append(item);accepted+=1
                if len(output)>=12:break
            except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError):continue
        print("HOME_ALBUM_SOURCE",platform,"checked",checked,"accepted",accepted,"total",len(output),flush=True)
    if not output:raise ValueError("no complete chart albums")
    return output

def collect(platform,feed):
    from . import providers as p, catalog as c
    if feed=="home_hot_albums":
        if platform!="wy":raise ValueError("unsupported album platform")
        return albums()
    if feed=="home_era":
        result=[]
        for keyword,tokens in ERAS:
            try:
                rows=playlists(platform,keyword,tokens)
                if rows:result.append(dict(rows[0],topicEra=keyword))
            except (OSError,ValueError,KeyError,TypeError,AttributeError):continue
        if not result:raise ValueError("no era collections")
        return result
    keywords,tokens=SEARCHES[feed]
    candidates=[]
    for keyword in keywords:
        try:candidates.extend(playlists(platform,keyword,tokens))
        except (OSError,ValueError,KeyError,TypeError,AttributeError):continue
    candidates=unique(candidates)
    if TOPICS[feed][2]=="playlist":
        if not candidates:raise ValueError("no matched topic playlists")
        return candidates[:24]
    groups=[]
    # A bounded excerpt is used to sample recommendation songs, never presented
    # as complete membership of an imported playlist.
    for item in candidates[:4]:
        try:
            rows=[s for s in p.members(item) if s.get("artist") and s.get("title")]
            if feed=="home_live":
                rows=[s for s in rows if any(k in c.norm(str(s.get("title") or "")+" "+str(s.get("album") or "")) for k in ("live","现场","演唱会"))]
            if rows:groups.append(rows[:36])
        except (OSError,ValueError,KeyError,TypeError,AttributeError):continue
    interleaved=[group[i] for i in range(max(map(len,groups),default=0)) for group in groups if i<len(group)]
    result=unique(interleaved)[:48]
    if not result:raise ValueError("no matched topic songs")
    return result

if __name__=="__main__":
    import fcntl,os
    from contextlib import closing
    from pathlib import Path
    from . import catalog as c
    path=Path(os.environ.get("STUDIO_DB","state/studio.db"))
    with path.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        with closing(c.connect(path)) as db:
            c.init(db)
            print("HOME_TOPICS_ADDED",seed(db),flush=True)
