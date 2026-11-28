"""Local LX playback worker. Native-authorized NetEase tracks only for initial rollout."""
import hashlib,json,os,pathlib,pwd,shutil,socketserver,sqlite3,subprocess,tempfile,threading,socket,sys,grp,re
from urllib.parse import urlsplit, urlunsplit
from time import monotonic
import traceback

def event(stage, **fields):
    print(json.dumps({'lx_stage':stage,**fields},ensure_ascii=False),flush=True)

from .lx_live_probe import Broker, music_info, resolve_script, check_candidate
from .engine_contract import Result, Status, valid_result
from .lx_dispatch import eligible_sources, first_verified, bundled_sources
from .playback import authorized_url, verify_https
from .playback_probe import native_request

def resolve_one(db,bundle,track_id,fingerprint, *, timeout=16, info=None):
    root=pathlib.Path(__file__).resolve().parent.parent
    user=pwd.getpwnam("nobody")
    node=shutil.which("node")
    runuser=shutil.which("runuser") or "/usr/sbin/runuser"
    unshare=shutil.which("unshare") or "/usr/bin/unshare"
    if not node:
        raise SystemExit("Node executable not found")
    with sqlite3.connect(pathlib.Path(db).resolve().as_uri()+"?mode=ro",uri=True) as conn:
        row=conn.execute("SELECT source.metadata,script.body FROM source JOIN script USING(fingerprint) WHERE fingerprint=?",(fingerprint,)).fetchone()
    if row:
        raw,body=row
        name=json.loads(raw)["name"]
    else:
        bundled=bundled_sources(db).get(fingerprint)
        if not bundled:
            event("source_missing", fingerprint=fingerprint[:12])
            return None
        meta,body=bundled
        name=meta["name"]
    if info is None:info=music_info(track_id)
    if hashlib.sha256(body).hexdigest()!=fingerprint:
        event("hash_mismatch", fingerprint=fingerprint[:12])
        return None
    with tempfile.TemporaryDirectory(prefix="studio-live-") as tmp:
        work=pathlib.Path(tmp)
        work.chmod(0o711)
        for filename,data in [("bundle.js",bundle.read_bytes()),("probe.mjs",(root/"lx-engine/probe-live.mjs").read_bytes()),("source.js",body)]:
            p=work/filename
            p.write_bytes(data)
            p.chmod(0o600)
            os.chown(p,user.pw_uid,user.pw_gid)
        sock=work/"broker.sock"
        with Broker(sock) as broker:
            sock.chmod(0o600)
            os.chown(sock,user.pw_uid,user.pw_gid)
            thread=threading.Thread(target=broker.serve_forever,daemon=True)
            thread.start()
            try:
                proc=subprocess.run([unshare,"--net","--",runuser,"-u","nobody","--",node,str(work/"probe.mjs"),str(work/"bundle.js"),str(work/"source.js"),str(sock)],
                    input=json.dumps({"name":name,"source":"wy","quality":"128k","musicInfo":info,"returnURL":True,"compatibilityProbe":True}),
                    text=True,capture_output=True,timeout=timeout,cwd=work,env={"PATH":os.defpath,"LANG":"C.UTF-8"})
                result=json.loads(proc.stdout) if proc.returncode==0 else {"status":"worker_failed","exit":proc.returncode}
            except subprocess.TimeoutExpired:
                result={"status":"timeout"}
            except (OSError,ValueError):
                result={"status":"worker_failed"}
            finally:
                broker.shutdown()
            with broker.lock:
                result["broker_statuses"]=dict(broker.statuses)

    event("source_result",fingerprint=fingerprint[:12],status=result.get("status"),failure=result.get("failure"),exit=result.get("exit"),broker=result.get("broker_statuses"),ms=result.get("ms"))
    if result.get("status")!="candidate":return None
    url=result.get("url")
    if not isinstance(url,str):
        event("candidate_invalid",fingerprint=fingerprint[:12])
        return None
    u=urlsplit(url)
    if u.scheme not in ("http","https") or u.username or u.password or u.port not in (None,80 if u.scheme=="http" else 443) or not (u.hostname or "").endswith((".music.126.net",".music.163.com")):
        event("candidate_rejected",fingerprint=fingerprint[:12])
        return None
    url=urlunsplit(("https",u.hostname,u.path,u.query,""))
    return {"url":url,"resolved_source":"wy","track_id":track_id,"provider":"studio-lx","source_name":name,"bitrate":128000,"expires_in":30}

def exception_details(exc):
    frame=traceback.extract_tb(exc.__traceback__)[-1]
    return {"error":type(exc).__name__,"file":os.path.basename(frame.filename),"line":frame.lineno,
            "sqlite_error":getattr(exc,"sqlite_errorname",None),"errno":getattr(exc,"errno",None)}

def log_source_error(fp,exc):
    event("source_exception",fingerprint=fp[:12],**exception_details(exc))

def logged_verify(result):
    try:
        ok=verify_https(result)
        event("head_check",ok=bool(ok))
        return ok
    except Exception as exc:
        event("head_check",ok=False,error=type(exc).__name__)
        return False

