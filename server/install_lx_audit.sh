#!/usr/bin/env bash
# Independent daily LX audit. No production source settings or application changes.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
base=/opt/musicxstudio-lx-audit
state=/var/lib/musicxstudio-lx-audit
report=/var/www/musicxstudio-lx-audit
account=musicxaudit
node=$(command -v node)
"$node" -e 'if(typeof WebSocket!=="function")process.exit(1)'
test -f /opt/musicxstudio-reference/anylisten/v0.12.1/index.cjs
test -r /opt/musicxstudio-reference/rpc-client/package.json
test -f /var/lib/musicxstudio/lx-private/inventory.db
test -f /var/lib/musicxstudio/studio.db
systemctl is-active --quiet musicxstudio-reference-anylisten
systemctl is-active --quiet musicxstudio-native-lx
systemctl is-active --quiet musicxstudio
exec 9>/run/musicxstudio-lx-audit-install.lock
flock -n 9
if systemctl is-active --quiet musicxstudio-lx-audit.service; then
    echo "Audit already running; retry installation after it finishes"; exit 1
fi
systemctl stop musicxstudio-lx-audit.timer 2>/dev/null || true
id "$account" >/dev/null 2>&1 || useradd --system --home-dir "$state/host" --shell /usr/sbin/nologin "$account"
install -d -m 0755 "$base" "$report"
# Production release is private to musicxref. Copy code and RPC dependencies
# into an independent, root-owned release readable only by the audit group.
for pair in "anylisten/v0.12.1:runtime" "rpc-client:rpc-client"; do
    src="/opt/musicxstudio-reference/${pair%%:*}"
    dst="$base/${pair##*:}"
    install -d -m 0750 -g "$account" "$dst"
    cp -a "$src/." "$dst/"
    chown -hR root:"$account" "$dst"
    chmod -R g+rX,o-rwx "$dst"
done
runuser -u "$account" -- test -r "$base/runtime/index.cjs"
runuser -u "$account" -- test -r "$base/rpc-client/package.json"
install -d -m 0711 "$state"
install -d -m 0750 -g "$account" "$state/input"
install -d -m 0700 -o "$account" -g "$account" "$state/host"
# Never point the diagnostic host at the production DATA_PATH or port.
if [[ ! -f "$state/host/.audit-initialized" ]]; then
python3 - "$state/host" <<'PY'
import json, os, pathlib, pwd, secrets, shutil, sqlite3, sys, stat
src=pathlib.Path("/var/lib/musicxstudio-reference-anylisten")
dst=pathlib.Path(sys.argv[1])
account=pwd.getpwnam("musicxaudit")
if dst.resolve()==src.resolve() or src.resolve() in dst.resolve().parents:
    raise SystemExit("Unsafe audit data path")
skip={"config.cjs","temp","native-signing","startup.log",".native-stage.lock"}
def clone(a,b):
    for p in a.iterdir():
        if p.name in skip or p.name.endswith((".log","-wal","-shm",".lock")) or p.is_symlink():
            continue
        q=b/p.name
        if p.is_dir():
            q.mkdir(mode=0o700,exist_ok=True)
            clone(p,q)
        elif stat.S_ISREG(p.stat().st_mode):
            with p.open("rb") as f: header=f.read(16)
            if header==b"SQLite format 3\x00":
                with sqlite3.connect(p.as_uri()+"?mode=ro",uri=True,timeout=5) as source, sqlite3.connect(q) as target:
                    source.backup(target)
            else:
                shutil.copyfile(p,q)
                if p.stat().st_mode & 0o111:q.chmod(0o700)
clone(src,dst)
(dst/"temp").mkdir(exist_ok=True,mode=0o700)
(dst/"config.cjs").write_text("module.exports = "+json.dumps(dict(port="9502",bindIp="127.0.0.1",httpLog=False,allowPublicDir=[],password=secrets.token_urlsafe(32)))+";\n")
for p in [dst,*dst.rglob("*")]:
    os.chown(p,account.pw_uid,account.pw_gid)
    p.chmod(0o700 if p.is_dir() or p.stat().st_mode & 0o111 else 0o600)
PY
fi
chown -hR "$account:$account" "$state/host"
chmod -R u+rwX "$state/host"
install -d -m 0700 -o "$account" -g "$account" "$state/host/logs"
# Fetch the exact existing bundled inventory, not a mutable branch.
python3 - "$base/bundled.json" <<'PY'
import urllib.request,json,base64,hashlib,sys,pathlib
sha="6cc8281165d1e344d366ed4e413d7eed242f97db"
p=pathlib.Path(sys.argv[1])
if p.is_file():
    b=p.read_bytes()
    if hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha: sys.exit(0)
