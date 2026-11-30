import hashlib
import json
import os
import sqlite3
import time
import unicodedata
from pathlib import Path

from .providers import FEEDS
from .home_topics import TOPICS as HOME_TOPICS

TYPES = {
    "radio": ("一键随心听", ["hot", "new"], "song"), "drive": ("驾车", ["drive"], "playlist"),
    "commute": ("通勤", ["commute"], "playlist"), "scene": ("场景电台", ["scene","study","exercise"], "playlist"),
    "daily": ("每日推荐", ["daily"], "song"), "new": ("新歌速递", ["new"], "song"),
    "charts": ("排行榜", ["hot", "new"], "chart"), "albums": ("热门专辑", ["hot"], "album"),
    "artists": ("热门歌手", ["artists"], "artist"), "playlists": ("推荐歌单", ["playlists"], "playlist"),
    "categories": ("音乐分类", ["categories"], "category"), "guess": ("猜你喜欢", ["hot", "new"], "song")}
BASE_TYPES = tuple(TYPES)
TYPES.update({kind:(name,[feed],resource) for kind,(name,feed,resource,count,platforms) in HOME_TOPICS.items()})
PLATFORMS = ["wy", "tx", "kw", "kg"]


def dump(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def defaults(kind, order):
    if kind in HOME_TOPICS:
        name,feed,resource,count,platforms=HOME_TOPICS[kind]
        return dict(id=kind,type=kind,name=name,position=order,count=count,enabled=True,
                    platforms=list(platforms),hours=24,mode="auto",choices=[])
    return dict(id=kind, type=kind, name=TYPES[kind][0], position=order, count=24 if kind in ("artists","new","guess") else 6, enabled=True,
                platforms=(["wy","tx"] if kind=="daily" else PLATFORMS[:]), hours=12, mode="auto", choices=[])


def connect(path=None):
    path = Path(path or os.environ.get("STUDIO_DB", "state/studio.db"))
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=20)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA foreign_keys=ON")
    return db


def init(db):
    db.executescript("""
    CREATE TABLE IF NOT EXISTS section(id TEXT PRIMARY KEY,draft TEXT NOT NULL,active TEXT);
    CREATE TABLE IF NOT EXISTS resource(id TEXT PRIMARY KEY,kind TEXT,signature TEXT);
    CREATE INDEX IF NOT EXISTS signature_idx ON resource(signature);
    CREATE TABLE IF NOT EXISTS variant(platform TEXT,kind TEXT,original TEXT,rid TEXT REFERENCES resource(id),
      payload TEXT,PRIMARY KEY(platform,kind,original));
    CREATE INDEX IF NOT EXISTS variant_rid ON variant(rid);
    CREATE TABLE IF NOT EXISTS candidate(platform TEXT,feed TEXT,kind TEXT,rid TEXT,pos INTEGER,
      PRIMARY KEY(platform,feed,kind,rid));
    CREATE TABLE IF NOT EXISTS health(platform TEXT,feed TEXT,attempt INTEGER,success INTEGER,error TEXT,
      PRIMARY KEY(platform,feed));
    CREATE TABLE IF NOT EXISTS refreshed(id TEXT PRIMARY KEY,updated INTEGER);
    CREATE TABLE IF NOT EXISTS membership(id TEXT PRIMARY KEY,body TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS detail_lease(id TEXT PRIMARY KEY,expires INTEGER);
    CREATE TABLE IF NOT EXISTS detail(id TEXT PRIMARY KEY,checked INTEGER,body TEXT);
    CREATE TABLE IF NOT EXISTS release(id INTEGER PRIMARY KEY AUTOINCREMENT,created INTEGER,body TEXT,config TEXT);
    """)
    for i, kind in enumerate(BASE_TYPES):
        raw = dump(defaults(kind, i))
        db.execute("INSERT OR IGNORE INTO section VALUES(?,?,?)", (kind, raw, raw))
    db.commit()


def norm(s):
    return " ".join(unicodedata.normalize("NFKC", s or "").casefold().split())


