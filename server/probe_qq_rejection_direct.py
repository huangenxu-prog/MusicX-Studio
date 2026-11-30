"""Read-only playback rejection probe. Never print audio URLs, tokens or query parameters."""
import os,re,json,subprocess,sys,ipaddress
from urllib.parse import urlsplit
from pathlib import Path
pid=subprocess.check_output(["systemctl","show","musicxstudio.service","-p","MainPID","--value"],text=True).strip()
env=dict(x.split(b"=",1) for x in Path("/proc",pid,"environ").read_bytes().split(b"\0") if b"=" in x)
for key in ("STUDIO_DB","STUDIO_LX_PLAYBACK","STUDIO_LX_SOCKET"):
    if key.encode() in env:os.environ[key]=env[key.encode()].decode()
sys.path.insert(0,"/opt/musicxstudio")
from server import studio_playback as sp
from server.app import platform_playback
from fastapi import HTTPException
from urllib.parse import parse_qs, unquote
from inspect import signature
log=subprocess.check_output(["journalctl","-u","musicxstudio.service","--since","2 hours ago","--no-pager","-o","cat"],text=True,errors="replace")
paths=list(dict.fromkeys(reversed(re.findall(r'"GET (/api/v1/playback/tx/[^ ]+) HTTP/[^"]+" 503',log))))[:3]
if not paths:
    print("NO_QQ_503_ACCESS_LOG")
    sys.exit(0)
original=sp.valid_result
def audit(result):
    checks=[]
    raw=result.url
    if not isinstance(raw,str):checks.append("URL_TYPE")
    else:
        if len(raw)>4096:checks.append("URL_LENGTH")
        if any(x.isspace() for x in raw):checks.append("URL_WHITESPACE")
        try:
            u=urlsplit(raw)
            host=u.hostname or ""
            if u.scheme not in ("http","https"):checks.append("SCHEME")
            if not host or "." not in host or host.endswith((".local",".localhost",".internal",".test")):checks.append("HOST_FORMAT")
            try:ipaddress.ip_address(host)
            except ValueError:pass
            else:checks.append("IP_HOST")
            if u.username or u.password:checks.append("USERINFO")
            if u.port not in (None,80 if u.scheme=="http" else 443):checks.append("PORT")
            if u.fragment:checks.append("FRAGMENT")
        except ValueError:checks.append("URL_PARSE")
    if result.quality not in ("128k","320k","flac","flac24bit"):checks.append("QUALITY")
    if not isinstance(result.expires_in,(int,float)) or not 0<=result.expires_in<=300:checks.append("EXPIRY")
    try:ok=original(result)
    except (TypeError,ValueError):ok=False;checks.append("VALIDATOR_EXCEPTION")
    print("QQ_VALIDATION",json.dumps({"accepted":ok,"reasons":checks,"quality":result.quality if isinstance(result.quality,str) and re.fullmatch(r"[a-zA-Z0-9_-]{1,32}",result.quality) else "unknown","expiry":result.expires_in if isinstance(result.expires_in,(int,float)) else type(result.expires_in).__name__},ensure_ascii=False),flush=True)
    return original(result)
sp.valid_result=audit
for n,path in enumerate(paths,1):
    print("QQ_PROBE",n,flush=True)
    try:
        u=urlsplit(path)
        song_id=unquote(u.path.rsplit("/",1)[-1])
        params=parse_qs(u.query,keep_blank_values=True)
        allowed=signature(platform_playback).parameters
        args={k:v[-1] for k,v in params.items() if k in allowed and k not in ("platform","song_id")}
        for k,typ in (("duration",float),("song_number",int)):
            if k in args:args[k]=typ(args[k])
        response=platform_playback("tx",song_id,**args)
        print("QQ_HTTP",response.status_code,flush=True)
    except HTTPException as e:
        print("QQ_HTTP",e.status_code,flush=True)
    except Exception as e:
        print("QQ_PROBE_ERROR",type(e).__name__,flush=True)
