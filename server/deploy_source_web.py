#!/usr/bin/env python3
"""Deploy only the tested source inventory management UI. Run as root."""
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import urllib.request
import urllib.error

ROOT = Path("/opt/musicxstudio/server")
API = "https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"
FILES = {
    "app.py": ("1477037566018a9f3f9514d98413fd107f20564f", "5be9980cf36d776b751516ad638737a90dea76d8"),
    "admin.html": ("b5930fe023cd63ea1be511416e1769e5c76a1bfa", "d45a45f0526b8a0c7babe275bbbd19e7f090555b"),
    "admin.js": ("4cd85b9f862bf3e4303bfd7d7912d977ba1980a7", "e98e083c3d7dc67917606b7e73cf13aad9acecce"),
    "lx_store.py": ("ed260af815664e1f81ad4f24bb94c6956f4ff6e4", "2db46752c084cb5de291c78b80d706638bb42a34"),
}
def gitsha(b):
    return hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()

def fetch(sha):
    req=urllib.request.Request(API+sha,headers={"Accept":"application/vnd.github+json","User-Agent":"MusicX-Source-Web-Deploy"})
    with urllib.request.urlopen(req,timeout=45) as r:
        data=json.load(r)
    body=base64.b64decode(data["content"])
    if gitsha(body)!=sha:
        raise RuntimeError("download hash mismatch")
    return body

def replace(path,body,st):
    fd,tmp=tempfile.mkstemp(prefix=".source-web-",dir=ROOT)
    try:
        with os.fdopen(fd,"wb") as f:
            f.write(body)
            f.flush()
            os.fsync(f.fileno())
            os.fchown(f.fileno(),st.st_uid,st.st_gid)
            os.fchmod(f.fileno(),st.st_mode & 0o777)
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

def restart():
    subprocess.run(["systemctl","restart","musicxstudio"],check=True,timeout=45)

def code(path):
    try:
        with urllib.request.urlopen("http://127.0.0.1:8734"+path,timeout=3) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code

def healthy():
    for _ in range(20):
        try:
            if code("/api/v1/home")==200 and code("/admin")==401 and code("/admin/sources")==401:
                return True
        except OSError:
            pass
        time.sleep(1)
    return False

def main():
    if os.geteuid()!=0:
        raise RuntimeError("root required")
    subprocess.run(["systemctl","is-active","--quiet","musicxstudio"],check=True)
    if not healthy():
        raise RuntimeError("baseline health check failed; unchanged")
    before={}
    incoming={}
    for name,(old,new) in FILES.items():
        p=ROOT/name
        if p.is_symlink() or not p.is_file():
            raise RuntimeError("unexpected file: "+name)
        body=p.read_bytes()
        if gitsha(body) not in (old,new):
            raise RuntimeError("local revision mismatch: "+name+" "+gitsha(body)+"; unchanged")
        before[name]=(body,p.stat())
        incoming[name]=fetch(new)
        if name.endswith(".py"):
            compile(incoming[name],name,"exec")
    if all(before[n][0]==incoming[n] for n in FILES):
        print("SOURCE_WEB_ALREADY_DEPLOYED")
        return
    backup=Path(tempfile.mkdtemp(prefix="musicx-source-web-",dir="/root"))
    for name in FILES:
        shutil.copy2(ROOT/name,backup/name)
    print("BACKUP",backup,flush=True)
    node=shutil.which("node")
    if node:
        with tempfile.NamedTemporaryFile(suffix=".js") as f:
            f.write(incoming["admin.js"])
            f.flush()
            subprocess.run([node,"--check",f.name],check=True)
    changed=[]
    try:
        for name in FILES:
            if before[name][0]!=incoming[name]:
                changed.append(name)
                replace(ROOT/name,incoming[name],before[name][1])
        restart()
        if not healthy():
            raise RuntimeError("post-deploy health check failed")
    except BaseException:
        for name in reversed(changed):
            replace(ROOT/name,*before[name])
        restart()
        print("SOURCE_WEB_ROLLED_BACK",healthy(),flush=True)
        raise
    print("SOURCE_WEB_DEPLOY_OK",flush=True)

if __name__=="__main__":
    main()
