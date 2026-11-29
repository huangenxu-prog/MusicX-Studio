// Metadata-only transport to the audited official Any Listen extension. No provider implementation.
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const data=process.env.STUDIO_METADATA_DATA||'/var/lib/musicxstudio-metadata';
const port=Number(process.env.STUDIO_METADATA_PORT||9501);
const extId='online-metadata';
const socketPath=process.argv[2];
if(!socketPath)throw Error('Unix socket path required');
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire(process.env.STUDIO_METADATA_RPC_PACKAGE||'/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const proof=createHash('sha256').update(config.password+salt).digest('hex');
const auth=await fetch('http://127.0.0.1:'+port+'/api/ipc/ah',{
  method:'POST',headers:{m:proof,s:salt},signal:AbortSignal.timeout(10000)
});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('Metadata host authentication failed');
const ws=new WebSocket('ws://127.0.0.1:'+port+'/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
await new Promise((resolve,reject)=>{
  const timer=setTimeout(()=>reject(Error('Metadata host connection timeout')),10000);
  ws.addEventListener('open',()=>{clearTimeout(timer);resolve();},{once:true});
  ws.addEventListener('error',()=>{clearTimeout(timer);reject(Error('Metadata host connection failed'));},{once:true});
  ws.addEventListener('close',()=>{clearTimeout(timer);reject(Error('Metadata host closed'));},{once:true});
});
const noop=async()=>{};
const rpc=createMessage2Call({
  exposeObj:{extensionEvent:noop,settingChanged:noop,showMessageBox:noop,closeMessageBox:noop},
  timeout:30000,sendMessage:m=>ws.send(JSON.stringify(m)),
  onError:(_e,p)=>console.error('Metadata RPC error:',p.join('.')),
});
ws.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('Metadata RPC decode failed');}});
ws.addEventListener('close',()=>{rpc.destroy();process.exit(1);});
const ext=rpc.createRemoteGroup('extension',{timeout:30000});

const platforms=['wy','tx','kg','kw'];
const required=['musicSearch','songlistSearch','songlist','topSongs','musicPic','musicLyric'];
const loaded=(await ext.getExtensionList()).find(e=>e.id===extId);
if(!loaded?.loaded||loaded.version!=='0.4.11')throw Error('Official metadata extension not ready');
await rpc.remote.inited();
let ready=false;
for(let i=0;i<40;i++){
  const resources=(await ext.getResourceList()).resources??{};
  if((resources.musicUrl??[]).some(r=>platforms.includes(r.id)))throw Error('Playback provider on metadata host');
  ready=platforms.every(p=>required.every(op=>(resources[op]??[]).some(r=>r.id===p&&r.extensionId===extId)));
  if(ready)break;
  await new Promise(r=>setTimeout(r,250));
}
if(!ready)throw Error('Metadata resources not ready');
const actions=new Set(['musicSearch','songlistSearch','songlistDetail','topSongs','topSongsDate','topSongsDetail','songlist','getMusicPic','getMusicLyric']);
function params(r){
  if(!actions.has(r.action)||!platforms.includes(r.source))throw Error('Unsupported metadata action');
  const p={source:r.source,extensionId:extId};
  function str(key,required=true){
    const s=r[key];
    if(typeof s!=='string'||s.length>128||(required&&!s.trim()))throw Error('Invalid '+key);
    p[key]=s;
  }
  if(['musicSearch','songlistSearch','songlistDetail','topSongsDetail'].includes(r.action)){
    if(!Number.isInteger(r.page)||r.page<1||r.page>100||!Number.isInteger(r.limit)||r.limit<1||r.limit>100)throw Error('Invalid pagination');
    p.page=r.page;p.limit=r.limit;
  }
  if(r.action==='musicSearch')str('name');
  if(r.action==='songlistSearch')str('keyword');
  if(['songlistDetail','topSongsDate','topSongsDetail'].includes(r.action))str('id');
  if(r.action==='topSongsDetail')str('date',false);
  if(r.action==='songlist'){
    if(!['wy','tx'].includes(r.source)||r.sort!==(r.source==='wy'?'hot':'-1')||r.tag!==''||r.page!==1)throw Error('Unsupported featured list');
    p.sort=r.sort;p.tag='';p.page=1;
  }
  if(['getMusicPic','getMusicLyric'].includes(r.action)){
    const info=r.musicInfo,m=info?.meta;
    if(info?.isLocal!==false||m?.source!==r.source||!['string','number'].includes(typeof m.musicId)||!String(m.musicId).trim()||String(m.musicId).length>128)throw Error('Invalid metadata identity');
    if(typeof info.name!=='string'||!info.name||info.name.length>512||typeof info.singer!=='string'||info.singer.length>512)throw Error('Invalid track text');
    // Keep only actual platform identity fields. Never accept file paths, URLs or proxy arguments.
    const meta={source:r.source,musicId:m.musicId,qualitys:{},createTime:0,posTime:0,updateTime:0};
    for(const key of ['albumName','albumId','albumMid','songId','strMediaMid','hash','albumAudioId','_interval']){
      const v=m[key];if(v==null)continue;
      if((typeof v==='string'&&v.length<=512)||(typeof v==='number'&&Number.isFinite(v)))meta[key]=v;
      else throw Error('Invalid metadata field');
    }
    p.musicInfo={id:r.source+'_'+String(m.musicId),isLocal:false,name:info.name,singer:info.singer,interval:typeof info.interval==='string'&&/^\d{1,4}:\d{2}$/.test(info.interval)?info.interval:null,meta};
    p.isRefresh=true;
  }
  return p;
}
let inflight=0;
const server=net.createServer(socket=>{
  let raw='',started=false;
  socket.setEncoding('utf8');
  socket.setTimeout(45000,()=>socket.destroy());
  socket.on('error',()=>{});
  socket.on('data',async chunk=>{
    if(started)return;
    raw+=chunk;
    if(Buffer.byteLength(raw)>8192){started=true;socket.end('{"ok":false}\n');return;}
    if(!raw.includes('\n'))return;
    started=true;
    if(inflight>=8){socket.end('{"ok":false,"error":"busy"}\n');return;}
    inflight++;
    let reply;
    try{
      const r=JSON.parse(raw.split('\n',1)[0]);
      const p=params(r);
      const result=await rpc.remote[r.action](p);
      reply=JSON.stringify({ok:true,result});
      if(Buffer.byteLength(reply)>16000000)throw Error('Response limit');
    }catch(e){console.error('Metadata request failed:',String(e?.message??e).slice(0,120));reply=JSON.stringify({ok:false,error:'metadata unavailable'});}
    finally{inflight--;}
    if(!socket.destroyed)socket.end(reply+'\n');
  });
});
server.maxConnections=24;
server.on('error',err=>{console.error('Metadata socket error:',err.code);process.exit(1);});
server.listen(socketPath,()=>{fs.chmodSync(socketPath,0o660);console.log('METADATA_SOCKET_READY');});
