"""Metadata-only process adapter for the isolated album catalog executable."""
import json
import os
import re
import subprocess
import threading

BINARY="/opt/musicxstudio/album-catalog/album-catalog"
ADMISSION=threading.BoundedSemaphore(2)
PLATFORMS=("wy","tx","kg","kw")

def search(platform,keyword,page,limit):
    if platform not in PLATFORMS or not keyword.strip() or len(keyword)>128 or not 1<=page<=100 or not 1<=limit<=100:
        raise ValueError("invalid album request")
    if not ADMISSION.acquire(blocking=False):raise ValueError("album catalog busy")
    try:
        result=subprocess.run([os.environ.get("STUDIO_ALBUM_BINARY",BINARY),platform,keyword,str(page),str(limit)],
            stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=48,check=True)
        if len(result.stdout)>4_000_000:raise ValueError("album response too large")
        rows=json.loads(result.stdout)
        if not isinstance(rows,list) or len(rows)>limit:raise ValueError("invalid album response")
        for row in rows:
            if row.get("source")!=platform or not row.get("title") or not row.get("artist") or not row.get("album") or not row.get("albumID") or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}",str(row.get("sourceID",""))):
                raise ValueError("invalid album identity")
            if platform=="kg" and (not str(row["sourceID"]).isdigit() or not re.fullmatch(r"[A-Fa-f0-9]{32}",row.get("hash",""))):
                raise ValueError("invalid Kugou album track")
        return rows
    except (subprocess.SubprocessError,OSError) as exc:
        raise ValueError("album catalog unavailable") from exc
    finally:
        ADMISSION.release()
