"""Initial supplementary-shelf publication, without rebuilding existing sections."""
import fcntl
import hashlib
import json
import os
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import closing
from pathlib import Path
from . import catalog as c, home_topics as h, providers as p

def fetch_platform(platform, pairs):
    result=[]
    for pair in pairs:
        try:
            rows=p.collect(*pair)
            if not rows:raise ValueError("empty feed")
            result.append((pair,rows,None))
            print("TOPIC_FETCH",*pair,len(rows),flush=True)
        except Exception as exc:
            result.append((pair,None,type(exc).__name__))
            print("TOPIC_FETCH_FAILED",*pair,type(exc).__name__,flush=True)
        time.sleep(.5)
    return result

def initial(db):
    now=int(time.time())
    row=db.execute("SELECT body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
    if not row:raise ValueError("NO_PUBLISHED_HOME")
    oldbody,oldconfig=map(json.loads,row)
    configs={x["id"]:x for x in c.configs(db,"active")}
    draft=c.configs(db,"draft")
    order=max((x["position"] for x in list(configs.values())+draft),default=-1)+1
    planned=[]
    for kind in h.TOPICS:
        if kind in configs:
            cfg=configs[kind]
        elif db.execute("SELECT 1 FROM section WHERE id=?",(kind,)).fetchone():
            continue
        else:
            cfg=c.defaults(kind,order)
            order+=1
        if cfg["enabled"]:planned.append(cfg)
    pairs=sorted({pair for cfg in planned for pair in c.eligible(cfg)
                  if pair[1].startswith("home_") or not db.execute("SELECT 1 FROM candidate WHERE platform=? AND feed=? LIMIT 1",pair).fetchone()})
    groups={}
    with ThreadPoolExecutor(max_workers=2) as pool:
        jobs=[pool.submit(fetch_platform,platform,[pair for pair in pairs if pair[0]==platform])
              for platform in sorted({pair[0] for pair in pairs})]
        for job in as_completed(jobs):
            for pair,rows,error in job.result():groups[pair]=(rows,error)
    # Commit only after all remote I/O. Do not overwrite existing draft settings,
    # original published sections, or unrelated catalogue feeds.
    with db:
        db.execute("BEGIN IMMEDIATE")
        for cfg in planned:
            if cfg["id"] not in configs:
                raw=c.dump(cfg)
                db.execute("INSERT OR IGNORE INTO section VALUES(?,?,?)",(cfg["id"],raw,raw))
        for (platform,feed),(rows,error) in groups.items():
            if rows:
                c.ingest(db,platform,feed,rows)
                db.execute("INSERT OR REPLACE INTO health VALUES(?,?,?,?,NULL)",(platform,feed,now,now))
            elif feed.startswith("home_"):
                db.execute("""INSERT INTO health VALUES(?,?,?,NULL,?) ON CONFLICT(platform,feed)
                    DO UPDATE SET attempt=excluded.attempt,error=excluded.error""",(platform,feed,now,error))
        previous={x["id"]:x for x in oldbody}
        body=[x for x in oldbody if not x["type"].startswith("home_")]
        original=list(body)
        newconfig=[x for x in oldconfig if not x["type"].startswith("home_")]
        for cfg in planned:
            section=c.compose(db,cfg)
            if not section["items"] and previous.get(cfg["id"],{}).get("items"):
                section=previous[cfg["id"]]
            for item in section["items"]:
                tracks=item.pop("tracks",None)
                if tracks:
                    payload=c.dump(tracks)
                    key=hashlib.sha256(payload.encode()).hexdigest()
                    db.execute("INSERT OR IGNORE INTO membership VALUES(?,?)",(key,payload))
                    item["detailID"]=key
                    item["trackCount"]=len(tracks)
            body.append(section)
            newconfig.append(cfg)
            db.execute("INSERT OR REPLACE INTO refreshed VALUES(?,?)",(cfg["id"],int(time.time())))
            print("HOME_TOPIC",cfg["name"],str(len(section["items"]))+"/"+str(cfg["count"]),flush=True)
        assert body[:len(original)]==original
        db.execute("INSERT INTO release(created,body,config) VALUES(?,?,?)",(int(time.time()),c.dump(body),c.dump(newconfig)))
        print("ORIGINAL_HOME_PRESERVED",len(original),flush=True)
    print("HOME_TOPICS_INITIAL_OK",flush=True)

if __name__=="__main__":
    path=Path(os.environ.get("STUDIO_DB","state/studio.db"))
    with path.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        with closing(c.connect(path)) as db:
            initial(db)
