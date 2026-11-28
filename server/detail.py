"""Bounded metadata fills shared by the HTTP endpoint and scheduled collector."""
import json
import time

from . import catalog as cat
from .providers import members


def fill(db,item):
    rid=item["id"]
    now=int(time.time())
    with db:
        db.execute("BEGIN IMMEDIATE")
        row=db.execute("SELECT checked,body FROM detail WHERE id=?",(rid,)).fetchone()
        if row and now-row["checked"]<86400:
            return row["body"]
        db.execute("DELETE FROM detail_lease WHERE expires<=?",(now,))
        if db.execute("SELECT count(*) FROM detail_lease").fetchone()[0]>=2:
            return row["body"] if row else None
        acquired=db.execute("INSERT OR IGNORE INTO detail_lease VALUES(?,?)",(rid,now+120)).rowcount
        if not acquired:
            return row["body"] if row else None
    try:
        tracks=members(item)
        if not tracks:
            raise ValueError("empty membership")
        raw=cat.dump(tracks)
        with db:
            db.execute("INSERT OR REPLACE INTO detail VALUES(?,?,?)",(rid,now,raw))
            db.execute("DELETE FROM detail_lease WHERE id=?",(rid,))
        return raw
    except (KeyError,TypeError,ValueError,OSError) as exc:
        with db:
            db.execute("INSERT INTO detail VALUES(?,?,NULL) ON CONFLICT(id) DO UPDATE SET checked=excluded.checked",
                       (rid,now-84600))
            db.execute("DELETE FROM detail_lease WHERE id=?",(rid,))
        print("membership",rid,type(exc).__name__,flush=True)
        return row["body"] if row else None


def published_item(db,rid):
    row=db.execute("SELECT body FROM release ORDER BY id DESC LIMIT 1").fetchone()
    if row:
        for section in json.loads(row[0]):
            for item in section["items"]:
                if item["id"]==rid and item["kind"] in ("playlist","artist","category"):
                    return item
    return None
