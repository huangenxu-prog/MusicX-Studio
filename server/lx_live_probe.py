"""One-shot live LX diagnostic for operator-authorized imported sources.

The original JS executes unprivileged in a network namespace; only the
metadata broker has internet access. Print status/host, never source secrets
or signed playback URLs. Does not modify production settings or audio files.
"""
import hashlib
import json
import os
import pathlib
import pwd
import shutil
import socketserver
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlsplit, urlunsplit
from .lx_request_adapter import request_lx
from .lx_metadata_response import RejectedResponse

def music_info(track_id, platform='wy', catalog_path=None):
    path=pathlib.Path(catalog_path or os.environ.get('STUDIO_DB','/var/lib/musicxstudio/studio.db')).resolve()
    with sqlite3.connect(path.as_uri()+'?mode=ro',uri=True) as conn:
        row=conn.execute("SELECT payload FROM variant WHERE platform=? AND kind='song' AND original=?",(platform,track_id)).fetchone()
    if not row:
        raise ValueError('Track is not present in catalog')
    item=json.loads(row[0])
    return {'songmid':track_id,'id':track_id,'musicId':track_id,'name':item.get('title') or '',
            'singer':item.get('artist') or '', 'albumName':item.get('album') or '',
            'interval':int(item.get('duration') or 0),'hash':item.get('hash') or track_id,'albumId':item.get('albumID') or ''}


class Broker(socketserver.ThreadingUnixStreamServer):
    daemon_threads=True
    block_on_close=False

    def __init__(self,path, *, allow_http=False, timeout_cap=5, upstream_compare=False):
        self.allow_http=allow_http
        self.timeout_cap=timeout_cap
        self.upstream_compare=upstream_compare
        self.remaining=24
        self.lock=threading.Lock()
        self.statuses={}
        self.response_shapes={}
        self.request_shapes={}
        self.trace=[]
        super().__init__(str(path),Handler)

    def count(self,key):
        with self.lock:
            self.statuses[key]=self.statuses.get(key,0)+1

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        self.request.settimeout(self.server.timeout_cap+2)
        with self.server.lock:
            allowed=self.server.remaining>0
            if allowed:self.server.remaining-=1
        started=time.monotonic()
        trace={}
        result={"ok":False,"error":"request_limit"}
        if allowed:
            try:
                line=self.rfile.readline(131073)
                if len(line)>131072 or not line.endswith(b"\n"):
                    raise ValueError("request length")
                opts=json.loads(line)
                if not isinstance(opts,dict):
                    raise ValueError("request options")
                scheme=urlsplit(str(opts.get("url",""))).scheme.lower()
                scheme=scheme if scheme in ("http","https") else "other"
                method=str(opts.get("method") or "GET").upper()
                method=method if method in ("GET","POST","HEAD","PUT","PATCH","DELETE","OPTIONS") else "other"
                key=scheme+":"+method
                parsed=urlsplit(str(opts.get("url","")))
                host=parsed.hostname or ""
                trace={"scheme":scheme,"method":method,"host":host if len(host)<=253 else "invalid","requested_timeout_ms":opts.get("timeout") if type(opts.get("timeout")) in (int,float) else None}
                with self.server.lock:
                    self.server.request_shapes[key]=self.server.request_shapes.get(key,0)+1
                value=request_lx(opts,allow_http=self.server.allow_http,timeout_cap=self.server.timeout_cap,redirect_budget=5 if self.server.upstream_compare else 0,upstream_defaults=self.server.upstream_compare)
                self.server.count("http_"+str(value["statusCode"]))
                body=value.get("body")
                shape=type(body).__name__
                if isinstance(body,dict):
                    code=body.get("code",body.get("status"))
                    if type(code) is int and -100000<=code<=100000:
                        shape+=":code="+str(code)
                with self.server.lock:
                    self.server.response_shapes[shape]=self.server.response_shapes.get(shape,0)+1
                trace.update(status=value["statusCode"],shape=shape)
                result={"ok":True,"result":value}
            except RejectedResponse as exc:
                # These messages are fixed local policy categories, not upstream response content.
                detail=str(exc)
                safe={"invalid URL","unsupported request","endpoint not approved","address not public","binary or multipart not supported","invalid request body","non-metadata response","unsupported encoding","response too large","response length mismatch","invalid JSON","plaintext credential header"}
                result={"ok":False,"error":"metadata_rejected:"+detail if detail in safe else "metadata_rejected"}
            except TimeoutError:
                result={"ok":False,"error":"network_timeout"}
            except (OSError,ValueError,TypeError,KeyError,AttributeError):
                result={"ok":False,"error":"request_failed"}
            except Exception:
                result={"ok":False,"error":"broker_error"}
        if not result["ok"]:
            self.server.count(result["error"])
            trace["error"]=result["error"]
        trace["ms"]=round((time.monotonic()-started)*1000)
        with self.server.lock:
            self.server.trace.append(trace)
        try:
            self.wfile.write(json.dumps(result,ensure_ascii=False).encode()+b"\n")
        except OSError:
            pass