r=json.load(urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/MusicX-Studio/git/blobs/"+sha,timeout=45))
b=base64.b64decode(r["content"])
assert hashlib.sha1(("blob "+str(len(b))+"\0").encode()+b).hexdigest()==sha
p.write_bytes(b)
PY
cat >"$base/audit.mjs" <<'JS'
import fs from 'node:fs';
import {createHash,randomBytes} from 'node:crypto';
import {createRequire} from 'node:module';
import {pathToFileURL} from 'node:url';
import {setTimeout as sleep} from 'node:timers/promises';
import {spawnSync} from 'node:child_process';
const data='/var/lib/musicxstudio-lx-audit/host', extId='musicxstudio-lx-direct';
const input=JSON.parse(fs.readFileSync('/var/lib/musicxstudio-lx-audit/input/job.json','utf8'));
const cfg=createRequire(import.meta.url)(data+'/config.cjs');
if(String(cfg.port)!=='9502'||cfg.bindIp!=='127.0.0.1')throw Error('AUDIT_CONFIG_INVALID');
const req=createRequire('/opt/musicxstudio-lx-audit/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const hash=(type,value)=>createHash(type).update(value).digest('hex');
const salt=randomBytes(16).toString('hex');
const auth=await fetch('http://127.0.0.1:9502/api/ipc/ah',{method:'POST',headers:{m:hash('sha256',cfg.password+salt),s:salt},signal:AbortSignal.timeout(10000)});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('AUDIT_AUTH_FAILED');
const ws=new WebSocket('ws://127.0.0.1:9502/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
let rpc,ext,staging,selected=[];
const noop=async()=>{};
const fields=['importedScriptSources','enabledScripts','enabledCache'];
const emit=row=>console.log(JSON.stringify(row));
try{
  await new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>reject(Error('AUDIT_WS_TIMEOUT')),10000);
    ws.addEventListener('open',()=>{clearTimeout(timer);resolve()},{once:true});
    ws.addEventListener('error',()=>{clearTimeout(timer);reject(Error('AUDIT_WS_ERROR'))},{once:true});
    ws.addEventListener('close',()=>{clearTimeout(timer);reject(Error('AUDIT_WS_CLOSED'))},{once:true});
  });
  rpc=(lib.createMessage2Call??lib.default?.createMessage2Call)({
    exposeObj:{async showOpenBox(_key,id){if(id!==extId)throw Error('BAD_DIALOG');return selected;},extensionEvent:noop,settingChanged:noop,showMessageBox:noop,closeMessageBox:noop},
    timeout:30000,sendMessage:m=>ws.send(JSON.stringify(m)),onError:()=>{}
  });
  ws.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m))}catch{}});
  ws.addEventListener('close',()=>rpc.destroy());
  ext=rpc.createRemoteGroup('extension',{timeout:30000});
  const get=()=>ext.getExtensionConfigValues(extId,fields);
  const installed=(await ext.getExtensionList()).find(e=>e.id===extId);
  if(!installed?.loaded||installed.version!=='0.1.7')throw Error('AUDIT_DIRECT_EXTENSION_MISSING');
  await rpc.remote.inited();
  await ext.updateExtensionSettings(extId,{enabledScripts:[],enabledCache:false});
  let conf=await get();
  if((conf.enabledScripts??[]).length||conf.enabledCache===true)throw Error('AUDIT_DISABLE_FAILED');
  const imported=new Set((conf.importedScriptSources??[]).map(s=>s.id));
  const missing=input.sources.filter(s=>!imported.has(s.id));
  if(missing.length){
    staging=fs.mkdtempSync(data+'/temp/audit-import-');
    selected=missing.map((s,i)=>{
      const file=staging+'/source-'+i+'.js';
      const body=Buffer.from(s.script,'base64');
      if(hash('sha256',body)!==s.fingerprint||hash('md5',body.toString('utf8').trim())!==s.id)throw Error('AUDIT_HASH_MISMATCH');
      fs.writeFileSync(file,body,{mode:0o600});return file;
    });
    await ext.executeCommand(extId+':addLocalSource',[]);
  }
  conf=await get();
  const byId=new Map((conf.importedScriptSources??[]).map(s=>[s.id,s]));
  if(input.sources.some(s=>!byId.has(s.id)))throw Error('AUDIT_IMPORT_INCOMPLETE');
  const logs=async()=>{
    const row=(await ext.getExtensionLastLogs(extId)).find(r=>r.id===extId);
    return (typeof row?.logs==='string'?row.logs:JSON.stringify(row?.logs??'')).split(/\r?\n|\\n/);
  };
  const resourcesSafe=async p=>{
    const r=(await ext.getResourceList()).resources??{};
    const all=(r.musicUrl??[]).filter(x=>['wy','tx','kw','kg'].includes(x.id));
    return all.some(x=>x.id===p&&x.extensionId===extId)&&all.every(x=>x.extensionId===extId)&&!(r.musicSearch??[]).length;
  };
  for(const s of input.sources){
    await ext.updateExtensionSettings(extId,{enabledScripts:[],enabledCache:false});
    await sleep(350);
    const old=new Set(await logs());
    await ext.updateExtensionSettings(extId,{enabledScripts:[s.id],enabledCache:false});
    const verify=await get();
    if(JSON.stringify(verify.enabledScripts??[])!==JSON.stringify([s.id])||verify.enabledCache===true)throw Error('AUDIT_SOURCE_ISOLATION_FAILED');
    let capabilities={},init='init_timeout';
    for(let i=0;i<20;i++){
      await sleep(1000);
      const name=byId.get(s.id).name;
      const recent=(await logs()).filter(l=>!old.has(l)&&l.includes('['+name+']'));
      const ok=recent.find(l=>l.includes('Init successfully:'));
      if(ok){
        init='init_ok';
        capabilities=Object.fromEntries([...ok.split('Init successfully:')[1].matchAll(/\b(wy|tx|kw|kg):\s*([\w|]+)/g)].map(m=>[m[1],m[2].split('|')]));
        break;
      }
      if(recent.some(l=>l.includes('Init failed:'))){init='init_failed';break;}
    }
    emit({kind:'init',source:s.name,fingerprint:s.fingerprint,status:init});
    for(const p of s.platforms){
      for(const q of input.qualities){
        const samples=input.samples[p]?.[q]??[];
        const base={kind:'probe',source:s.name,fingerprint:s.fingerprint,platform:p,quality:q};
        if(init!=='init_ok'||!capabilities[p]?.includes(q)||!samples.length){
          emit({...base,track:'',status:init!=='init_ok'?init:!capabilities[p]?.includes(q)?'not_declared':'no_authorized_sample',ms:0});
          continue;
        }
        if(!await resourcesSafe(p))throw Error('AUDIT_RESOURCE_ISOLATION_FAILED');
        for(const info of samples){
          const start=performance.now();
          let status='resolve_error',actual=null,media=null;
          try{
            const current=await get();
            if(JSON.stringify(current.enabledScripts??[])!==JSON.stringify([s.id])||current.enabledCache===true)throw Error('AUDIT_SOURCE_CHANGED');
            const result=await rpc.remote.getMusicUrl({musicInfo:info,quality:q,isRefresh:true});
            actual=typeof result?.quality==='string'?result.quality:null;
            if(!result?.url)status='no_url';
            else if(actual!==q)status='different_quality';
            else {
              // Only after exact, independently baseline-approved URL resolution.
              // URL goes to the bounded verifier via stdin, never to argv or logs.
              const check=spawnSync('python3',['/opt/musicxstudio-lx-audit/media.py'],{input:JSON.stringify({url:result.url,quality:q}),encoding:'utf8',timeout:18000,maxBuffer:8192});
              if(check.status===0){media=JSON.parse(check.stdout);status=media.status;
                if(status==="media_unavailable"){
                  await sleep(750);
                  const retry=spawnSync("python3",["/opt/musicxstudio-lx-audit/media.py"],{input:JSON.stringify({url:result.url,quality:q}),encoding:"utf8",timeout:18000,maxBuffer:8192});
                  if(retry.status===0){media=JSON.parse(retry.stdout);status=media.status;media.retried=true;}
                }
              }
              else status='media_check_error';
            }
          }catch(e){if(e?.message==='AUDIT_SOURCE_CHANGED')throw e;status='resolve_error';}
          emit({...base,track:String(info.meta.musicId),status,actual,media,ms:Math.round(performance.now()-start)});
          await sleep(250);
        }
      }
    }
    await ext.updateExtensionSettings(extId,{enabledScripts:[],enabledCache:false});
  }
  emit({kind:'complete',sources:input.sources.length,pairs:input.sources.reduce((n,s)=>n+s.platforms.length,0)});
}finally{
  try{if(ext&&ws.readyState===WebSocket.OPEN)await ext.updateExtensionSettings(extId,{enabledScripts:[],enabledCache:false})}finally{
    if(staging)fs.rmSync(staging,{recursive:true,force:true});
    if(ws.readyState===WebSocket.OPEN)ws.close(4001,'logout');
    else if(ws.readyState===WebSocket.CONNECTING)ws.close();
    setTimeout(()=>process.exit(process.exitCode??0),1500).unref();
  }
}
JS
cat >"$base/media.py" <<'PY'
"""Bounded media signature check; never save or proxy media."""
import http.client, ipaddress, json, socket, ssl, sys
from urllib.parse import urlsplit, urljoin
LIMIT=65536
def public(ip):
    ip=ipaddress.ip_address(ip)
    ip=ip.ipv4_mapped if getattr(ip,"ipv4_mapped",None) else ip
    return ip.is_global and not (ip.is_multicast or ip.is_reserved or ip.is_loopback or ip.is_link_local)
