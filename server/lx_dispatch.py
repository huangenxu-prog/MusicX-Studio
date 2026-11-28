"""Bounded concurrent selection of explicitly enabled, platform-compatible LX sources."""
from concurrent.futures import ThreadPoolExecutor, wait, FIRST_COMPLETED
import json
import hashlib
import sqlite3
from pathlib import Path
from time import monotonic

_POOL=ThreadPoolExecutor(max_workers=3,thread_name_prefix="lx-resolve")

def bundled_sources(db):
    root=Path(__file__).resolve().parent.parent
    path=root/"MusicX/Resources/BundledLXSources.json"
    if not path.is_file():return {}
    with sqlite3.connect(Path(db).resolve().as_uri()+"?mode=ro",uri=True) as conn:
        if not conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='preference'").fetchone():return {}
        prefs={key:json.loads(raw) for key,raw in conn.execute("SELECT id,metadata FROM preference")}
    result={}
    for entry in json.loads(path.read_text(encoding="utf-8")):
        pref=prefs.get(entry["id"])
        if not pref:continue
        body=entry["contents"].encode("utf-8")
        fp=hashlib.sha256(body).hexdigest()
        if fp!=entry["sha256"]:continue
        meta={**pref,"name":entry["name"],"fingerprint":fp}
        result[fp]=(meta,body)
    return result

def eligible_sources(db, fingerprints, platform):
    with sqlite3.connect(Path(db).resolve().as_uri()+"?mode=ro",uri=True) as conn:
        rows=conn.execute("SELECT source.fingerprint,source.metadata FROM source JOIN script USING(fingerprint)").fetchall()
    metadata={fp:json.loads(raw) for fp,raw in rows}
    metadata.update({fp:meta for fp,(meta,_) in bundled_sources(db).items()})
    return [fp for fp in fingerprints if fp in metadata
            and platform in metadata[fp].get("requested_platforms",[])
            and metadata[fp].get("requested_enabled",True) is not False]

def first_verified(sources, resolve, verify, *, budget=12, on_error=None):
    """Return first HEAD-verified result. No audio transfer or URL logging."""
    def attempt(fp):
        try:
            result=resolve(fp)
            return result if result and verify(result) else None
        except Exception as exc:
            if on_error is not None:on_error(fp,exc)
            return None
    deadline=monotonic()+budget
    pending={_POOL.submit(attempt,fp) for fp in tuple(sources)[:10]}
    try:
        while pending:
            remaining=deadline-monotonic()
            if remaining<=0:break
            done,pending=wait(pending,timeout=remaining,return_when=FIRST_COMPLETED)
            if not done:break
            for future in done:
                result=future.result()
                if result:return result
        return None
    finally:
        for future in pending:future.cancel()
