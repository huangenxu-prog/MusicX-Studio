// Exercise only a synthetic source against the existing isolated Any Listen host.
// This never touches the production service or imports actual music sources.
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { spawn, execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { setTimeout as sleep } from 'node:timers/promises';

const data=process.env.STUDIO_LX_REFERENCE_DATA||'/var/lib/musicxstudio-reference-anylisten';
const port=Number(process.env.STUDIO_LX_REFERENCE_PORT||9500);
const baseURL='http://127.0.0.1:'+port;
const extId='musicxstudio-lx-direct';
const archive=path.resolve(process.argv[2] || '/nonexistent');
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire(process.env.STUDIO_LX_REFERENCE_RPC_PACKAGE||'/opt/musicxstudio-reference/rpc-client/package.json');
const lib=await import(pathToFileURL(req.resolve('message2call')).href);
const createMessage2Call=lib.createMessage2Call??lib.default?.createMessage2Call;
const hash=(type,s)=>createHash(type).update(s).digest('hex');
const salt=randomBytes(16).toString('hex');
const auth=await fetch(baseURL+'/api/ipc/ah',{
  method:'POST',headers:{m:hash('sha256',config.password+salt),s:salt},signal:AbortSignal.timeout(10000)
});
const token=auth.headers.get('token');
if(!auth.ok||!token)throw Error('Reference authentication failed');
const socket=new WebSocket('ws://127.0.0.1:'+port+'/api/ipc/socket?m='+encodeURIComponent(token)+'&t=main');
let rpc,remote,timer,staging,fixturePath,bridge,installed=false;
const requests=[];
const server=http.createServer((req,res)=>{
  requests.push({method:req.method,path:req.url,range:req.headers.range??null});
  if(req.url==='/metadata'&&req.method==='GET'){
    res.writeHead(200,{'Content-Type':'application/json'});
    res.end(JSON.stringify({ok:true}));
  }else{
    // There is no audio fixture. Any media request is a test failure.
    res.writeHead(404);res.end();
  }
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
      async showOpenBox(_key,id){if(id!==extId||!fixturePath)throw Error('Unexpected dialog');return [fixturePath];},
      showMessageBox:noop,closeMessageBox:noop,extensionEvent:noop,settingChanged:noop,
    },
    timeout:30000,sendMessage:m=>socket.send(JSON.stringify(m)),
    onError:(_e,p)=>console.error('RPC error:',p.join('.')),
  });
  socket.addEventListener('message',({data:m})=>{if(m!=='ping')try{rpc.message(JSON.parse(m));}catch{console.error('RPC decode failed');}});
  socket.addEventListener('close',()=>rpc.destroy());
  remote=rpc.createRemoteGroup('extension',{timeout:30000});
  const extensions=await remote.getExtensionList();
  if(extensions.some(e=>e.id===extId))throw Error('Existing direct extension: use a fresh reference instance');
  if(extensions.some(e=>e.id==='lx-api-source-loader')){
    const stock=await remote.getExtensionConfigValues('lx-api-source-loader',['enabledScripts']);
    if((stock.enabledScripts??[]).length)throw Error('Reference sources must be inactive');
  }
  const parsed=await remote.downloadAndParseExtension(archive);
  if(parsed?.id!==extId||parsed.version!=='0.1.7')throw Error('Unexpected local package identity');
  await remote.installExtension(parsed);installed=true;
  if(!(await remote.getExtensionList()).find(e=>e.id===extId)?.enabled)await remote.enableExtension(extId);
  if(!(await remote.getExtensionList()).find(e=>e.id===extId)?.loaded)throw Error('Direct extension did not load');
  await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
  const base='http://127.0.0.1:'+server.address().port;
  const fixture='/*\n * @name StudioNativeFixture\n * @version 1.0\n */\n'+
    'let count=0;\n'+
    'lx.on(lx.EVENT_NAMES.request,async ({source,action,info})=>{'+
    'if(source!=="wy"||action!=="musicUrl"||String(info.musicInfo.songmid)!=="42")throw Error("unexpected fixture");'+
    'await new Promise((resolve,reject)=>lx.request('+JSON.stringify(base+'/metadata')+',{method:"GET"},(err,resp)=>err||resp.statusCode!==200?reject(Error("metadata")):resolve()));'+
    'return '+JSON.stringify(base+'/fixture.mp3?n=')+'+(++count);});\n'+
    'lx.send(lx.EVENT_NAMES.inited,{sources:{wy:{type:"music",actions:["musicUrl"],qualitys:["128k"]}}});\n';
  const fixtureId=hash('md5',fixture.trim());
  const owner=fs.statSync(data);
  staging=fs.mkdtempSync(path.join(data,'temp','native-lx-fixture-'));
  fs.chmodSync(staging,0o700);fs.chownSync(staging,owner.uid,owner.gid);
  fixturePath=path.join(staging,'studio-native-fixture.js');
  fs.writeFileSync(fixturePath,fixture,{mode:0o600});fs.chownSync(fixturePath,owner.uid,owner.gid);
  await rpc.remote.inited();
  // Upstream publishes its command/resource list on a 500ms throttle.
  // Wait for the actual registration event rather than assuming load is enough.
  let commandReady=false;
  for(let i=0;i<30;i++){
    const list=await remote.getResourceList();
    if(list?.commands?.some(command=>command.fullCommand===extId+':addLocalSource')){
      commandReady=true;break;
    }
    await sleep(200);
  }
  if(!commandReady)throw Error('Official import command registration not confirmed');
  await rpc.remote.executeCommand(extId+':addLocalSource',[]);
  const getConfig=()=>remote.getExtensionConfigValues(extId,['importedScriptSources','enabledScripts']);
  if(!(await getConfig()).importedScriptSources?.some(s=>s.id===fixtureId))throw Error('Official import failed');
  await remote.updateExtensionSettings(extId,{enabledScripts:[fixtureId]});
  let ready=false;
  for(let i=0;i<15;i++){
    await sleep(1000);
    if(JSON.stringify(await remote.getExtensionLastLogs(extId)).includes('[StudioNativeFixture]Init successfully:')){ready=true;break;}
  }
  if(!ready)throw Error('Official isolate initialization not confirmed');
  const now=Date.now();
  const musicInfo={id:'studio-native-fixture-'+now,name:'Synthetic fixture',singer:'Studio',interval:'00:01',isLocal:false,meta:{musicId:'42',source:'wy',albumName:'Fixture',createTime:now,updateTime:now,posTime:0,qualitys:{'128k':{sizeStr:null}}}};
  for(let i=1;i<=2;i++){
    const result=await rpc.remote.getMusicUrl({musicInfo,quality:'128k',isRefresh:true});
    if(result?.url!==base+'/fixture.mp3?n='+i||result.quality!=='128k')throw Error('Direct URL or persistent script state mismatch');
  }
  // Test the real Studio Python adapter through the native transport.
  const bridgeSocket=path.join(staging,'bridge.sock');
  bridge=spawn(process.execPath,[fileURLToPath(new URL('./lx_native_worker.mjs',import.meta.url)),bridgeSocket],{stdio:'inherit'});
  for(let i=0;i<50&&!fs.existsSync(bridgeSocket);i++){
    if(bridge.exitCode!==null)throw Error('Native transport exited');
    await sleep(100);
  }
  if(!fs.existsSync(bridgeSocket))throw Error('Native transport did not start');
  const call=async quality=>{
    const {stdout}=await promisify(execFile)('python3',['-c',
      'import json,sys; from server.lx_ipc import resolve_local; print(json.dumps(resolve_local("42",{"source":"wy","sourceID":"42","title":"Synthetic fixture","artist":"Studio","duration":1},path=sys.argv[1],quality=sys.argv[2])))',
      bridgeSocket,quality],{cwd:fileURLToPath(new URL('..',import.meta.url))});
    return JSON.parse(stdout);
  };
  const throughStudio=await call('flac');
  if(throughStudio?.url!==base+'/fixture.mp3?n=3'||throughStudio.quality!=='128k'||throughStudio.track_id!=='42')throw Error('Studio transport or native quality fallback failed');
  if(requests.length!==3||requests.some(r=>r.method!=='GET'||r.path!=='/metadata'||r.range!==null))throw Error('Unexpected media access');
  await remote.updateExtensionSettings(extId,{enabledScripts:[]});
  if((await getConfig()).enabledScripts?.length)throw Error('Native disable failed');
  await sleep(1000);
  if(await call('128k')!==null||requests.length!==3)throw Error('Disabled source was still called');
  console.log('NATIVE_LX_FIXTURE_OK',JSON.stringify({resolves:3,metadataRequests:3,mediaRequests:0,persistent:true,nativeManagement:true,studioTransport:true}));
}finally{
  clearTimeout(timer);
  if(bridge)bridge.kill();
  try{
    if(installed&&remote&&socket.readyState===WebSocket.OPEN){
      await remote.updateExtensionSettings(extId,{enabledScripts:[]});
      await remote.uninstallExtension(extId);
    }
  }finally{
    if(staging)fs.rmSync(staging,{recursive:true,force:true});
    server.close();
    if(socket.readyState===WebSocket.OPEN)socket.close(4001,'logout');
    else if(socket.readyState===WebSocket.CONNECTING)socket.close();
    setTimeout(()=>process.exit(process.exitCode??0),1500).unref();
  }
}