def signature(b):
    if b.startswith(b"fLaC"):return "FLAC"
    if b.startswith(b"ID3"):return "MP3/ID3"
    if len(b)>2 and b[0]==255 and b[1]&0xe0==0xe0:return "MPEG/AAC"
    if b[4:8]==b"ftyp":return "MP4"
    if b.startswith(b"OggS"):return "OGG"
    if b.startswith(b"RIFF") and b[8:12]==b"WAVE":return "WAV"
    return None
class Pinned(http.client.HTTPSConnection):
    def __init__(self,host,ip):
        super().__init__(host,443,timeout=5,context=ssl.create_default_context())
        self.ip=ip
    def connect(self):
        self.sock=self._context.wrap_socket(socket.create_connection((self.ip,443),self.timeout),server_hostname=self.host)
class PinnedPlain(http.client.HTTPConnection):
    def __init__(self,host,ip):
        super().__init__(host,80,timeout=5);self.ip=ip
    def connect(self):
        self.sock=socket.create_connection((self.ip,80),self.timeout)
def inspect(url,q):
    for i in range(3):
        if not isinstance(url,str) or len(url)>4096 or any(ord(c)<=32 for c in url) or "\\" in url:
            return dict(status="invalid_url")
        u=urlsplit(url)
        if u.scheme not in ("http","https") or not u.hostname or u.username or u.password or u.port not in (None,80 if u.scheme=="http" else 443) or u.fragment:
            return dict(status="invalid_url")
        # Never transmit signed query parameters in plaintext. An HTTP URL is still a resolver success.
        if u.scheme=="http" and u.query:return dict(status="http_only")
        port=80 if u.scheme=="http" else 443
        addresses=list(dict.fromkeys(x[4][0] for x in socket.getaddrinfo(u.hostname,port,type=socket.SOCK_STREAM)))
        if not addresses or not all(map(public,addresses)):return dict(status="unsafe_address")
        c=Pinned(u.hostname,addresses[0]) if port==443 else PinnedPlain(u.hostname,addresses[0])
        try:
            c.request("GET",(u.path or "/")+("?" + u.query if u.query else ""),headers={"Range":"bytes=0-65535","Accept-Encoding":"identity","User-Agent":"MusicX-Studio-Audit"})
            r=c.getresponse()
            if r.status in (301,302,303,307,308) and r.getheader("Location"):
                target=urljoin(url,r.getheader("Location"))
                if u.scheme=="https" and urlsplit(target).scheme!="https":return dict(status="insecure_redirect")
                url=target;continue
            mime=r.getheader("Content-Type","").split(";")[0].lower()
            if r.status not in (200,206):return dict(status="media_http_error",http=r.status)
            if r.getheader("Content-Encoding","identity").lower()!="identity":return dict(status="encoding_unverified",http=r.status)
            import re
            if r.status==206:
                m=re.fullmatch(r"bytes 0-([0-9]+)/([0-9]+|\*)",r.getheader("Content-Range",""))
                if not m or int(m[1])>=LIMIT:return dict(status="range_not_verified",http=r.status)
                length=int(m[1])+1
            else:
                length=LIMIT
                declared=r.getheader("Content-Length","")
                if declared.isdecimal():length=min(length,int(declared))
            if not (mime.startswith("audio/") or mime=="application/octet-stream"):
                return dict(status="non_audio_response",http=r.status)
            b=r.read(length)
            if r.status==206 and len(b)!=length:return dict(status="incomplete_range",http=r.status)
            codec=signature(b)
            if not codec:return dict(status="unknown_audio_signature",http=r.status)
            if q=="flac" and codec!="FLAC":return dict(status="codec_mismatch",codec=codec,http=r.status)
            return dict(status="audio_header_ok",codec=codec,http=r.status)
        finally:c.close()
    return dict(status="redirect_limit")
