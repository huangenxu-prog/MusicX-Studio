"""Daily anonymous search trends, independent of playback and catalog publication."""
import json
import time
from contextlib import closing
from . import catalog as cat, providers as p

def read(db):
    # On a pre-upgrade database the client receives no hot words.
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='hot_search'").fetchone():
        return []
    row=db.execute("SELECT body FROM hot_search WHERE id=1").fetchone()
    return json.loads(row[0]) if row else []

def merge(*groups):
    seen=set();out=[]
    for i in range(max((len(x) for x in groups),default=0)):
        for group in groups:
            if i>=len(group):continue
            term=group[i]
            if not isinstance(term,str):continue
            term=term.strip()
            key=cat.norm(term)
            if not key or len(term)>64 or key in seen:continue
            seen.add(key);out.append(term)
            if len(out)==5:return out
    return out

def refresh(db):
    now=int(time.time())
    with db:
        db.execute("CREATE TABLE IF NOT EXISTS hot_search(id INTEGER PRIMARY KEY,attempt INTEGER,body TEXT)")
    row=db.execute("SELECT attempt,body FROM hot_search WHERE id=1").fetchone()
    if row and now-row[0]<86400:return read(db)
    groups=[]
    for fetch in (
        lambda:[r.get("first") for r in p.request(p.WY+"search/hot",type=1111)["result"]["hots"] if isinstance(r,dict)],
        lambda:[r.get("k") for r in p.request("https://c.y.qq.com/splcloud/fcgi-bin/gethotkey.fcg",format="json")["data"]["hotkey"] if isinstance(r,dict)],
    ):
        try:groups.append(fetch())
        except (OSError,ValueError,KeyError,TypeError,AttributeError):continue
    words=merge(*groups)
    if len(words)<5 and row and json.loads(row[1]):
        words=merge(words,json.loads(row[1]))
    with db:
        db.execute("INSERT OR REPLACE INTO hot_search VALUES(1,?,?)",(now,cat.dump(words)))
    return words
