"""Nine-source/four-platform acceptance matrix.

Consume the official initialization matrix. For each declared pair, test an
explicitly authorized provider/track from the local approved manifest, if
available. Never try arbitrary commercial tracks or change production.
HEAD only; actual playback remains an iOS acceptance criterion.
"""
import hashlib
import json
import os
import sys
from pathlib import Path
from .engine_contract import Status, Track
from .lx_approved_engine import ApprovedLXEngine
from .playback import verify_https

PLATFORMS=("wy","tx","kw","kg")

def manifest_path():
    value=os.environ.get("STUDIO_APPROVED_LX_MANIFEST")
    if value:
        return Path(value)
    env=Path("/etc/musicxstudio.env")
    if env.is_file():
        for line in env.read_text().splitlines():
            if line.startswith("STUDIO_APPROVED_LX_MANIFEST="):
                return Path(line.split("=",1)[1].strip().strip("'"+chr(34)))
    return None

def load_providers():
    path=manifest_path()
    if not path:
        return {}
    cfg=json.loads(path.read_text())
    result={}
    for row in cfg["providers"]:
        script=Path(row["script"]).read_bytes()
        policy=json.loads(Path(row["policy"]).read_text())
        if hashlib.sha256(script).hexdigest()!=policy["script_sha256"]:
            continue
        sid=hashlib.md5(script.decode("utf-8").strip().encode("utf-8")).hexdigest()
        engine=ApprovedLXEngine(row["name"],cfg["runner"],cfg["bundle"],row["script"],row["policy"])
        result[sid]=(engine,policy)
    return result

def run(matrix, providers):
    if len(matrix)!=9 or len({r["id"] for r in matrix})!=9:
        raise ValueError("expected nine distinct sources")
    totals={}
    enabled_pairs=0
    for row in matrix:
        result={}
        requested=row["requested"]
        if len(requested)!=len(set(requested)) or not set(requested).issubset(PLATFORMS) or set(row["platforms"])!=set(requested):
            raise ValueError("invalid saved platform scope")
        enabled_pairs+=len(requested)
        for platform in requested:
            cell=row["platforms"][platform]
            if not isinstance(cell,dict) or cell.get("status")!="declared":
                status=cell if isinstance(cell,str) else "not_declared"
            elif row["id"] not in providers:
                status="awaiting_authorized_provider"
            else:
                engine,policy=providers[row["id"]]
                samples=[]
                for key,grant in policy.get("tracks",{}).items():
                    p,sep,song=key.partition(":")
                    if sep and p==platform and song:
                        qualities=[q for q in ("128k","320k","flac","flac24bit")
                                   if q in grant.get("qualities",[]) and q in cell["qualities"]]
                        if qualities:
                            samples.append((song,qualities[0]))
                if not samples:
                    status="awaiting_authorized_sample"
                else:
                    song,quality=samples[0]
                    reply=engine.resolve(Track(platform,song,quality=quality))
                    status=reply.status.value
                    if reply.status==Status.OK:
                        try:
                            status="head_verified" if verify_https({"url":reply.url}) else "head_failed"
                        except (OSError,ValueError,TypeError,AttributeError):
                            status="head_failed"
            result[platform]=status
            totals[status]=totals.get(status,0)+1
        print(json.dumps({"source":row["name"],"init":row["initialization"],"playback":result},ensure_ascii=False),flush=True)
    print("ACCEPTANCE_SUMMARY "+json.dumps({"sources":9,"enabled_pairs":enabled_pairs,"statuses":totals,
          "device_playback_verified":0},ensure_ascii=False),flush=True)

if __name__=="__main__":
    matrix=None
    for line in sys.stdin:
        print(line.rstrip(),flush=True)
        if line.startswith("SOURCE_PLATFORM_MATRIX "):
            matrix=json.loads(line.split(" ",1)[1])
    if matrix is None:
        raise SystemExit("Official matrix missing; no playback tests performed")
    run(matrix,load_providers())
