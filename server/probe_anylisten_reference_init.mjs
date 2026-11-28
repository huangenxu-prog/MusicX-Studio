// Probe only source initialization in the isolated official reference service.
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

const extId='lx-api-source-loader';
const config=createRequire(import.meta.url)('/var/lib/musicxstudio-reference-anylisten/config.cjs');
const req=createRequire('/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const response=await fetch('http://127.0.0.1:9500/api/ipc/ah',{
  method:'POST',headers:{m:createHash('sha256').update(config.password+salt).digest('hex'),s:salt},
  signal:AbortSignal.timeout(10000),
});
const token=response.headers.get('token');
if(!response.ok||!token)throw new Error('Authentication failed: HTTP '+response.status);
const socket=new WebSocket('ws://127.0.0.1:9500/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
let rpc, timer, remote, changed=false;
const noop=async()=>{};
try{
  await new Promise((resolve,reject)=>{
    timer=setTimeout(()=>reject(new Error('WebSocket timeout')),10000);
    socket.addEventListener('open',resolve,{once:true});
    socket.addEventListener('error',()=>reject(new Error('WebSocket error')),{once:true});
    socket.addEventListener('close',()=>reject(new Error('WebSocket closed')),{once:true});
  });
  clearTimeout(timer);
  rpc=createMessage2Call({
    exposeObj:{extensionEvent:noop,settingChanged:noop,closeMessageBox:noop,showMessageBox:noop},
    timeout:30000,sendMessage:m=>socket.send(JSON.stringify(m)),
    onError:(_e,p)=>console.error('RPC error:',p.join('.')),
  });
  socket.addEventListener('message',({data})=>{
    if(data!=='ping')try{rpc.message(JSON.parse(data));}catch{console.error('RPC decode failed');}
  });
  socket.addEventListener('close',()=>rpc.destroy());
  remote=rpc.createRemoteGroup('extension',{timeout:30000});
  const extension=(await remote.getExtensionList()).find(e=>e.id===extId);
  if(!extension?.loaded||extension.version!=='0.1.7')throw new Error('Expected loaded official extension v0.1.7');
  const fields=['importedScriptSources','enabledScripts','enabledCache','enabledSourceLogout'];
  const getConfig=()=>remote.getExtensionConfigValues(extId,fields);
  const before=await getConfig();
  if((before.enabledScripts??[]).length||before.enabledCache===true)throw new Error('Expected disabled sources and cache');
  const names=process.argv.slice(2);
  const imported=before.importedScriptSources??[];
  if(!names.length&&imported.length!==9)throw new Error('Expected all nine imported sources');
  const sources=names.length?names.map(name=>{
    const found=imported.filter(s=>s.name.toLowerCase().includes(name.toLowerCase()));
    if(found.length!==1)throw new Error('Source name missing or ambiguous: '+name);
    return found[0];
  }):imported;
  const matrix=[];
  const platforms=['wy','tx','kw','kg'];
  const inventory=JSON.parse(execFileSync('python3',['-c',
    'import sqlite3,json,base64; c=sqlite3.connect("file:/var/lib/musicxstudio/lx-private/inventory.db?mode=ro",uri=True); print(json.dumps({"imported":[[f,json.loads(m),base64.b64encode(b).decode()] for f,m,b in c.execute("SELECT source.fingerprint,source.metadata,script.body FROM source JOIN script USING(fingerprint)")],"preferences":[json.loads(m) for m, in c.execute("SELECT metadata FROM preference")]}))'
  ],{maxBuffer:12*1024*1024}));
  const hash=(type,value)=>createHash(type).update(value).digest('hex');
  const toggles=new Map();
  function record(script,meta){
    if(!Array.isArray(meta.requested_platforms))throw Error('Missing saved platform preferences');
    const id=hash('md5',script.trim());
    if(toggles.has(id))throw Error('Duplicate source configuration');
    toggles.set(id,meta.requested_enabled===false?[]:platforms.filter(p=>meta.requested_platforms.includes(p)));
  }
  for(const [fingerprint,meta,encoded] of inventory.imported){
    const bytes=Buffer.from(encoded,'base64');
    if(hash('sha256',bytes)!==fingerprint)throw Error('Inventory script hash mismatch');
    record(bytes.toString('utf8'),meta);
  }
  const bundled=JSON.parse(fs.readFileSync(fileURLToPath(new URL('../MusicX/Resources/BundledLXSources.json',import.meta.url)),'utf8'));
  for(const pref of inventory.preferences){
    const item=bundled.find(s=>s.id===pref.id);
    if(!item||hash('sha256',item.contents)!==item.sha256)throw Error('Bundled script identity mismatch');
    record(item.contents,pref);
  }
  for(const source of sources)if(!toggles.has(source.id))throw Error('Missing exact source preferences: '+source.name);

  const getLogs=async()=>{
    const rows=await remote.getExtensionLastLogs(extId);
    const logs=rows.find(r=>r.id===extId)?.logs??'';
    return (typeof logs==='string'?logs:JSON.stringify(logs)).split(/\r?\n|\\n/);
  };
  await rpc.remote.inited();
  for(const source of sources){
    const requested=toggles.get(source.id);
    if(!requested.length){matrix.push({name:source.name,id:source.id,initialization:'DISABLED',requested,platforms:{}});continue;}
    const old=await getLogs();
    const oldSet=new Set(old);
    changed=true;
    await remote.updateExtensionSettings(extId,{enabledScripts:[source.id]});
    let status='NO_INIT_EVENT', capabilities='';
    for(let i=0;i<20;i++){
      await sleep(1000);
      const recent=(await getLogs()).filter(l=>!oldSet.has(l));
      const relevant=recent.filter(l=>l.includes('['+source.name+']'));
      const success=relevant.find(l=>l.includes('Init successfully:'));
      if(success){
        status='INIT_OK';
        const declared=success.split('Init successfully:')[1]??'';
        capabilities=[...declared.matchAll(/\b(wy|tx|kw|kg|mg):\s*([\w|]+)/g)].map(m=>m[1]+':'+m[2]).join('; ');
        break;
      }
      if(relevant.some(l=>l.includes('Init failed:'))){status='INIT_FAILED';break;}
    }
    const declared=Object.fromEntries(capabilities.split('; ').filter(Boolean).map(v=>v.split(':')));
    const cells=Object.fromEntries(requested.map(p=>[p,status!=='INIT_OK'?status:
      declared[p]?{status:'declared',qualities:declared[p].split('|')}:capabilities?'not_declared':'capabilities_unknown']));
    matrix.push({name:source.name,id:source.id,initialization:status,requested,platforms:cells});
    console.log(JSON.stringify(matrix.at(-1)));
    await remote.updateExtensionSettings(extId,{enabledScripts:[]});
    await sleep(1000);
  }
  console.log('SOURCE_PLATFORM_MATRIX '+JSON.stringify(matrix));
  console.log('INITIALIZATION_SUMMARY '+JSON.stringify({tested:matrix.length,ok:matrix.filter(s=>s.initialization==='INIT_OK').length,enabledPairs:matrix.reduce((n,s)=>n+s.requested.length,0),declaredPairs:matrix.reduce((n,s)=>n+Object.values(s.platforms).filter(p=>p?.status==='declared').length,0),playbackVerified:0}));
}finally{
  clearTimeout(timer);
  try{
    if(changed&&remote&&socket.readyState===WebSocket.OPEN){
      await remote.updateExtensionSettings(extId,{enabledScripts:[]});
      const final=await remote.getExtensionConfigValues(extId,['enabledScripts','enabledCache']);
      console.log('Restored enabled source count:',(final.enabledScripts??[]).length,'Cache enabled:',final.enabledCache===true);
      if((final.enabledScripts??[]).length||final.enabledCache===true)throw new Error('Reference configuration restoration failed');
    }
  }finally{
    if(socket.readyState===WebSocket.OPEN)socket.close(4001,'logout');
    else if(socket.readyState===WebSocket.CONNECTING)socket.close();
  }
}
