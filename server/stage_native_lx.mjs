// Stage the existing active source selection using the official import/configuration APIs.
// Only the isolated reference host is modified. No live audio URL requests.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';

const base = 'http://127.0.0.1:9500';
const data = '/var/lib/musicxstudio-reference-anylisten';
const extId = 'musicxstudio-lx-direct';
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const md5 = script => createHash('md5').update(script.trim()).digest('hex');

const archive=path.resolve(process.argv[2]??'/nonexistent');
const active=(process.argv[3]??'').split(',');
if(active.length!==4||new Set(active).size!==4||active.some(f=>!/^[0-9a-f]{64}$/.test(f)))throw Error('Expected the current four active source fingerprints');
const root=fileURLToPath(new URL('..',import.meta.url));
const inventory=JSON.parse(execFileSync('python3',['-c',
  'import json,base64; from server.lx_acceptance_matrix import sources; print(json.dumps([dict(fingerprint=m["fingerprint"],name=m["name"],platforms=p,script=base64.b64encode(b).decode()) for m,b,p in sources()]))'
],{cwd:root,maxBuffer:12*1024*1024}));
const sources=active.map(fp=>{
  const s=inventory.find(s=>s.fingerprint===fp);
  if(!s)throw Error('Active source not found in saved inventory');
  const bytes=Buffer.from(s.script,'base64');
  if(sha256(bytes)!==fp)throw Error('Source hash mismatch');
  return {...s,script:bytes.toString('utf8'),id:md5(bytes.toString('utf8'))};
});
if(new Set(sources.map(s=>s.id)).size!==4)throw Error('Duplicate scripts');
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const requireClient=createRequire('/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(requireClient.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const auth=await fetch(base+'/api/ipc/ah',{method:'POST',headers:{m:sha256(config.password+salt),s:salt},signal:AbortSignal.timeout(10000)});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('Reference authentication failed');
const socket=new WebSocket('ws://127.0.0.1:9500/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms));
let rpc,remote,timer,staging,selected=[],installed=false,stockDisabled=false,success=false;
const noop=async()=>{};
try{
  await new Promise((resolve,reject)=>{
    timer=setTimeout(()=>reject(Error('WebSocket timeout')),10000);
    socket.addEventListener('open',resolve,{once:true});
    socket.addEventListener('error',()=>reject(Error('WebSocket error')),{once:true});
    socket.addEventListener('close',()=>reject(Error('WebSocket closed')),{once:true});
  });
  clearTimeout(timer);
  rpc=createMessage2Call({exposeObj:{
    async showOpenBox(_key,id){if(id!==extId)throw Error('Unexpected file dialog');return [...selected];},
    showMessageBox:noop,closeMessageBox:noop,extensionEvent:noop,settingChanged:noop,
  },timeout:60000,sendMessage:m=>socket.send(JSON.stringify(m)),
  onError:(_e,p)=>console.error('RPC error:',p.join('.'))});
  socket.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('RPC decode failed');}});
  socket.addEventListener('close',()=>rpc.destroy());
  remote=rpc.createRemoteGroup('extension',{timeout:60000});
  const before=await remote.getExtensionList();
  if(before.some(e=>e.id===extId))throw Error('Direct extension already exists; no automatic overwrite');
  const stock=before.find(e=>e.id==='lx-api-source-loader');
  if(stock){
    const cfg=await remote.getExtensionConfigValues(stock.id,['enabledScripts']);
    if((cfg.enabledScripts??[]).length)throw Error('Existing reference sources are active; no changes made');
    if(stock.enabled){await remote.disableExtension(stock.id);stockDisabled=true;}
  }
  const parsed=await remote.downloadAndParseExtension(archive);
  if(parsed?.id!==extId||parsed.version!=='0.1.7')throw Error('Wrong extension package');
  await remote.installExtension(parsed);installed=true;
  let current=(await remote.getExtensionList()).find(e=>e.id===extId);
  if(!current?.enabled)await remote.enableExtension(extId);
  current=(await remote.getExtensionList()).find(e=>e.id===extId);
  if(!current?.loaded)throw Error('Direct extension not loaded');
  await rpc.remote.inited();
  let ready=false;
  for(let i=0;i<30;i++){
    const list=await remote.getResourceList();
    if(list?.commands?.some(c=>c.fullCommand===extId+':addLocalSource')){ready=true;break;}
    await sleep(200);
  }
  if(!ready)throw Error('Native import command not registered');
  const owner=fs.statSync(data);
  staging=fs.mkdtempSync(path.join(data,'temp','native-sources-'));
  fs.chmodSync(staging,0o700);fs.chownSync(staging,owner.uid,owner.gid);
  selected=sources.map((s,i)=>{
    const p=path.join(staging,'source-'+(i+1)+'.js');
    fs.writeFileSync(p,s.script,{mode:0o600,flag:'wx'});fs.chownSync(p,owner.uid,owner.gid);return p;
  });
  await remote.executeCommand(extId+':addLocalSource',[]);
  const getConfig=()=>remote.getExtensionConfigValues(extId,['importedScriptSources','enabledScripts','enabledCache']);
  const imported=await getConfig();
  if(imported.importedScriptSources?.length!==4||sources.some(s=>!imported.importedScriptSources.some(r=>r.id===s.id)))throw Error('Native source import mismatch');
  await remote.updateExtensionSettings(extId,{enabledScripts:sources.map(s=>s.id),enabledCache:false});
  const platforms=['wy','tx','kw','kg'];
  let initialized=[];
  for(let i=0;i<60;i++){
    const raw=await remote.getExtensionLastLogs(extId);
    const row=raw.find(r=>r.id===extId);
    const lines=(typeof row?.logs==='string'?row.logs:JSON.stringify(row?.logs??'')).split(/\r?\n|\\n/);
    initialized=sources.map(s=>{
      const name=imported.importedScriptSources.find(r=>r.id===s.id).name;
      const line=lines.find(l=>l.includes('['+name+']Init successfully:'));
      const declared=line?[...line.split('Init successfully:')[1].matchAll(/\b(wy|tx|kw|kg):\s*([\w|]+)/g)].map(m=>m[1]):[];
      return {name:s.name,initialized:!!line,requested:platforms.filter(p=>s.platforms.includes(p)),declared:platforms.filter(p=>declared.includes(p))};
    });
    if(initialized.every(s=>s.initialized))break;
    await sleep(1000);
  }
  for(const row of initialized)console.log(JSON.stringify(row));
  const final=await getConfig();
  if(final.enabledCache===true||JSON.stringify(final.enabledScripts??[])!==JSON.stringify(sources.map(s=>s.id)))throw Error('Native enabled configuration mismatch');
  if(initialized.some(s=>!s.initialized||JSON.stringify(s.requested)!==JSON.stringify(s.declared)))throw Error('Native capability differs from saved platform preferences; no automatic expansion');
  success=true;
  console.log('NATIVE_LX_STAGE_OK',JSON.stringify({sources:4,platformPairs:initialized.reduce((n,s)=>n+s.requested.length,0),productionChanged:false}));
}finally{
  clearTimeout(timer);
  try{
    if(!success&&remote&&socket.readyState===WebSocket.OPEN){
      if(installed){await remote.updateExtensionSettings(extId,{enabledScripts:[]});await remote.uninstallExtension(extId);}
      if(stockDisabled)await remote.enableExtension('lx-api-source-loader');
      console.log('REFERENCE_ROLLBACK_COMPLETE');
    }
  }finally{
    if(staging)fs.rmSync(staging,{recursive:true,force:true});
    if(socket.readyState===WebSocket.OPEN)socket.close(4001,'logout');
    else if(socket.readyState===WebSocket.CONNECTING)socket.close();
    setTimeout(()=>process.exit(process.exitCode??0),1500).unref();
  }
}