if __name__=="__main__":
    if "--self-test" in sys.argv:
        assert signature(b"fLaC"+b"\0"*16)=="FLAC" and signature(b"<html>")==None
        assert not public("127.0.0.1") and not public("169.254.169.254") and public("1.1.1.1")
        print("MEDIA_SELF_TEST_OK")
    else:
        try:
            a=json.load(sys.stdin);print(json.dumps(inspect(a["url"],a["quality"])))
        except Exception as e:print(json.dumps(dict(status="media_unavailable",error=type(e).__name__)))
PY
cat >"$base/run.py" <<'PY'
import base64, datetime as dt, hashlib, html, json, os, pathlib, pwd, sqlite3, subprocess, sys, time
from collections import Counter, defaultdict
from urllib.parse import urlencode, quote, urlsplit
from urllib.request import urlopen
BASE=pathlib.Path("/opt/musicxstudio-lx-audit")
STATE=pathlib.Path("/var/lib/musicxstudio-lx-audit")
REPORT=pathlib.Path("/var/www/musicxstudio-lx-audit")
PLATFORMS=("wy","tx","kw","kg")
QUALITIES=("128k","320k","flac")
HOST="musicxstudio-lx-audit-host.service"
SAMPLES=3
def read_db(p):
    return sqlite3.connect(pathlib.Path(p).as_uri()+"?mode=ro",uri=True,timeout=5)
