"""Private, inert LX backup storage. No execution, no network, no enablement."""
import json
import hashlib
import os
import sqlite3
import stat
from pathlib import Path
from .lx_inventory import inspect_backup

class PrivateSourceStore:
    def __init__(self, directory):
        self.directory = Path(directory)
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        info = self.directory.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise PermissionError("source directory must be private and owned by service")
        self.path = self.directory / "inventory.db"

    def _connect(self):
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
                raise PermissionError("source database must be private")
        finally:
            os.close(fd)
        db = sqlite3.connect(self.path, timeout=5)
        db.execute("CREATE TABLE IF NOT EXISTS source(fingerprint TEXT PRIMARY KEY, metadata TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS preference(id TEXT PRIMARY KEY, metadata TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS script(fingerprint TEXT PRIMARY KEY, body BLOB NOT NULL)")
        return db

    def import_inventory(self, raw, *, retain_scripts=False):
        # Explicit opt-in retains scripts as inert private data, never executable.
        inventory = inspect_backup(raw)
        scripts = {}
        if retain_scripts:
            for entry in json.loads(raw)["imported"]:
                body = entry["script"].encode("utf-8")
                scripts[hashlib.sha256(body).hexdigest()] = body
        db = self._connect()
        try:
            with db:
                for fingerprint, body in scripts.items():
                    db.execute("INSERT OR IGNORE INTO script VALUES (?,?)",(fingerprint,body))
                for row in inventory.imported:
                    db.execute("INSERT OR IGNORE INTO source VALUES (?,?)",
                               (row["fingerprint"],json.dumps(row,ensure_ascii=False)))
                for row in inventory.builtin_preferences:
                    db.execute("INSERT INTO preference VALUES (?,?) ON CONFLICT(id) DO UPDATE SET metadata=excluded.metadata",
                               (row["id"],json.dumps(row,ensure_ascii=False)))
        finally:
            db.close()
        return self.list_inventory()

    def has_script(self, fingerprint):
        db = self._connect()
        try:
            row = db.execute("SELECT body FROM script WHERE fingerprint=?",(fingerprint,)).fetchone()
            return bool(row and hashlib.sha256(row[0]).hexdigest() == fingerprint)
        finally:
            db.close()

    def configure(self, fingerprint, *, requested_enabled, priority):
        db = self._connect()
        try:
            with db:
                db.execute("BEGIN IMMEDIATE")
                row = db.execute("SELECT metadata FROM source WHERE fingerprint=?",(fingerprint,)).fetchone()
                if not row:
                    raise KeyError("source not found")
                meta=json.loads(row[0])
                meta["requested_enabled"]=requested_enabled
                meta["priority"]=priority
                # Runtime activation is separate from administrator preference.
                meta["enabled"]=False
                db.execute("UPDATE source SET metadata=? WHERE fingerprint=?",
                           (json.dumps(meta,ensure_ascii=False),fingerprint))
            return meta
        finally:
            db.close()

    def list_inventory(self):
        db = self._connect()
        try:
            return {"imported":[json.loads(r[0]) for r in db.execute("SELECT metadata FROM source ORDER BY rowid")],
                    "builtin_preferences":[json.loads(r[0]) for r in db.execute("SELECT metadata FROM preference ORDER BY id")]}
        finally:
            db.close()


    def stage_web(self, name, body, proposed):
        # Empty requested_platforms keeps drafts out of the existing audit.
        raw=json.dumps({"imported":[{"name":name,"script":body.decode("utf-8"),"platforms":[]}]}).encode()
        meta=dict(inspect_backup(raw).imported[0])
        meta.update(web_staged=True,proposed_platforms=proposed)
        fp=meta["fingerprint"]
        db=self._connect()
        try:
            with db:
                db.execute("BEGIN IMMEDIATE")
                if db.execute("SELECT 1 FROM source WHERE fingerprint=?",(fp,)).fetchone():
                    raise FileExistsError()
                db.execute("INSERT INTO source VALUES (?,?)",(fp,json.dumps(meta,ensure_ascii=False)))
                db.execute("INSERT INTO script VALUES (?,?)",(fp,body))
            return meta
        finally:
            db.close()

    def edit_web(self, fp, name, proposed, delete=False):
        db=self._connect()
        try:
            with db:
                db.execute("BEGIN IMMEDIATE")
                row=db.execute("SELECT metadata FROM source WHERE fingerprint=?",(fp,)).fetchone()
                if not row:
                    raise KeyError(fp)
                meta=json.loads(row[0])
                if (meta.get("web_staged") is not True or meta.get("review_required") is not True
                    or meta.get("requested_platforms") or meta.get("requested_enabled") or meta.get("enabled")):
                    raise PermissionError("not an inert web draft")
                if delete:
                    db.execute("DELETE FROM script WHERE fingerprint=?",(fp,))
                    db.execute("DELETE FROM source WHERE fingerprint=?",(fp,))
                    return {"deleted":True}
                meta.update(name=name,proposed_platforms=proposed)
                db.execute("UPDATE source SET metadata=? WHERE fingerprint=?",(json.dumps(meta,ensure_ascii=False),fp))
                return meta
        finally:
            db.close()
