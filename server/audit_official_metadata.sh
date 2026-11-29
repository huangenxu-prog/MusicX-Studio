#!/usr/bin/env bash
# Isolated live metadata acceptance for official Any Listen extension.
# No production restart, DB writes, audio resolution, or playback extension changes.
set -Eeuo pipefail
umask 077
[[ $(id -u) == 0 ]]
account=musicxmetadata
port=9501
hostunit=musicxstudio-metadata-audit-host.service
release=/opt/musicxstudio-reference/anylisten/downloads/any-listen-web-server_v0.12.1.zip
rpc=/opt/musicxstudio-reference/rpc-client
node=$(command -v node)
systemctl is-active --quiet musicxstudio
systemctl is-active --quiet musicxstudio-native-lx
test -S /run/musicxstudio-native-lx/resolve.sock
test -z "$(ss -H -ltn 'sport = :9501')"
test "$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)" -ge 524288
echo "d96a16a52b091aad192c57071a047863557f7030f5cebc76a8a6ad01a24e6557  $release" | sha256sum -c -
if ! id "$account" >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin "$account"
fi
if [[ $# -gt 0 ]]; then
  stage=$(realpath "$1")
  [[ "$stage" =~ ^/opt/musicxstudio/metadata-audit\.[A-Za-z0-9]+$ && -d "$stage/host" && -d "$stage/rpc" && -d "$stage/data" ]]
  echo "REUSE_AUDIT_DIR=$stage"
else
  stage=$(mktemp -d /opt/musicxstudio/metadata-audit.XXXXXX)
  chmod 755 "$stage"
  python3 -m zipfile -e "$release" "$stage/host"
  cp -a "$rpc" "$stage/rpc"
fi
data="$stage/data"
install -d -m 700 -o "$account" -g "$account" "$data" "$data/app" "$data/cache" "$data/temp"
echo "AUDIT_DIR=$stage"
entry=$(find "$stage/host" -maxdepth 3 -type f -name index.cjs -print -quit)
test -n "$entry"
chmod -R a+rX "$stage/host" "$stage/rpc"
chown -R "$account:$account" "$stage/host"
runuser -u "$account" -- test -w "$data/app"
archive="$stage/online-metadata_v0.4.11.alix"
if [[ ! -f "$archive" ]]; then
  curl -fsSL --retry 2 --connect-timeout 10 --max-time 120 -o "$archive" https://github.com/any-listen/any-listen-extension-online-metadata/releases/download/v0.4.11/online-metadata_v0.4.11.alix
fi
echo "5eb355e46a89b92ef1d44ecd42ab427c3665251d9b9e43f1ed7fb75f8636fb3e  $archive" | sha256sum -c -
chmod 0644 "$archive"
python3 - "$data/config.cjs" <<'PY'
import json,secrets,sys
from pathlib import Path
Path(sys.argv[1]).write_text("module.exports = "+json.dumps({"port":"9501","bindIp":"127.0.0.1","httpLog":False,"allowPublicDir":[],"password":secrets.token_urlsafe(24)})+";\n")
PY
chown "$account:$account" "$data/config.cjs"
install -m 0600 -o "$account" -g "$account" /dev/null "$data/startup.log"
started=0
cleanup() {
  rc=$?
  if (( started )); then systemctl stop "$hostunit" || true; fi
  echo "AUDIT_EXIT=$rc"
}
trap cleanup EXIT
systemd-run --unit="$hostunit" --uid="$account" --gid="$account" --working-directory="$(dirname "$entry")" --setenv=NODE_ENV=production --setenv=DATA_PATH="$data" --setenv=BIND_IP=127.0.0.1 --setenv=PORT="$port" --property=MemoryMax=512M --property=TasksMax=100 --property=NoNewPrivileges=yes --property=PrivateTmp=yes --property=UMask=0077 --property="StandardOutput=append:$data/startup.log" --property=StandardError=inherit "$node" "$entry"
started=1
for i in $(seq 1 180); do
  systemctl is-active --quiet "$hostunit" || { echo HOST_STARTUP_FAILED; exit 1; }
  if grep -Fq "App initialized successfully" "$data/startup.log" && curl -fsS --max-time 2 http://127.0.0.1:9501/ -o /dev/null 2>/dev/null; then break; fi
  sleep 1
done
# HTTP becomes available before the official host registers its upgrade handler.
grep -Fq "App initialized successfully" "$data/startup.log" || { echo HOST_INITIALIZATION_TIMEOUT; exit 1; }
curl -fsS --max-time 3 http://127.0.0.1:9501/ -o /dev/null
echo HOST_INITIALIZED
if grep -Fq "SQLITE_CANTOPEN" "$data/startup.log"; then echo DATABASE_OPEN_FAILED; exit 1; fi
# Keep the verified archive outside runtime-managed data/temp; confirm readability after startup.
echo "5eb355e46a89b92ef1d44ecd42ab427c3665251d9b9e43f1ed7fb75f8636fb3e  $archive" | sha256sum -c -
runuser -u "$account" -- test -r "$archive"
echo EXTENSION_ARCHIVE_READABLE
cat >"$data/audit.mjs" <<'JS'
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
const [data,rpcPackage]=process.argv.slice(2);
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire(rpcPackage);
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const proof=createHash('sha256').update(config.password+salt).digest('hex');
const response=await fetch('http://127.0.0.1:9501/api/ipc/ah',{method:'POST',headers:{m:proof,s:salt},signal:AbortSignal.timeout(10000)});
const token=response.headers.get('token');
if(!response.ok||!token)throw Error('Metadata host authentication failed');
const ws=new WebSocket('ws://127.0.0.1:9501/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
let rpc;
try {
  await new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>reject(Error('WebSocket timeout')),10000);
    const finish=(error)=>{clearTimeout(timer);error?reject(error):resolve();};
    ws.addEventListener('open',()=>finish(),{once:true});
    ws.addEventListener('error',()=>finish(Error('WebSocket error')),{once:true});
    ws.addEventListener('close',()=>finish(Error('WebSocket closed')),{once:true});
  });
  const noop=async()=>{};
  rpc=createMessage2Call({exposeObj:{extensionEvent:noop,settingChanged:noop,showMessageBox:noop,closeMessageBox:noop},timeout:30000,sendMessage:m=>ws.send(JSON.stringify(m)),onError:(_e,p)=>console.error('RPC_ERROR',p.join('.'))});
  ws.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('RPC_DECODE_ERROR');}});
  const ext=rpc.createRemoteGroup('extension',{timeout:30000});
  const before=await ext.getExtensionList();
  if(before.some(e=>e.id==='musicxstudio-lx-direct'))throw Error('Wrong host: playback extension present');
  const extensionId='online-metadata';
  let installed=before.find(e=>e.id===extensionId);
  if(!installed){
    const parsed=await ext.downloadAndParseExtension(path.join(path.dirname(data),'online-metadata_v0.4.11.alix'));
    if(parsed.id!==extensionId||parsed.version!=='0.4.11')throw Error('Unexpected extension identity');
    await ext.installExtension(parsed);
    installed=(await ext.getExtensionList()).find(e=>e.id===extensionId);
  }
  if(installed?.version!=='0.4.11')throw Error('Unexpected installed extension version');
  if(!installed.enabled)await ext.enableExtension(extensionId);
  const loaded=(await ext.getExtensionList()).find(e=>e.id===extensionId);
  console.log('EXTENSION_STATE',JSON.stringify({id:loaded?.id,version:loaded?.version,enabled:loaded?.enabled,loaded:loaded?.loaded,error:loaded?.errorMessage}));
  if(!loaded?.loaded)throw Error('Official metadata extension failed to load');
  await rpc.remote.inited();
  const platforms=['wy','tx','kg','kw'];
  const required=['musicSearch','songlistSearch','songlist','topSongs'];
  let missing=[],resources={};
  for(let i=0;i<40;i++){
    resources=(await ext.getResourceList()).resources??{};
    missing=platforms.flatMap(p=>required.filter(type=>!(resources[type]??[]).some(r=>r.id===p&&r.extensionId===extensionId)).map(type=>p+' '+type));
    if(!missing.length)break;
    await new Promise(resolve=>setTimeout(resolve,250));
  }
  console.log('REGISTERED_RESOURCES',JSON.stringify(Object.fromEntries(required.map(type=>[type,(resources[type]??[]).map(r=>({id:r.id,extensionId:r.extensionId}))]))));
  if(missing.length)throw Error('Missing registered resources: '+missing.join(', '));
  console.log('OFFICIAL_METADATA_READY',loaded.version);
  let failures=0;
  const probe=async(p,op,fn)=>{
    const start=performance.now();
    try {
      const out=await fn();
      const rows=Array.isArray(out)?out:out?.list;
      if(!Array.isArray(rows)||!rows.length)throw Error('Empty or malformed list');
      if(['search','playlist-detail','chart-detail'].includes(op)&&!rows.every(x=>x.meta?.source===p&&x.meta?.musicId!=null&&x.name))throw Error('Missing source identity');
      console.log(JSON.stringify({platform:p,operation:op,ok:true,count:rows.length,total:out.total??null,ms:Math.round(performance.now()-start),sampleKeys:Object.keys(rows[0]),metaKeys:Object.keys(rows[0].meta??{}),sampleId:String(rows[0].meta?.musicId??rows[0].id??'')}));
      return rows;
    } catch(e) {
      failures++;
      console.log(JSON.stringify({platform:p,operation:op,ok:false,ms:Math.round(performance.now()-start),error:String(e?.message??e).slice(0,180)}));
      return null;
    }
  };
  await Promise.all(platforms.map(async source=>{
    const common={source,extensionId};
    await probe(source,'search',()=>rpc.remote.musicSearch({...common,name:'hello',page:1,limit:10}));
    const playlists=await probe(source,'playlist-search',()=>rpc.remote.songlistSearch({...common,keyword:'流行',page:1,limit:10}));
    if(playlists)await probe(source,'playlist-detail',()=>rpc.remote.songlistDetail({...common,id:String(playlists[0].id),page:1,limit:10}));
    const charts=await probe(source,'chart-list',()=>rpc.remote.topSongs(common));
    if(charts)await probe(source,'chart-detail',async()=>{
      const id=String(charts[0].id);
      const dates=await rpc.remote.topSongsDate({...common,id});
      return rpc.remote.topSongsDetail({...common,id,date:String(dates?.[0]?.id??''),page:1,limit:10});
    });
  }));
  console.log('METADATA_AUDIT_FAILURES='+failures);
  if(failures)process.exitCode=1;
} finally {
  rpc?.destroy();
  if(ws.readyState===WebSocket.OPEN)ws.close(4001,'logout');
  else if(ws.readyState===WebSocket.CONNECTING)ws.close();
  setTimeout(()=>process.exit(process.exitCode??0),1000).unref();
}
JS
chown "$account:$account" "$data/audit.mjs"
"$node" --check "$data/audit.mjs"
timeout 240 runuser -u "$account" -- "$node" "$data/audit.mjs" "$data" "$stage/rpc/package.json"
systemctl is-active musicxstudio musicxstudio-native-lx
echo METADATA_AUDIT_OK
