"""Additional home shelves: real platform metadata, independent of frozen home sections."""
# Feed IDs are separate from the existing catalogue, except recommendation lists.
TOPICS = {
    "home_recommended": ("推荐歌单", "playlists", "playlist", 12, ("wy","tx","kw")),
    "home_classic": ("经典怀旧", "home_classic", "song", 24, ("wy","tx")),
    "home_hot_albums": ("热门专辑", "home_hot_albums", "album", 12, ("wy",)),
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

def albums():
    """Chart-derived album recommendations with full, source-exact NetEase membership."""
    from . import providers as p, catalog as c
    chart=p.board("wy","hot")[0]["tracks"]
    ids=list(dict.fromkeys(str(s.get("albumID") or "") for s in chart))
    output=[]
    for rid in [x for x in ids if x.isdecimal() and int(x)>0][:18]:
        try:
            data=p.request(p.WY+"album/"+rid)
            album=data["album"]
            rows=data.get("songs") or album.get("songs") or []
            expected=int(album.get("size") or 0)
            if not rows or not expected or len(rows)!=expected or len(rows)>500:continue
            tracks=[p.wy_song(row) for row in rows]
            if any(str(row.get("albumID"))!=rid for row in tracks):continue
            artist=p.names(album.get("artists") or []) or p.clean((album.get("artist") or {}).get("name"))
            if not artist:continue
            output.append(p.entity("wy","album",rid,album["name"],artist,album.get("picUrl"),tracks=tracks,homeFullAlbum=True))
            if len(output)>=12:break
        except (OSError,ValueError,KeyError,TypeError,AttributeError):continue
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