def sources():
    with read_db("/var/lib/musicxstudio/lx-private/inventory.db") as db:
        rows=[(fp,json.loads(m),b) for fp,m,b in db.execute("SELECT source.fingerprint,source.metadata,script.body FROM source JOIN script USING(fingerprint)")]
        pref={key:json.loads(m) for key,m in db.execute("SELECT id,metadata FROM preference")}
    for entry in json.loads((BASE/"bundled.json").read_text()):
        if entry["id"] in pref:
            rows.append((entry["sha256"],dict(pref[entry["id"]],name=entry["name"]),entry["contents"].encode()))
    out=[]
    for fp,m,b in rows:
        ps=[p for p in PLATFORMS if p in m.get("requested_platforms",[])]
        if not ps or m.get("requested_enabled") is False:continue
        if hashlib.sha256(b).hexdigest()!=fp:raise ValueError("inventory hash mismatch")
        out.append(dict(name=m["name"],fingerprint=fp,id=hashlib.md5(b.decode().strip().encode()).hexdigest(),platforms=ps,script=base64.b64encode(b).decode()))
    if not out or len(out)>30 or len({s["id"] for s in out})!=len(out):raise ValueError("invalid source inventory")
    return out
def samples():
    # Exact source/track/quality baseline through existing production API.
    # No test of denied or unadvertised tracks, no alternate version/provider.
    sys.path.insert(0,str(BASE))
    from lx_catalog_metadata import to_anylisten
    out={p:{q:[] for q in QUALITIES} for p in PLATFORMS}
    with read_db("/var/lib/musicxstudio/studio.db") as db:
        for p in PLATFORMS:
            candidates=[]
            for original,raw in db.execute("SELECT original,payload FROM variant WHERE platform=? AND kind='song' ORDER BY original",(p,)):
                try:
                    info=to_anylisten(p,str(original),json.loads(raw));m=info["meta"]
                    if not info["name"] or not info["singer"]:continue
                    if p=="tx" and not(m.get("songId") and m.get("strMediaMid")):continue
                    if p=="kg" and not m.get("hash"):continue
                    candidates.append(info)
                except (ValueError,TypeError,KeyError,AttributeError):continue
            # Live metadata can supply qualities and identity fields absent from the home catalog.
            byid={i["id"]:i for i in candidates}
            for keyword in ("周杰伦","陈奕迅","轻音乐"):
                try:
                    endpoint="http://127.0.0.1:8734/api/v1/content?"+urlencode(dict(operation="search",platform=p,keyword=keyword,page=1,limit=30))
                    with urlopen(endpoint,timeout=40) as r: live=json.load(r)
                    for item in live if isinstance(live,list) else []:
                        if item.get("source")!=p or not item.get("sourceID"):continue
                        info=to_anylisten(p,str(item["sourceID"]),item);m=info["meta"]
                        if not info["name"] or not info["singer"]:continue
                        if p=="tx" and not(m.get("songId") and m.get("strMediaMid")):continue
                        if p=="kg" and not m.get("hash"):continue
                        byid[info["id"]]=info
                except (OSError,ValueError,TypeError,KeyError,AttributeError):continue
            candidates=list(byid.values())
            candidates.sort(key=lambda i:(-sum(q in i["meta"]["qualitys"] for q in QUALITIES),i["id"]))
            for q in QUALITIES:
                eligible=[i for i in candidates if q=="128k" or q in i["meta"]["qualitys"]]
                for i in eligible[:8]:
                    track=str(i["meta"]["musicId"])
                    try:
                        m=i["meta"]
                        parts=(i.get("interval") or "00:00").split(":")
                        duration=int(parts[0])*60+int(parts[1]) if len(parts)==2 else 0
                        params=dict(quality=q,title=i["name"],artist=i["singer"],album=m.get("albumName") or "",album_id=m.get("albumId") or "",duration=duration)
                        if p=="tx":params.update(song_number=m.get("songId") or 0,media_mid=m.get("strMediaMid") or "",album_mid=m.get("albumMid") or "")
                        if p=="kg":params["track_hash"]=m.get("hash") or ""
                        endpoint="http://127.0.0.1:8734/api/v1/playback/"+p+"/"+quote(track,safe="")+"?"+urlencode(params)
                        with urlopen(endpoint,timeout=25) as r:
                            a=json.load(r)
                        u=urlsplit(a.get("url",""))
                        if a.get("track_id")==track and a.get("resolved_source")==p and a.get("quality")==q and u.scheme in ("http","https") and u.hostname and not u.username and not u.password:
                            out[p][q].append(i)
                    except (OSError,ValueError,TypeError,AttributeError):pass
                    time.sleep(.25)
                    if len(out[p][q])>=SAMPLES:break
    return out
