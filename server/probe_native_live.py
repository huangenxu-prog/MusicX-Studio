"""Read-only catalog test using the staged native LX service; no audio GET or HEAD."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import time
from collections import Counter
from urllib.parse import urlsplit
from server.lx_catalog_metadata import PLATFORMS, to_anylisten
from server.lx_ipc import resolve_local
from server.engine_contract import Result, Status, valid_result

ROOT = Path(__file__).resolve().parents[1]
CATALOG = Path("/var/lib/musicxstudio/studio.db")

def samples(db, platform):
    # Prefer the same known successful catalog IDs for comparison where available.
    preferred = {"wy": ["3460493895"], "kw": ["102428", "518667940"]}.get(platform, [])
    choices = []
    for original, payload in db.execute(
        "SELECT original,payload FROM variant WHERE platform=? AND kind='song' ORDER BY original", (platform,)
    ):
        try:
            original = str(original)
            item = json.loads(payload)
            info = to_anylisten(platform, original, item)
            meta = info["meta"]
            if not info["name"] or not info["singer"]:
                continue
            if platform == "tx" and not (meta.get("songId") and meta.get("strMediaMid")):
                continue
            if platform == "kg" and not meta.get("hash"):
                continue
            choices.append((original, item, info))
        except (ValueError, TypeError, KeyError, AttributeError):
            continue
    choices.sort(key=lambda x: (preferred.index(x[0]) if x[0] in preferred else len(preferred),
                                "128k" not in x[2]["meta"]["qualitys"], x[0]))
    return choices[:2]

def main():
    counts = Counter()
    with tempfile.TemporaryDirectory(prefix="studio-native-probe-", dir="/run") as tmp:
        sock = str(Path(tmp) / "resolve.sock")
        # The bridge only forwards RPC; scripts execute in the existing reference service.
        proc = subprocess.Popen(["node", str(ROOT / "server/lx_native_worker.mjs"), sock], cwd=ROOT)
        try:
            for _ in range(100):
                if Path(sock).exists():
                    break
                if proc.poll() is not None:
                    raise RuntimeError("Native transport exited")
                time.sleep(0.1)
            else:
                raise RuntimeError("Native transport did not start")
            with sqlite3.connect(CATALOG.as_uri()+"?mode=ro", uri=True) as db:
                for platform in PLATFORMS:
                    rows = samples(db, platform)
                    if not rows:
                        counts["no_sample"] += 1
                        print(json.dumps({"platform":platform,"status":"no_sample"}), flush=True)
                    for original, item, _ in rows:
                        started = time.monotonic()
                        answer = resolve_local(original,item,path=sock,platform=platform,quality="128k")
                        if not answer:
                            status = "no_url"
                            scheme = None
                        else:
                            url = answer.get("url")
                            scheme = urlsplit(url).scheme if isinstance(url,str) else None
                            result = Result(Status.OK,url,answer.get("quality"),answer.get("expires_in",0))
                            status = "url_ok" if valid_result(result) else "url_incompatible"
                        counts[status] += 1
                        print(json.dumps({"platform":platform,"track_id":original,"title":item.get("title"),
                                          "status":status,"scheme":scheme,"ms":round((time.monotonic()-started)*1000)},
                                         ensure_ascii=False), flush=True)
            print("NATIVE_LX_LIVE_SUMMARY "+json.dumps(dict(counts)), flush=True)
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()

if __name__ == "__main__":
    main()