def record(db, item):
    p,k,original = (item[key] for key in ("source","kind","sourceID"))
    found = db.execute("SELECT rid FROM variant WHERE platform=? AND kind=? AND original=?", (p,k,original)).fetchone()
    rid = found[0] if found else None
    # Conservative: exact full versioned title, artist credits and album, then duration.
    signature = dump([norm(item.get(key)) for key in ("title","artist","album")])
    if not rid and (p,k)==("kg","song") and item.get("hash"):
        legacy=db.execute("SELECT rid FROM variant WHERE platform='kg' AND kind='song' AND original=?",
                          (item["hash"],)).fetchone()
        if legacy:
            rid=legacy[0]
            db.execute("DELETE FROM variant WHERE platform='kg' AND kind='song' AND original=?",(item["hash"],))
    if not rid and k == "song" and item.get("duration") and all(item.get(x) for x in ("artist","album")):
        for row in db.execute("""SELECT r.id,v.payload,v.platform FROM resource r JOIN variant v ON v.rid=r.id
                                  WHERE r.signature=? AND r.kind='song'""", (signature,)):
            if row["platform"] == p:
                continue
            durations = [json.loads(v[0]).get("duration", 0) or 0 for v in db.execute("SELECT payload FROM variant WHERE rid=?", (row["id"],))]
            same = db.execute("SELECT 1 FROM variant WHERE rid=? AND platform=?", (row["id"],p)).fetchone()
            if not same and all(abs(d-item["duration"]) <= 2 for d in durations):
                rid = row["id"]
                break
    if not rid:
        rid = hashlib.sha256(dump([p,k,original]).encode()).hexdigest()[:32]
        db.execute("INSERT OR IGNORE INTO resource VALUES(?,?,?)", (rid,k,signature))
    # An ordinary hot-chart album is only a partial excerpt. Never overwrite
    # verified complete album membership when the old catalogue refreshes.
    if k == "album" and not item.get("homeFullAlbum"):
        previous=db.execute("SELECT payload FROM variant WHERE platform=? AND kind=? AND original=?",(p,k,original)).fetchone()
        if previous and json.loads(previous[0]).get("homeFullAlbum"):
            return rid
    db.execute("INSERT OR REPLACE INTO variant VALUES(?,?,?,?,?)",(p,k,original,rid,dump(item)))
    return rid


def ingest(db,p,feed,items):
    if not items:
        raise ValueError("empty feed")
    db.execute("DELETE FROM candidate WHERE platform=? AND feed=?", (p,feed))
    def add(item,pos):
        rid = record(db,item)
        db.execute("INSERT OR IGNORE INTO candidate VALUES(?,?,?,?,?)",(p,feed,item["kind"],rid,pos))
    for index,item in enumerate(items):
        add(item,index)
        for pos,song in enumerate(item.get("tracks",[])):
            add(song,pos)
            if feed == "hot" and song.get("albumID") and song.get("album"):
                album = dict(source=p,sourceID=song["albumID"],kind="album",title=song["album"],artist=song["artist"],
                             artworkURL=song.get("artworkURL"))
                album["tracks"] = [s for s in item["tracks"] if s.get("albumID")==song["albumID"]]
                add(album,pos)


def configs(db,column):
    assert column in ("draft","active")
    return sorted((json.loads(r[0]) for r in db.execute(f"SELECT {column} FROM section WHERE {column} IS NOT NULL")),
                  key=lambda x:(x["position"],x["id"]))


def eligible(c):
    return [(p,f) for p,f in FEEDS if p in c["platforms"] and f in TYPES[c["type"]][1]]


def pool(db,c):
    rows=[]
    for index,(p,f) in enumerate(eligible(c)):
        rows.extend((r["pos"],index,r["rid"],p) for r in db.execute(
            "SELECT pos,rid FROM candidate WHERE platform=? AND feed=? AND kind=?", (p,f,TYPES[c["type"]][2])))
    result={}
    for _,_,rid,p in sorted(rows):
        result.setdefault(rid,p)
    return result