def resolved(r):
    return bool(r.get("track")) and r.get("actual")==r.get("quality") and r.get("status") not in ("no_url","resolve_error","invalid_url","unsafe_address")
def localtime(value):
    return dt.datetime.fromisoformat(value).astimezone(dt.timezone(dt.timedelta(hours=8))).strftime("%m-%d %H:%M")
def render(db,runid,started,inventory,rows,error):
    e=lambda v:html.escape(str(v))
    labels={"wy":"网易云","tx":"QQ","kw":"酷我","kg":"酷狗"}
    by=defaultdict(list)
    for r in rows:
        if r.get("kind")=="probe":by[(r["fingerprint"],r["platform"])].append(r)
    init={r["fingerprint"]:r["status"] for r in rows if r.get("kind")=="init"}
    total=sum(len(s["platforms"]) for s in inventory)
    probes=[r for r in rows if r.get("kind")=="probe" and r.get("track")]
    good=sum(r["status"]=="audio_header_ok" for r in probes)
    urls=sum(resolved(r) for r in probes)
    h=["<!doctype html><html lang='zh'><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>MusicX Studio 音源巡检</title>",
       "<style>body{font:16px system-ui,sans-serif;margin:24px auto;padding:0 16px;max-width:900px;color:#222}table{border-collapse:collapse;width:100%;font-size:13px}td,th{padding:10px 5px;border-bottom:1px solid #ddd;text-align:center}td:first-child,th:first-child{text-align:left}.ok{color:#176a38}.bad{color:#a34424}.muted{color:#777}details{margin-top:16px}small{color:#666}h1{font-size:25px}</style>",
       "<h1>MusicX Studio 音源巡检</h1><p>最近运行："+e(localtime(started))+" 北京时间　"+("未完整完成："+e(error) if error else "已完成")+"</p>",
       "<p>音源 "+e(len(inventory))+" 家 · 配置组合 "+e(total)+" 个</p><p>地址解析 "+e(urls)+"/"+e(len(probes))+" · 音频头验证 "+e(good)+"/"+e(len(probes))+"</p>",
       "<p><small>每格为地址解析通过数 / 实际抽样数，下方为音频头通过数。缺样及未声明不计入失败。HTTP带查询参数仅记录地址，不发送明文请求。仅校验有限音频头，不证明整曲播放、实际码率或版权授权。生产接口基线成功仅表示技术可用；不绕过拒绝，不保存音频或播放链接。</small></p>",
       "<table><tr><th>音源</th><th>初始化</th>"+"".join("<th>"+labels[p]+"</th>" for p in PLATFORMS)+"</tr>"]
    for s in inventory:
        fp=s["fingerprint"];i=init.get(fp,"未测")
        h.append("<tr><td>"+e(s["name"])+"</td><td>"+("通过" if i=="init_ok" else e(i))+"</td>")
        for p in PLATFORMS:
            if p not in s["platforms"]:h.append("<td class='muted'>—</td>");continue
            rr=by[(fp,p)];n=sum(bool(r.get("track")) for r in rr);ok=sum(resolved(r) for r in rr);audio=sum(r["status"]=="audio_header_ok" for r in rr)
            note=Counter(r["status"] for r in rr)
            h.append("<td class='"+("ok" if n and ok==n else "bad" if n else "muted")+"' title='"+e(dict(note))+"'>"+(e(f"{ok}/{n}") if n else "未测")+"<br><small>"+(e("音频 "+str(audio)+"/"+str(n)) if n else "")+"</small></td>")
        h.append("</tr>")
    h.append("</table><details><summary>本次详细结果</summary><table><tr><th>音源 / 平台</th><th>音质</th><th>曲目ID</th><th>结果</th><th>耗时(ms)</th></tr>")
    for r in rows:
        if r.get("kind")=="probe":
            h.append("<tr>"+"".join("<td>"+e(v)+"</td>" for v in (r["source"]+" / "+labels.get(r["platform"],r["platform"]),r["quality"],r.get("track") or "—",r["status"],r["ms"]))+"</tr>")
    h.append("</table></details><h2>近30天</h2><table><tr><th>运行时间</th><th>音频头 / 抽样</th><th>平均耗时(ms)</th><th>状态</th></tr>")
    for stamp,ok,n,avg,status in db.execute("SELECT started,passed,attempts,avg_ms,status FROM run ORDER BY id DESC LIMIT 30"):
        h.append("<tr>"+"".join("<td>"+e(v)+"</td>" for v in (localtime(stamp),f"{ok}/{n}",avg,status))+"</tr>")
    h.append("</table></html>")
    tmp=REPORT/"index.html.tmp";tmp.write_text("".join(h),encoding="utf8");tmp.chmod(0o644);os.replace(tmp,REPORT/"index.html")
