// Exercise the official resolver using only a synthetic, loopback, two-byte fixture.
// No commercial music, external CDN, production service, or proxy playback is accessed.
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';

const data='/var/lib/musicxstudio-reference-anylisten';
const extId='lx-api-source-loader';
const hash=(type,text)=>createHash(type).update(text).digest('hex');
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire('/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const salt=randomBytes(16).toString('hex');
const auth=await fetch('http://127.0.0.1:9500/api/ipc/ah',{
  method:'POST',headers:{m:hash('sha256',config.password+salt),s:salt},signal:AbortSignal.timeout(10000)
});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('Reference authentication failed: HTTP '+auth.status);
const socket=new WebSocket('ws://127.0.0.1:9500/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
let rpc,remote,timer,staging,fixtureId,fixturePath,changed=false;
const requests=[];
const server=http.createServer((req,res)=>{
  if(req.url!=='/fixture.mp3'){res.writeHead(404);res.end();return;}
  requests.push({method:req.method,range:req.headers.range??null});
  if(req.method==='HEAD'){res.writeHead(200,{'Content-Type':'audio/mpeg','Content-Length':'2','Accept-Ranges':'bytes'});res.end();return;}
  if(req.method!=='GET'||req.headers.range!=='bytes=0-1'){res.writeHead(416);res.end();return;}
  res.writeHead(206,{'Content-Type':'audio/mpeg','Content-Length':'2','Content-Range':'bytes 0-1/2','Accept-Ranges':'bytes'});
  res.end(Buffer.from([0,0])); // Deliberately not a playable audio file.
});
const noop=async()=>{};
try{
  await new Promise((resolve,reject)=>{
    timer=setTimeout(()=>reject(Error('WebSocket timeout')),10000);
    socket.addEventListener('open',resolve,{once:true});
    socket.addEventListener('error',()=>reject(Error('WebSocket error')),{once:true});
    socket.addEventListener('close',()=>reject(Error('WebSocket closed')),{once:true});
  });
  clearTimeout(timer);
  rpc=createMessage2Call({
    exposeObj:{
      async showOpenBox(_key,id){if(id!==extId||!fixturePath)throw Error('Unexpected file dialog');return [fixturePath];},
      showMessageBox:noop,closeMessageBox:noop,extensionEvent:noop,settingChanged:noop,
    },
    timeout:30000,sendMessage:m=>socket.send(JSON.stringify(m)),
    onError:(_e,p)=>console.error('RPC error:',p.join('.')),
  });
  socket.addEventListener('message',({data:m})=>{
    if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('RPC decode failed');}
  });
  socket.addEventListener('close',()=>rpc.destroy());
  remote=rpc.createRemoteGroup('extension',{timeout:30000});
  const fields=['importedScriptSources','enabledScripts','enabledCache'];
  const getConfig=()=>remote.getExtensionConfigValues(extId,fields);
  const before=await getConfig();
  if((before.importedScriptSources??[]).length!==9||(before.enabledScripts??[]).length||before.enabledCache===true)throw Error('Expected nine imported, zero enabled, cache off');
  await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
  const url='http://127.0.0.1:'+server.address().port+'/fixture.mp3';
  const fixture='/*\n * @name StudioFixture\n * @version 1.0\n */\n'+
    'lx.on(lx.EVENT_NAMES.request, async ({source,action,info}) => {if(source!=="wy"||action!=="musicUrl"||String(info.musicInfo.songmid)!=="42")throw Error("Unexpected fixture input");return '+JSON.stringify(url)+';});\n'+
    'lx.send(lx.EVENT_NAMES.inited,{sources:{wy:{type:"music",actions:["musicUrl"],qualitys:["128k"]}}});\n';
  fixtureId=hash('md5',fixture.trim());
  const owner=fs.statSync(data);
  staging=fs.mkdtempSync(path.join(data,'temp','resolver-fixture-'));
  fs.chmodSync(staging,0o700);fs.chownSync(staging,owner.uid,owner.gid);
  fixturePath=path.join(staging,'studio-fixture.js');
  fs.writeFileSync(fixturePath,fixture,{mode:0o600});fs.chownSync(fixturePath,owner.uid,owner.gid);
  await rpc.remote.inited();
  changed=true;
  await rpc.remote.executeCommand(extId+':addLocalSource',[]);
  if(!(await getConfig()).importedScriptSources?.some(s=>s.id===fixtureId))throw Error('Fixture import not confirmed');
  await remote.updateExtensionSettings(extId,{enabledScripts:[fixtureId]});
  let initialized=false;
  for(let i=0;i<15;i++){
    await sleep(1000);
    const logs=JSON.stringify(await remote.getExtensionLastLogs(extId));
    if(logs.includes('[StudioFixture]Init successfully:')){initialized=true;break;}
  }
  if(!initialized)throw Error('Fixture initialization not confirmed');
  const now=Date.now();
  const musicInfo={id:'studio-fixture-'+now,name:'Studio controlled fixture',singer:'Studio',interval:'00:01',isLocal:false,meta:{musicId:'42',source:'wy',albumName:'Fixture',createTime:now,updateTime:now,posTime:0,qualitys:{'128k':{sizeStr:null}}}};
  const start=performance.now();
  const result=await rpc.remote.getMusicUrl({musicInfo,quality:'128k',isRefresh:true});
  console.log('Resolver response:',JSON.stringify({hasUrl:typeof result?.url==='string'&&!!result.url,quality:result?.quality,isFromCache:result?.isFromCache,ms:Math.round(performance.now()-start)}));
  console.log('Loopback fixture requests:',JSON.stringify(requests));
  if(!result?.url||result.isFromCache!==false||!requests.length||requests.some(r=>r.method==='GET'&&r.range!=='bytes=0-1'))throw Error('Fixture resolver verification failed');
  console.log('OFFICIAL_RESOLVER_FIXTURE_OK');
}finally{
  clearTimeout(timer);
  try{
    if(changed&&remote&&socket.readyState===WebSocket.OPEN){
      await remote.updateExtensionSettings(extId,{enabledScripts:[]});
      const current=await remote.getExtensionConfigValues(extId,['importedScriptSources']);
      await remote.updateExtensionSettings(extId,{importedScriptSources:(current.importedScriptSources??[]).filter(s=>s.id!==fixtureId)});
      await remote.restartExtension(extId);
      const final=await remote.getExtensionConfigValues(extId,['importedScriptSources','enabledScripts','enabledCache']);
      console.log('Restored:',JSON.stringify({imported:final.importedScriptSources?.length,enabled:final.enabledScripts?.length??0,cache:final.enabledCache===true}));
      if(final.importedScriptSources?.length!==9||(final.enabledScripts??[]).length||final.enabledCache===true)throw Error('Reference cleanup not confirmed');
    }
  }finally{
    if(staging)fs.rmSync(staging,{recursive:true,force:true});
    server.close();
    if(socket.readyState===WebSocket.OPEN)socket.close(4001,'logout');
    else if(socket.readyState===WebSocket.CONNECTING)socket.close();
  }
}
