"""Refresh only the popular-album shelf and preserve all other published content."""
import fcntl,hashlib,json,os,time
from contextlib import closing
from pathlib import Path
from . import catalog as c,home_topics as h

def refresh(db):
    rows=h.albums()
    now=int(time.time())
    with db:
        db.execute("BEGIN IMMEDIATE")
        old=db.execute("SELECT body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
        if not old:raise ValueError("NO_PUBLISHED_HOME")
        body,config=map(json.loads,old)
        active={x["id"]:x for x in c.configs(db,"active") if x["type"]=="home_hot_albums"}
        drafts={x["id"]:x for x in c.configs(db,"draft") if x["type"]=="home_hot_albums"}
        if not active:raise ValueError("NO_ALBUM_SHELF")
        for key,cfg in active.items():
            if cfg["platforms"]==["wy"]:
                cfg["platforms"]=["wy","tx"]
                db.execute("UPDATE section SET active=? WHERE id=?",(c.dump(cfg),key))
                draft=drafts.get(key)
                if draft and draft["platforms"]==["wy"]:
                    draft["platforms"]=["wy","tx"]
                    db.execute("UPDATE section SET draft=? WHERE id=?",(c.dump(draft),key))
        c.ingest(db,"wy","home_hot_albums",rows)
        db.execute("INSERT OR REPLACE INTO health VALUES(?,?,?,?,NULL)",("wy","home_hot_albums",now,now))
        for key,cfg in active.items():
            if not cfg["enabled"] or cfg["mode"]=="manual":continue
            shelf=c.compose(db,cfg)
            previous=next((x for x in body if x["id"]==key),None)
            for item in shelf["items"]:
                tracks=item.pop("tracks",None)
                if tracks:
                    raw=c.dump(tracks);detail=hashlib.sha256(raw.encode()).hexdigest()
                    db.execute("INSERT OR IGNORE INTO membership VALUES(?,?)",(detail,raw))
                    item["detailID"]=detail;item["trackCount"]=len(tracks)
            if previous and len(shelf["items"])<len(previous["items"]):
                # A bad refresh must not shrink the visible shelf.
                shelf=previous
            if previous is not None:
                body[body.index(previous)]=shelf
            else:body.append(shelf)
            db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(key,now))
            for v in config:
                if v["id"]==key:v["platforms"]=cfg["platforms"]
            print("HOME_ALBUM_COUNT",len(shelf["items"]),"/",cfg["count"],flush=True)
            print("HOME_ALBUM_PLATFORMS",{p:sum(x.get("source")==p for x in shelf["items"]) for p in ("wy","tx")},flush=True)
        db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(now,c.dump(body),c.dump(config)))
    print("HOME_ALBUM_REFRESH_OK",flush=True)

if __name__=="__main__":
    path=Path(os.environ.get("STUDIO_DB","state/studio.db"))
    with path.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        with closing(c.connect(path)) as db:refresh(db)