def main():
    started=dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")
    db=sqlite3.connect(STATE/"history.db")
    db.executescript("CREATE TABLE IF NOT EXISTS run(id INTEGER PRIMARY KEY,started TEXT,passed INT,attempts INT,avg_ms INT,status TEXT);CREATE TABLE IF NOT EXISTS result(run_id INT,payload TEXT);")
    runid=db.execute("INSERT INTO run(started,passed,attempts,avg_ms,status) VALUES(?,0,0,0,'running')",(started,)).lastrowid
    db.commit()
    rows=[];inventory=[];error=None
    try:
        inventory=sources()
        print("AUDIT_INVENTORY",len(inventory),sum(len(s["platforms"]) for s in inventory),flush=True)
        render(db,runid,started,inventory,rows,"巡检进行中，完成后自动更新")
        sample=samples()
        print("AUDIT_BASELINE",json.dumps({p:{q:len(v) for q,v in qs.items()} for p,qs in sample.items()}),flush=True)
        job=STATE/"input/job.json"
        job.write_text(json.dumps(dict(sources=inventory,samples=sample,qualities=QUALITIES),ensure_ascii=False))
        a=pwd.getpwnam("musicxaudit");os.chown(job,0,a.pw_gid);job.chmod(0o640)
        subprocess.run(["systemctl","start",HOST],check=True,timeout=30)
        for _ in range(90):
            try:
                with urlopen("http://127.0.0.1:9502/",timeout=2):break
            except OSError:
                if subprocess.run(["systemctl","is-active","--quiet",HOST]).returncode:raise RuntimeError("audit host exited before readiness")
                time.sleep(1)
        else:raise RuntimeError("audit host startup failed")
        # Dedicated user has read access to the prepared job but not production data.
        p=subprocess.run(["runuser","-u","musicxaudit","--","node",str(BASE/"audit.mjs")],
                         text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=6600)
        print("AUDIT_CHILD_EXIT", p.returncode, "ERROR_CODES", [x for x in ("AUDIT_", "EACCES", "ENOENT", "TypeError", "ReferenceError", "SyntaxError", "ECONNREFUSED") if x in (p.stderr or "")], flush=True)
        complete=False
        for line in p.stdout.splitlines():
            try:r=json.loads(line)
            except ValueError:continue
            if r.get("kind")=="complete":complete=True
            elif r.get("kind") in ("probe","init"):rows.append(r)
        if p.returncode or not complete:raise RuntimeError("audit incomplete; inspect isolation or initialization")
        (STATE/"host/.audit-initialized").touch()
    except Exception as exc:
        error=type(exc).__name__+": "+str(exc)[:160] if isinstance(exc,(ValueError,RuntimeError)) else type(exc).__name__
    finally:
        subprocess.run(["systemctl","stop",HOST],check=False,timeout=30)
        (STATE/"input/job.json").unlink(missing_ok=True)
        probes=[r for r in rows if r.get("kind")=="probe" and r.get("track")]
        good=sum(r["status"]=="audio_header_ok" for r in probes)
        status=error or "complete"
        db.execute("UPDATE run SET passed=?,attempts=?,avg_ms=?,status=? WHERE id=?",(good,len(probes),round(sum(r["ms"] for r in probes)/max(1,len(probes))),status,runid))
        db.executemany("INSERT INTO result VALUES(?,?)",[(runid,json.dumps(r,ensure_ascii=False)) for r in rows])
        cutoff=(dt.datetime.now(dt.timezone.utc)-dt.timedelta(days=30)).isoformat(timespec="seconds")
        db.execute("DELETE FROM result WHERE run_id IN (SELECT id FROM run WHERE started<?)",(cutoff,))
        db.execute("DELETE FROM run WHERE started<?",(cutoff,));db.commit()
        render(db,runid,started,inventory,rows,error);db.close()
        print("AUDIT_RESULT",json.dumps(dict(status=status,sources=len(inventory),passed=good,attempts=len(probes)),ensure_ascii=False),flush=True)
    if error:sys.exit(1)