def resolve_script(body, meta, info, platform, quality="128k", *, bundle=None):
    """Reuse the LX preload and isolated metadata broker; never fetch media."""
    if os.geteuid()!=0:
        raise PermissionError("isolated worker requires root supervisor")
    if hashlib.sha256(body).hexdigest()!=meta["fingerprint"]:
        return {"status":"hash_mismatch"}
    root=pathlib.Path(__file__).resolve().parent.parent
    bundle=pathlib.Path(bundle or "/opt/musicxstudio/lx/engine.js")
    user=pwd.getpwnam("nobody")
    node=shutil.which("node")
    if not node:
        raise RuntimeError("Node executable not found")
    runuser=shutil.which("runuser") or "/usr/sbin/runuser"
    unshare=shutil.which("unshare") or "/usr/bin/unshare"
    with tempfile.TemporaryDirectory(prefix="studio-live-") as tmp:
        work=pathlib.Path(tmp)
        work.chmod(0o711)
        for name,data in [("bundle.js",bundle.read_bytes()),("probe.mjs",(root/"lx-engine/probe-live.mjs").read_bytes()),("source.js",body)]:
            file=work/name
            file.write_bytes(data)
            file.chmod(0o600)
            os.chown(file,user.pw_uid,user.pw_gid)
        sock=work/"broker.sock"
        with Broker(sock,allow_http=platform in ("kw","wy"),timeout_cap=12,upstream_compare=True) as broker:
            sock.chmod(0o600)
            os.chown(sock,user.pw_uid,user.pw_gid)
            thread=threading.Thread(target=broker.serve_forever,daemon=True)
            thread.start()
            try:
                proc=subprocess.run([unshare,"--net","--",runuser,"-u","nobody","--",node,str(work/"probe.mjs"),str(work/"bundle.js"),str(work/"source.js"),str(sock)],
                    input=json.dumps({"name":meta["name"],"source":platform,"quality":quality,
                                      "musicInfo":info,"returnURL":True,"compatibilityProbe":True,"brokerTimeoutMs":14000}),
                    text=True,capture_output=True,timeout=28,cwd=work,
                    env={"PATH":os.defpath,"LANG":"C.UTF-8"})
                result=json.loads(proc.stdout) if proc.returncode==0 else {"status":"worker_failed","exit":proc.returncode}
            except subprocess.TimeoutExpired:
                result={"status":"timeout"}
            except (OSError,ValueError):
                result={"status":"worker_failed"}
            finally:
                broker.shutdown()
            with broker.lock:
                result["broker_statuses"]=dict(broker.statuses)
                result["request_failures"]=[{k:r[k] for k in ("scheme","method","error") if k in r}
                                            for r in broker.trace if "error" in r]
    return result

