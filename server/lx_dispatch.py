"""Bounded concurrent selection of explicitly enabled, platform-compatible LX sources."""
from concurrent.futures import ThreadPoolExecutor, wait, FIRST_COMPLETED
import json
import sqlite3
from pathlib import Path
from time import monotonic

_POOL=ThreadPoolExecutor(max_workers=3,thread_name_prefix="lx-resolve")

def eligible_sources(db, fingerprints, platform):
    with sqlite3.connect(Path(db).resolve().as_uri()+"?mode=ro",uri=True) as conn:
        rows=conn.execute("SELECT source.fingerprint,source.metadata FROM source JOIN script USING(fingerprint)").fetchall()
    metadata={fp:json.loads(raw) for fp,raw in rows}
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
    pending={_POOL.submit(attempt,fp) for fp in tuple(sources)[:6]}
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