if __name__=="__main__":main()
PY
# Reuse exact metadata adapter from the checked production runtime, copied read-only.
install -m 0644 /opt/musicxstudio/server/lx_catalog_metadata.py "$base/lx_catalog_metadata.py"
chmod 0644 "$base/audit.mjs" "$base/media.py" "$base/run.py"
"$node" --check "$base/audit.mjs"
python3 -m py_compile "$base/"*.py
python3 "$base/media.py" --self-test
# Allow the dedicated account to traverse state, but not read history or other files.
chmod 0711 "$state"
touch "$state/startup.log"
chmod 0600 "$state/startup.log"
cat >/etc/systemd/system/musicxstudio-lx-audit-host.service <<UNIT
[Unit]
Description=MusicX Studio isolated LX audit host
After=network-online.target
[Service]
Type=simple
User=$account
Group=$account
WorkingDirectory=$base/runtime
Environment=NODE_ENV=production
Environment=DATA_PATH=$state/host
Environment=BIND_IP=127.0.0.1
Environment=PORT=9502
ExecStart=$node $base/runtime/index.cjs
Restart=no
PrivateTmp=yes
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$state/host
InaccessiblePaths=/var/lib/musicxstudio /var/lib/musicxstudio-reference-anylisten
UMask=0077
MemoryMax=512M
TasksMax=128
StandardOutput=append:$state/startup.log
StandardError=inherit
UNIT
cat >/etc/systemd/system/musicxstudio-lx-audit.service <<UNIT
[Unit]
Description=MusicX Studio daily independent LX audit
After=network-online.target musicxstudio.service
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 $base/run.py
ExecStopPost=/bin/systemctl stop musicxstudio-lx-audit-host.service
TimeoutStartSec=3h
TimeoutStopSec=45s
UMask=0077
Nice=10
CPUQuota=75%
UNIT
cat >/etc/systemd/system/musicxstudio-lx-audit.timer <<'UNIT'
[Unit]
Description=Daily MusicX Studio LX audit
[Timer]
OnCalendar=*-*-* 04:20:00 Asia/Shanghai
Persistent=true
AccuracySec=1min
[Install]
WantedBy=timers.target
UNIT
# One private read-only static report route, no production API or admin code changes.
site=/etc/nginx/sites-available/qihui-ip
test -f "$site"
passfile=/root/musicxstudio-lx-audit-password
ht=/etc/nginx/musicxstudio-lx-audit.htpasswd
if [[ ! -s "$passfile" ]]; then
    python3 -c 'import secrets; print(secrets.token_urlsafe(18))' >"$passfile"
fi
chmod 0600 "$passfile"
printf 'studioaudit:%s\n' "$(openssl passwd -apr1 -stdin <"$passfile")" >"$ht"
chmod 0644 "$ht"
if [[ ! -f "$report/index.html" ]]; then
    printf '%s\n' '<!doctype html><meta charset="utf-8"><title>MusicX Studio</title><h1>首次音源巡检尚未完成</h1><p>首次任务结束后自动更新。</p>' >"$report/index.html"
    chmod 0644 "$report/index.html"
fi
backup=$(mktemp /root/qihui-ip.before-lx-audit.XXXXXX)
cp -p "$site" "$backup"
python3 - "$site" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
marker="# MusicX Studio LX audit report"
if marker not in s:
    anchor="    location = /admin {"
    if s.count(anchor)!=1:raise SystemExit("Nginx anchor missing; no config change")
    route="""    # MusicX Studio LX audit report
    location = /lx-audit {
        auth_basic "MusicX Studio Audit";
        auth_basic_user_file /etc/nginx/musicxstudio-lx-audit.htpasswd;
        limit_except GET { deny all; }
        alias /var/www/musicxstudio-lx-audit/index.html;
        default_type text/html;
        add_header Cache-Control "no-store";
    }

"""
    p.write_text(s.replace(anchor,route+anchor,1))
PY
if ! nginx -t || ! systemctl reload nginx; then
    cp -p "$backup" "$site"
    nginx -t && systemctl reload nginx
    exit 1
fi
systemctl daemon-reload
systemctl enable --now musicxstudio-lx-audit.timer
systemctl start --no-block musicxstudio-lx-audit.service
echo "AUDIT_INSTALLED: first run started; production configuration unchanged"
echo "Report: https://8.153.96.190/lx-audit"
echo "Report user: studioaudit"
echo "Report password: view privately with cat $passfile (do not paste it into chat)"
echo "Status: systemctl status musicxstudio-lx-audit.service --no-pager"
echo "Logs: journalctl -u musicxstudio-lx-audit.service -n 30 --no-pager"