def check_candidate(result):
    """Record HTTPS verification separately from the original HTTP transport."""
    url=result.get("url")
    if result.get("status")!="candidate" or not isinstance(url,str):
        return False
    checks={}
    result["head_checks"]=checks
    try:
        u=urlsplit(url)
        if u.scheme not in ("http","https") or not u.hostname or u.username or u.password or u.port not in (None,80 if u.scheme=="http" else 443) or u.fragment:
            checks["https"]={"error":"invalid_url"}
            return False
        target=urlunsplit(("https",u.hostname,u.path,u.query,"")) if u.scheme=="http" else url
    except ValueError:
        checks["https"]={"error":"invalid_url"}
        return False
    def head(label,target,allow_http=False):
        try:
            reply=request_lx({"url":target,"method":"HEAD"},allow_http=allow_http,
                             redirect_budget=0 if allow_http else 3,upstream_defaults=True)
            mime=reply["headers"].get("content-type","").split(";",1)[0].lower()
            checks[label]={"status":reply["statusCode"],"mime":mime[:80]}
            length=reply["headers"].get("content-length","")
            if length.isdecimal() and len(length)<=15:
                checks[label]["bytes"]=int(length)
            checks[label]["accept_ranges"]=reply["headers"].get("accept-ranges","").lower()=="bytes"
            return reply["statusCode"] in (200,206) and mime.startswith("audio/")
        except (OSError,ValueError,TypeError,KeyError,AttributeError,RejectedResponse) as exc:
            checks[label]={"error":type(exc).__name__}
            return False
    if head("https",target):
        return True
    if u.scheme=="http":
        # Do not send signed query parameters or credentials in plaintext.
        if u.query:
            checks["http"]={"status":"not_checked_signed_or_query_url"}
        else:
            checks["http_verified"]=head("http",url,allow_http=True)
    return False