def materialize(db,rid,platforms):
    rows=db.execute("SELECT platform,payload FROM variant WHERE rid=?",(rid,)).fetchall()
    by_platform={r[0]:json.loads(r[1]) for r in rows}
    for p in platforms:
        if p in by_platform:
            selected=dict(by_platform[p],id=rid)
            if selected.get("kind")=="song" and not selected.get("artworkURL"):
                for variant in by_platform.values():
                    if variant.get("artworkURL"):
                        selected["artworkURL"]=variant["artworkURL"]
                        break
            return selected
    return None


def compose(db,c):
    candidates=pool(db,c)
    choices=c["choices"] if c["mode"]!="auto" else []
    omitted={x["id"] for x in choices if x["state"]=="exclude"}
    priority=[x["id"] for state in ("pin","lock","select") for x in choices if x["state"]==state]
    ids=dict.fromkeys(priority+([] if c["mode"]=="manual" else list(candidates)))
    items=[]
    artist_names=set()
    song_names=set()
    topic_names=set()
    for rid in ids:
        if rid in omitted:
            continue
        platforms=c["platforms"] if c["type"]=="home_hot_albums" else ([candidates[rid]] if rid in candidates else [])+c["platforms"]
        obj=materialize(db,rid,platforms)
        if obj:
            if c["type"]=="artists":
                name=norm(obj.get("title"))
                if name and name in artist_names:continue
                if name:artist_names.add(name)
            if c["type"] in HOME_TOPICS:
                key=(norm(obj.get("title")),norm(obj.get("artist")))
                if c["type"]=="home_era":
                    key=(obj.get("topicEra") or key[0],"")
                if key in topic_names:continue
                topic_names.add(key)
            if c["type"] in ("new","guess"):
                key=(norm(obj.get("title")),norm(obj.get("artist")))
                if all(key) and key in song_names:continue
                if all(key):song_names.add(key)
            items.append(obj)
        if len(items)>=c["count"]:
            break
    return dict(id=c["id"],type=c["type"],name=c["name"],items=items)


def snapshot(db,config):
    return [compose(db,c) for c in config if c["enabled"]]


def release(db,manual=False):
    config=configs(db,"draft" if manual else "active")
    previous=db.execute("SELECT body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
    old={s["id"]:s for s in json.loads(previous[0])} if previous else {}
    body=[]
    now=int(time.time())
    for c in config:
        if c["enabled"]:
            stamp=db.execute("SELECT updated FROM refreshed WHERE id=?",(c["id"],)).fetchone()
            waiting=stamp and now-stamp[0]<3600*c["hours"]
            previous_items=old.get(c["id"],{}).get("items")
            if not manual and c["id"] in old and (c["mode"]=="manual" or (previous_items and waiting)):
                body.append(old[c["id"]])
            else:
                body.append(compose(db,c))
                db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(c["id"],now))
    if manual:
        db.execute("UPDATE section SET active=draft")
    # Keep large chart/album memberships out of the mobile home response.
    for section in body:
        for item in section["items"]:
            tracks=item.pop("tracks",None)
            if tracks:
                payload=dump(tracks)
                key=hashlib.sha256(payload.encode()).hexdigest()
                db.execute("INSERT OR IGNORE INTO membership VALUES(?,?)",(key,payload))
                item["detailID"]=key
                item["trackCount"]=len(tracks)
    raw=dump(body)
    if previous and raw==previous[0] and dump(config)==previous[1]:
        return
    if not manual and not any(s["items"] for s in body):
        return
    db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),raw,dump(config)))
    db.execute("DELETE FROM release WHERE id NOT IN (SELECT id FROM release ORDER BY id DESC LIMIT 32)")


def rollback(db,rid):
    row=db.execute("SELECT body,config FROM release WHERE id=?", (rid,)).fetchone()
    if not row:
        raise ValueError("版本不存在")
    db.execute("DELETE FROM refreshed")
    db.execute("DELETE FROM section")
    for c in json.loads(row[1]):
        db.execute("INSERT INTO section VALUES(?,?,?)",(c["id"],dump(c),dump(c)))
        db.execute("INSERT INTO refreshed VALUES(?,?)",(c["id"],int(time.time())))
    db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),*row))

    db.execute("DELETE FROM release WHERE id NOT IN (SELECT id FROM release ORDER BY id DESC LIMIT 32)")
