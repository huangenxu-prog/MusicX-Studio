"""One-shot, network-isolated callback diagnostic of existing private scripts."""
import hashlib
import json
import os
import pathlib
import pwd
import sqlite3
import subprocess
import shutil
import sys
import tempfile

def main():
    if os.geteuid()!=0:
        raise SystemExit("Run as root to create an isolated unprivileged process")
    root=pathlib.Path(__file__).resolve().parent.parent
    db=pathlib.Path(sys.argv[1]).resolve()
    bundle=pathlib.Path(sys.argv[2]).resolve()
    track_id=sys.argv[3]
    if not track_id.isdecimal():
        raise SystemExit("Expected a NetEase catalog ID")
    user=pwd.getpwnam("nobody")
    node=shutil.which("node")
    runuser=shutil.which("runuser") or "/usr/sbin/runuser"
    unshare=shutil.which("unshare") or "/usr/bin/unshare"
    if not node:
        raise SystemExit("Node executable not found")
    with sqlite3.connect(db.as_uri()+"?mode=ro",uri=True) as conn:
        rows=conn.execute("SELECT source.metadata,script.body FROM source JOIN script USING(fingerprint)").fetchall()
    with tempfile.TemporaryDirectory(prefix="studio-lx-probe-") as tmp:
        work=pathlib.Path(tmp)
        os.chown(work,user.pw_uid,user.pw_gid)
        for name,body in [("bundle.js",bundle.read_bytes()),("probe.mjs",(root/"lx-engine/probe-imported.mjs").read_bytes())]:
            p=work/name
            p.write_bytes(body)
            p.chmod(0o600)
            os.chown(p,user.pw_uid,user.pw_gid)
        for raw,body in rows:
            meta=json.loads(raw)
            name=meta["name"]
            if hashlib.sha256(body).hexdigest()!=meta["fingerprint"]:
                print(json.dumps({"name":name,"status":"hash_mismatch"},ensure_ascii=False),flush=True)
                continue
            script=work/"source.js"
            script.write_bytes(body)
            script.chmod(0o600)
            os.chown(script,user.pw_uid,user.pw_gid)
            try:
                r=subprocess.run([unshare,"--net","--",runuser,"-u","nobody","--",node,str(work/"probe.mjs"),str(work/"bundle.js"),str(script)],
                    input=json.dumps({"source":"wy","quality":"128k","musicInfo":{"songmid":track_id,"id":track_id,"musicId":track_id}}),
                    text=True,capture_output=True,timeout=7,cwd=work,env={"PATH":os.defpath,"LANG":"C.UTF-8"})
                result=json.loads(r.stdout) if r.returncode==0 else {"status":"isolated_process_failed","exit":r.returncode,"stderr_category":("module_not_found" if "MODULE_NOT_FOUND" in r.stderr else "permission" if "Permission denied" in r.stderr else "syntax" if "SyntaxError" in r.stderr else "other")}
            except subprocess.TimeoutExpired:
                result={"status":"timeout"}
            except (OSError,ValueError):
                result={"status":"isolated_process_failed"}
            print(json.dumps({"name":name,**result},ensure_ascii=False),flush=True)

if __name__=="__main__":
    main()