def resolve_platform(db,bundle,platform,song,quality,fingerprints,item=None):
    """Use the same isolated LX runtime as acceptance, with exact catalog identity."""
    if platform not in ("tx","kw","kg") or quality!="128k" or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}",song):
        return None
    from .lx_metadata_integration import enrich, read_only
    from .lx_metadata_collect import CACHE
    from contextlib import closing
    # The API reads the live WAL database in its own service sandbox.
    # Do not reopen that database inside the read-only root worker.
    if not isinstance(item,dict) or item.get("source")!=platform or str(item.get("sourceID"))!=song:
        return None
    try:
        with closing(read_only(CACHE)) as cache:
            info,_=enrich(platform,song,item,cache)
    except (OSError,sqlite3.Error):
        info,_=enrich(platform,song,item,None)
    if platform=="tx" and not (info.get("songId") and info.get("strMediaMid")):return None
    if platform=="kg" and not info.get("hash"):return None
    with closing(read_only(db)) as conn:
        rows={fp:(json.loads(meta),body) for fp,meta,body in conn.execute(
            "SELECT source.fingerprint,source.metadata,script.body FROM source JOIN script USING(fingerprint)")}
    rows.update(bundled_sources(db))
    sources=eligible_sources(db,fingerprints,platform)
    def attempt(fp):
        meta,body=rows[fp]
        result=resolve_script(body,dict(meta,fingerprint=fp),info,platform,quality,bundle=bundle)
        if result.get("status")!="candidate":
            event("source_result",platform=platform,fingerprint=fp[:12],status=result.get("status"),failure=result.get("failure"))
            return None
        verified=check_candidate(result)
        head=result.get("head_checks",{}).get("https",{})
        # Generic binary MIME is a transport candidate, not verified audio.
        # AVPlayer must confirm decoding; do not fetch audio in the server.
        binary=(platform=="kw" and head.get("status") in (200,206)
                and head.get("mime")=="application/octet-stream"
                and head.get("bytes",0)>0 and head.get("accept_ranges") is True)
        if not (verified or binary):return None
        u=urlsplit(result["url"])
        url=urlunsplit(("https",u.hostname,u.path,u.query,""))
        if not valid_result(Result(Status.OK,url,quality,30)):return None
        event("source_result",platform=platform,fingerprint=fp[:12],status="head_verified" if verified else "binary_candidate")
        return dict(url=url,track_id=song,resolved_source=platform,quality=quality,expires_in=30,
                    provider="studio-lx",source_name=meta["name"],media_verified=verified)
    return first_verified(sources,attempt,lambda result:True,budget=12,on_error=log_source_error)


class LocalHandler(socketserver.StreamRequestHandler):
    def handle(self):
        self.request.settimeout(3)
        result=None
        started=monotonic()
        stage="request"
        try:
            raw=self.rfile.readline(8193)
            request=json.loads(raw)
            song=request["track_id"]
            platform=request.get("platform","wy")
            if platform!="wy":
                stage="platform_dispatch"
                result=resolve_platform(self.server.db,self.server.bundle,platform,song,request.get("quality","128k"),
                                        self.server.fingerprints or (self.server.fingerprint,),request.get("music_info"))
                event("request_done",platform=platform,ok=bool(result),ms=round((monotonic()-started)*1000))
                self.wfile.write(json.dumps(result).encode()+b"\n")
                return
            if not isinstance(song,str) or not song.isascii() or not song.isdecimal() or not 1<=len(song)<=19:raise ValueError()
            # Do not treat an entitlement denial as a reason to try another provider.
            stage="native_check"
            native=native_request(song)
            authorized=authorized_url(native,song)
            row=next((r for r in native.get("data",[]) if str(r.get("id"))==song),{}) if isinstance(native,dict) else {}
            event("native_check",allowed=bool(authorized),code=row.get("code") if type(row.get("code")) is int else None,fee=row.get("fee") if type(row.get("fee")) is int else None)
            if authorized:
                stage="dispatch"
                fingerprints=getattr(self.server,"fingerprints",())
                if fingerprints:
                    sources=eligible_sources(self.server.db,fingerprints,"wy")
                    event("dispatch",sources=[fp[:12] for fp in sources])
                    stage="catalog_metadata"
                    info=request.get("music_info")
                    if info is None:info=music_info(song)
                    if not isinstance(info,dict) or str(info.get("songmid"))!=song:raise ValueError("invalid metadata")
                    event("catalog_metadata",ok=True,fields=sorted(info))
                    stage="dispatch"
                    result=first_verified(sources,lambda fp: resolve_one(self.server.db,self.server.bundle,song,fp,timeout=9,info=info),logged_verify,on_error=log_source_error)
                else:
                    result=resolve_one(self.server.db,self.server.bundle,song,self.server.fingerprint)
                    if result and not logged_verify(result):result=None
        except Exception as exc:
            event("request_error",phase=stage,**exception_details(exc))
            result=None
        event("request_done",ok=bool(result),ms=round((monotonic()-started)*1000))
        try:self.wfile.write(json.dumps(result).encode()+b"\n")
        except OSError:pass

def main():
    db,bundle,sock,fingerprint=sys.argv[1:5]
    fingerprints=tuple(dict.fromkeys(fingerprint.split(",")))
    if os.geteuid()!=0 or not 1<=len(fingerprints)<=10 or any(len(fp)!=64 or any(c not in "0123456789abcdef" for c in fp) for fp in fingerprints):raise SystemExit("Invalid worker configuration")
    p=pathlib.Path(sock)
    if p.exists():p.unlink()
    with socketserver.UnixStreamServer(sock,LocalHandler) as server:
        server.db=db
        server.bundle=pathlib.Path(bundle)
        server.fingerprint=fingerprints[0]
        server.fingerprints=fingerprints if len(fingerprints)>1 else ()
        os.chown(sock,0,grp.getgrnam("musicxstudio").gr_gid)
        os.chmod(sock,0o660)
        server.serve_forever()

def resolve_local(song_id,path="/run/musicxstudio-lx/resolve.sock"):
    try:
        with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
            s.settimeout(19)
            s.connect(path)
            s.sendall(json.dumps({"track_id":song_id}).encode()+b"\n")
            with s.makefile("rb") as f:
                result=json.loads(f.readline(8193))
            return result if isinstance(result,dict) and result.get("track_id")==song_id else None
    except (OSError,ValueError,TypeError):return None

if __name__=="__main__":main()
