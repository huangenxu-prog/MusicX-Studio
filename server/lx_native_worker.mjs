// Thin transport to the official, already running Any Listen LX extension.
// No source execution, source selection, metadata requests or media proxy here.
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const data=process.env.STUDIO_LX_REFERENCE_DATA||'/var/lib/musicxstudio-reference-anylisten';
const port=Number(process.env.STUDIO_LX_REFERENCE_PORT||9500);
const extId='musicxstudio-lx-direct';
const socketPath=process.argv[2];
if(!socketPath)throw Error('Unix socket path required');
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire(process.env.STUDIO_LX_REFERENCE_RPC_PACKAGE||'/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const proof=createHash('sha256').update(config.password+salt).digest('hex');
const auth=await fetch('http://127.0.0.1:'+port+'/api/ipc/ah',{
  method:'POST',headers:{m:proof,s:salt},signal:AbortSignal.timeout(10000)
});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('LX host authentication failed');
const ws=new WebSocket('ws://127.0.0.1:'+port+'/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
await new Promise((resolve,reject)=>{
  const timer=setTimeout(()=>reject(Error('LX host connection timeout')),10000);
  ws.addEventListener('open',()=>{clearTimeout(timer);resolve();},{once:true});
  ws.addEventListener('error',()=>{clearTimeout(timer);reject(Error('LX host connection failed'));},{once:true});
  ws.addEventListener('close',()=>{clearTimeout(timer);reject(Error('LX host closed'));},{once:true});
});
const noop=async()=>{};
const rpc=createMessage2Call({
  exposeObj:{extensionEvent:noop,settingChanged:noop,showMessageBox:noop,closeMessageBox:noop},
  timeout:30000,sendMessage:m=>ws.send(JSON.stringify(m)),
  onError:(_e,p)=>console.error('LX RPC error:',p.join('.')),
});
ws.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('LX RPC decode failed');}});
ws.addEventListener('close',()=>{rpc.destroy();process.exit(1);});
const ext=rpc.createRemoteGroup('extension',{timeout:30000});
const loaded=(await ext.getExtensionList()).find(e=>e.id===extId);
if(!loaded?.loaded)throw Error('Native direct LX extension is not loaded');
await rpc.remote.inited();
// The private resolver instance must not expose another music provider.
// This prevents an accidental call to the stock media-proxy extension.
async function directOnly(){
  const resources=(await ext.getResourceList()).resources??{};
  // The official host always includes internal WebDAV, which only handles
  // webdav tracks. Scope this check to the four supported music platforms.
  const platforms=new Set(['wy','tx','kw','kg']);
  const urls=(resources.musicUrl??[]).filter(r=>platforms.has(r.id));
  return [...platforms].every(p=>urls.some(r=>r.id===p&&r.extensionId===extId))
    &&urls.every(r=>r.extensionId===extId)&&!(resources.musicSearch??[]).length;
}
if(!await directOnly())throw Error('Reference host is not dedicated to direct LX');
const server=net.createServer(socket=>{
  let raw='',started=false;
  socket.setEncoding('utf8');
  socket.on('error',()=>{});
  socket.on('data',async chunk=>{
    if(started)return;
    raw+=chunk;
    if(Buffer.byteLength(raw)>8192){started=true;socket.end('null\n');return;}
    if(!raw.includes('\n'))return;
    started=true;
    let answer=null;
    try{
      const request=JSON.parse(raw.split('\n',1)[0]);
      const info=request.music_info;
      if(info?.isLocal!==false||info.meta?.source!==request.platform||
        String(info.meta?.musicId)!==request.track_id||!await directOnly())throw Error('Invalid LX request');
      const result=await rpc.remote.getMusicUrl({musicInfo:info,quality:request.quality,isRefresh:true});
      if(typeof result?.url==='string'&&typeof result.quality==='string')
        answer={url:result.url,quality:result.quality,track_id:request.track_id,
          resolved_source:request.platform,provider:'studio-lx',expires_in:0};
    }catch{console.error('LX request failed');}
    if(!socket.destroyed)socket.end(JSON.stringify(answer)+'\n');
  });
});
server.on('error',err=>{console.error('LX socket error:',err.code);process.exit(1);});
server.listen(socketPath,()=>{fs.chmodSync(socketPath,0o660);console.log('NATIVE_LX_SOCKET_READY');});
