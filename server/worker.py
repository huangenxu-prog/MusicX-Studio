"""Run once from the systemd timer. All remote I/O happens outside write transactions."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import closing
import fcntl
import getpass
import hashlib
import json
import os
from pathlib import Path
import secrets
import sqlite3
import time

from . import catalog as cat
from .providers import collect
from .detail import fill


def collection_intervals(db):
    # Visible drafts are prefetched for preview; hidden-only feeds do not run.
    intervals={}
    for c in cat.configs(db,"active")+cat.configs(db,"draft"):
        if not c["enabled"]:
            continue
        for feed in cat.eligible(c):
            intervals[feed]=min(intervals.get(feed,720),c["hours"])
    return intervals


def tick(db):
    now=int(time.time())
    intervals=collection_intervals(db)
    def update_platform(p):
        for pair in due:
            if pair[0]!=p:
                continue
            try:
                yield pair,collect(*pair),None
            except Exception as e:
                yield pair,None,f"{type(e).__name__}: {str(e)[:180]}"
            time.sleep(0.5)
    due=[]
    for pair,hours in intervals.items():
        row=db.execute("SELECT attempt,error FROM health WHERE platform=? AND feed=?",pair).fetchone()
        if not row or now-row[0]>=(min(hours*3600,1800) if row[1] else hours*3600):
            due.append(pair)
    with ThreadPoolExecutor(max_workers=2) as workers:
        jobs=[workers.submit(list,update_platform(p)) for p in sorted({p for p,_ in due})]
        for job in as_completed(jobs):
            for (p,f),items,error in job.result():
                if error is None:
                    try:
                        with db:
                            cat.ingest(db,p,f,items)
                            db.execute("INSERT OR REPLACE INTO health VALUES(?,?,?,?,NULL)",(p,f,now,now))
                    except (ValueError,KeyError,TypeError) as e:
                        error=str(e)[:180]
                if error:
                    with db:
                        db.execute("""INSERT INTO health VALUES(?,?,?,NULL,?) ON CONFLICT(platform,feed)
                        DO UPDATE SET attempt=excluded.attempt,error=excluded.error""",(p,f,now,error))
                print(p,f,error or "ok",flush=True)
    with db:
        db.execute("BEGIN IMMEDIATE")
        cat.release(db)


def refresh_details(db):
    row=db.execute("SELECT body FROM release ORDER BY id DESC LIMIT 1").fetchone()
    if not row:
        return
    due={}
    for section in json.loads(row[0]):
        if section["type"].startswith("home_"):continue  # new shelves load on demand
        for item in section["items"]:
            if item["kind"] not in ("artist","playlist","category"):
                continue
            cached=db.execute("SELECT checked FROM detail WHERE id=?",(item["id"],)).fetchone()
            if not cached or time.time()-cached[0]>86400:
                due[item["id"]]=item
    # Bound network load; oldest entries first, including previously failed lookups.
    def age(rid):
        row=db.execute("SELECT checked FROM detail WHERE id=?",(rid,)).fetchone()
        return row[0] if row else 0
    for rid in sorted(due,key=age)[:32]:
        fill(db,due[rid])
        time.sleep(0.5)


def backup(db,directory):
    directory.mkdir(exist_ok=True,parents=True)
    target=directory/time.strftime("studio-%Y%m%d.db",time.gmtime())
    tmp=target.with_suffix(".tmp")
    with closing(sqlite3.connect(tmp)) as dest:
        db.backup(dest)
        if dest.execute("PRAGMA integrity_check").fetchone()[0]!="ok":
            raise ValueError("backup integrity check failed")
    os.replace(tmp,target)
    for old in sorted(directory.glob("studio-????????.db"))[:-14]:
        old.unlink()


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("command",choices=["init","tick","auth","backup","restore"])
    parser.add_argument("path",nargs="?")
    args=parser.parse_args()
    if args.command=="auth":
        password=getpass.getpass("管理员密码（至少 14 个可打印 ASCII 字符）: ")
        if len(password)<14 or not password.isascii() or not password.isprintable() or password!=getpass.getpass("再次输入: "):
            raise SystemExit("密码格式不符或两次输入不一致")
        salt=secrets.token_bytes(16)
        print("STUDIO_AUTH="+salt.hex()+"."+hashlib.scrypt(password.encode(),salt=salt,n=16384,r=8,p=1).hex())
        return
    path=Path(os.environ.get("STUDIO_DB","state/studio.db"))
    path.parent.mkdir(parents=True,exist_ok=True)
    with path.with_suffix(".lock").open("a") as lock:
        try:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            return
        with closing(cat.connect(path)) as db:
            if args.command=="restore":
                if not args.path or not Path(args.path).is_file():
                    raise SystemExit("请选择有效备份")
                with closing(sqlite3.connect(Path(args.path).resolve().as_uri()+"?mode=ro",uri=True)) as src:
                    if src.execute("PRAGMA integrity_check").fetchone()[0]!="ok":
                        raise ValueError("invalid backup")
                    src.execute("SELECT body,config FROM release LIMIT 1")
                    backup(db,path.parent/"before-restore")
                    src.backup(db)
            else:
                cat.init(db)
                if args.command=="tick":
                    tick(db)
                    refresh_details(db)
                    from .hot_search import refresh as refresh_hot_search
                    try: refresh_hot_search(db)
                    except (OSError,ValueError,KeyError,TypeError,sqlite3.Error): print("HOT_SEARCH_REFRESH_FAILED",flush=True)
                if args.command in ("tick","backup"):
                    directory=path.parent/"backups"
                    if args.command=="backup" or not (directory/time.strftime("studio-%Y%m%d.db",time.gmtime())).exists():
                        backup(db,directory)


if __name__=="__main__":
    main()
