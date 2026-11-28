// Import existing private source scripts through the official extension's local-file command.
// Source scripts remain on the server. Never modify the production inventory or enable sources here.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';

const base = 'http://127.0.0.1:9500';
const data = '/var/lib/musicxstudio-reference-anylisten';
const extId = 'lx-api-source-loader';
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const md5 = script => createHash('md5').update(script.trim()).digest('hex');
const python = 'import sqlite3,json,base64; c=sqlite3.connect("file:/var/lib/musicxstudio/lx-private/inventory.db?mode=ro",uri=True); print(json.dumps({"imported":[[f,json.loads(m),base64.b64encode(b).decode() if b else None] for f,m,b in c.execute("SELECT source.fingerprint,source.metadata,script.body FROM source LEFT JOIN script USING(fingerprint)")],"preferences":[json.loads(m) for m, in c.execute("SELECT metadata FROM preference")]}))';
const inventory = JSON.parse(execFileSync('python3', ['-c', python], {maxBuffer: 12 * 1024 * 1024}));
const bundled = JSON.parse(fs.readFileSync(fileURLToPath(new URL('../MusicX/Resources/BundledLXSources.json', import.meta.url)), 'utf8'));
const sources = [];
for (const [fingerprint, meta, encoded] of inventory.imported) {
  if (!meta.requested_platforms?.length) continue;
  if (!encoded) throw new Error('Missing imported source: ' + meta.name);
  const bytes = Buffer.from(encoded, 'base64');
  if (sha256(bytes) !== fingerprint) throw new Error('Imported source hash mismatch: ' + meta.name);
  sources.push({name: meta.name, script: bytes.toString('utf8')});
}
for (const pref of inventory.preferences) {
  if (!pref.requested_platforms?.length) continue;
  const row = bundled.find(item => item.id === pref.id);
  if (!row || sha256(row.contents) !== row.sha256) throw new Error('Bundled source missing or hash mismatch: ' + pref.id);
  sources.push({name: row.name, script: row.contents});
}
if (sources.length !== 9 || new Set(sources.map(s => md5(s.script))).size !== 9) {
  throw new Error('Unexpected source inventory; expected nine unique configured sources, found ' + sources.length);
}
const config = createRequire(import.meta.url)(path.join(data, 'config.cjs'));
const requireClient = createRequire('/opt/musicxstudio-reference/rpc-client/package.json');
const lib = await import(pathToFileURL(requireClient.resolve('message2call')).href);
const createMessage2Call = lib.createMessage2Call ?? lib.default?.createMessage2Call;
const salt = randomBytes(16).toString('hex');
const response = await fetch(base + '/api/ipc/ah', {
  method:'POST', headers:{m:sha256(config.password + salt),s:salt},signal:AbortSignal.timeout(10000),
});
const token = response.headers.get('token');
if (!response.ok || !token) throw new Error('Reference authentication failed: HTTP ' + response.status);
const socket = new WebSocket('ws://127.0.0.1:9500/api/ipc/socket?m=' + encodeURIComponent(token) + '&t=main');
let rpc, timer, staging;
let selected = [];
const noop = async () => {};
try {
  await new Promise((resolve,reject)=>{
    timer=setTimeout(()=>reject(new Error('WebSocket timeout')),10000);
    socket.addEventListener('open',resolve,{once:true});
    socket.addEventListener('error',()=>reject(new Error('WebSocket error')),{once:true});
    socket.addEventListener('close',()=>reject(new Error('WebSocket closed')),{once:true});
  });
  clearTimeout(timer);
  rpc=createMessage2Call({
    exposeObj:{
      async showOpenBox(_key,id) {
        if(id!==extId) throw new Error('Unexpected file dialog');
        return [...selected];
      },
      async showMessageBox(_key,id,options) {
        if(id===extId) console.log('Official extension message type:',options?.type ?? 'unknown');
        return undefined;
      },
      closeMessageBox:noop, extensionEvent:noop, settingChanged:noop,
    },
    timeout:60000,
    sendMessage:message=>socket.send(JSON.stringify(message)),
    onError:(_error, p)=>console.error('RPC error:',p.join('.')),
  });
  socket.addEventListener('message',({data:message})=>{
    if(message==='ping') return;
    try {rpc.message(JSON.parse(message));} catch {console.error('RPC message processing failed');}
  });
  socket.addEventListener('close',()=>rpc.destroy());
  const remote=rpc.createRemoteGroup('extension',{timeout:60000});
  const installed=(await remote.getExtensionList()).find(e=>e.id===extId && e.version==='0.1.7');
  if(!installed?.loaded) throw new Error('Official extension is not loaded');
  const fields=['importedScriptSources','enabledScripts','enabledCache'];
  const getConfig=()=>remote.getExtensionConfigValues(extId,fields);
  const before=await getConfig();
  const prior=before.importedScriptSources ?? [];
  if(!Array.isArray(prior)) throw new Error('Unexpected official source configuration');
  if((before.enabledScripts ?? []).length || before.enabledCache===true) throw new Error('Expected inactive source configuration and disabled cache');
  const ids=new Set(prior.map(s=>s.id));
  const missing=sources.filter(s=>!ids.has(md5(s.script)));
  console.log('Inventory:',sources.length,'Already imported:',sources.length-missing.length,'Missing:',missing.length);
  if(missing.length){
    const owner=fs.statSync(data);
    staging=fs.mkdtempSync(path.join(data,'temp','source-import-'));
    fs.chmodSync(staging,0o700); fs.chownSync(staging,owner.uid,owner.gid);
    selected=missing.map((s,i)=>{
      const p=path.join(staging,'source-'+String(i+1).padStart(2,'0')+'.js');
      fs.writeFileSync(p,s.script,{mode:0o600,flag:'wx'});
      fs.chownSync(p,owner.uid,owner.gid);
      return p;
    });
    await rpc.remote.inited();
    await rpc.remote.executeCommand(extId+':addLocalSource',[]);
  }
  const after=await getConfig();
  const rows=after.importedScriptSources ?? [];
  const byId=new Map(rows.map(s=>[s.id,s]));
  let failed=0;
  for(const s of sources){
    const actual=byId.get(md5(s.script));
    console.log(s.name+': '+(actual?'IMPORTED':'NOT IMPORTED'));
    if(!actual) failed++;
  }
  console.log('Enabled source count:',(after.enabledScripts ?? []).length);
  console.log('Cache enabled:',after.enabledCache===true);
  if(failed || (after.enabledScripts ?? []).length || after.enabledCache===true) throw new Error('Import verification failed; inspect reference logs');
  console.log('All nine sources imported by official extension; none enabled.');
} finally {
  clearTimeout(timer);
  if(staging) fs.rmSync(staging,{recursive:true,force:true});
  if(socket.readyState===WebSocket.OPEN) socket.close(4001,'logout');
  else if(socket.readyState===WebSocket.CONNECTING) socket.close();
  setTimeout(()=>process.exit(process.exitCode ?? 0),1500).unref();
}