def main():
    if os.geteuid()!=0:
        raise SystemExit("Run as root to isolate the diagnostic worker")
    if len(sys.argv) not in (4,5):
        raise SystemExit("Usage: python3 -m server.lx_live_probe DATABASE BUNDLE NETEASE_ID [SOURCE_NAME_SUBSTRING]")
    root=pathlib.Path(__file__).resolve().parent.parent
    db=pathlib.Path(sys.argv[1]).resolve()
    bundle=pathlib.Path(sys.argv[2]).resolve()
    track_id=sys.argv[3]
    platform=os.environ.get("STUDIO_LX_PROBE_PLATFORM","wy")
    if platform not in ("wy","kw","kg","tx"):
        raise SystemExit("Unsupported catalog platform")
    if track_id=="auto":
        path=pathlib.Path(os.environ.get("STUDIO_DB","/var/lib/musicxstudio/studio.db")).resolve()
        with sqlite3.connect(path.as_uri()+"?mode=ro",uri=True) as conn:
            row=conn.execute("SELECT original FROM variant WHERE platform=? AND kind='song' ORDER BY original LIMIT 1",(platform,)).fetchone()
        if not row:raise SystemExit("No catalog sample for platform")
        track_id=row[0]
    if not track_id or len(track_id)>256 or (platform=="wy" and not track_id.isdecimal()):
        raise SystemExit("Invalid catalog ID")
    match=sys.argv[4] if len(sys.argv)==5 else ""
    info=music_info(track_id,platform)
    print(json.dumps({"platform":platform,"track_id":track_id,"metadata_fields":[k for k,v in info.items() if v]},ensure_ascii=False),flush=True)
    user=pwd.getpwnam("nobody")
    node=shutil.which("node")
    runuser=shutil.which("runuser") or "/usr/sbin/runuser"
    unshare=shutil.which("unshare") or "/usr/bin/unshare"
    if not node:
        raise SystemExit("Node executable not found")
    with sqlite3.connect(db.as_uri()+"?mode=ro",uri=True) as conn:
        rows=conn.execute("SELECT source.metadata,script.body FROM source JOIN script USING(fingerprint)").fetchall()
    if os.environ.get("STUDIO_LX_PROBE_BUILTINS")=="1":
        bundled=json.loads((root/"MusicX/Resources/BundledLXSources.json").read_text(encoding="utf-8"))
        for entry in bundled:
            body=entry["contents"].encode("utf-8")
            meta={"name":entry["name"],"fingerprint":entry["sha256"],"id":entry["id"]}
            rows.append((json.dumps(meta),body))
    for raw,body in rows:
        meta=json.loads(raw)
        if os.environ.get("STUDIO_LX_PROBE_BUILTINS_ONLY")=="1" and not meta.get("id","").startswith("builtin-"):
            continue
        name=meta["name"]
        if match not in name:continue
        if hashlib.sha256(body).hexdigest()!=meta["fingerprint"]:
            print(json.dumps({"name":name,"status":"hash_mismatch"},ensure_ascii=False),flush=True)
            continue
        with tempfile.TemporaryDirectory(prefix="studio-live-") as tmp:
            work=pathlib.Path(tmp)
            work.chmod(0o711)
            for filename,data in [("bundle.js",bundle.read_bytes()),("probe.mjs",(root/"lx-engine/probe-live.mjs").read_bytes()),("source.js",body)]:
                p=work/filename
                p.write_bytes(data)
                p.chmod(0o600)
                os.chown(p,user.pw_uid,user.pw_gid)
            sock=work/"broker.sock"
            with Broker(sock,allow_http=os.environ.get('STUDIO_LX_PROBE_HTTP')=='1',timeout_cap=12,upstream_compare=os.environ.get('STUDIO_LX_UPSTREAM_COMPARE')=='1') as broker:
                sock.chmod(0o600)
                os.chown(sock,user.pw_uid,user.pw_gid)
                thread=threading.Thread(target=broker.serve_forever,daemon=True)
                thread.start()
                try:
                    proc=subprocess.run([unshare,"--net","--",runuser,"-u","nobody","--",node,str(work/"probe.mjs"),str(work/"bundle.js"),str(work/"source.js"),str(sock)],
                        input=json.dumps({"name":name,"source":platform,"quality":"128k","musicInfo":info,"compatibilityProbe":True,"returnURL":True,"brokerTimeoutMs":14000}),
                        text=True,capture_output=True,timeout=28,cwd=work,env={"PATH":os.defpath,"LANG":"C.UTF-8"})
                    result=json.loads(proc.stdout) if proc.returncode==0 else {"status":"worker_failed","exit":proc.returncode}
                except subprocess.TimeoutExpired:
                    result={"status":"timeout"}
                except (OSError,ValueError):
                    result={"status":"worker_failed"}
                finally:
                    broker.shutdown()
                with broker.lock:
                    result["broker_statuses"]=dict(broker.statuses)
                    result["response_shapes"]=dict(broker.response_shapes)
                    result["request_shapes"]=dict(broker.request_shapes)
                    if os.environ.get("STUDIO_LX_PROBE_TRACE")=="1":
                        result["request_trace"]=list(broker.trace)
            url=result.pop("url",None)
            if result.get("status")=="candidate" and url:
                try:
                    u=urlsplit(url)
                    if u.port not in (None,80,443):
                        raise ValueError("unsupported port")
                    # Check HTTPS transport without changing the script or exposing signed URLs.
                    upgraded=urlunsplit(("https",u.hostname,u.path,u.query,""))
                    head=request_lx({"url":upgraded,"method":"HEAD"})
                    mime=head["headers"].get("content-type","").split(";",1)[0].lower()
                    result["https_head"]={"status":head["statusCode"],"audio":mime.startswith("audio/"),"mime":mime if mime in ("application/octet-stream","audio/mpeg","audio/flac","audio/mp4","audio/aac","audio/ogg","audio/x-flac") else None}
                except Exception:
                    result["https_head"]={"status":"unavailable"}
            print(json.dumps({"name":name,**result},ensure_ascii=False),flush=True)

if __name__=="__main__":
    main()
