// Read-only capability audit of the already running official metadata host.
// No production gateway or bridge changes, no audio resolution, no lyric text logging.
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const data=process.env.STUDIO_METADATA_DATA||'/opt/musicxstudio/metadata-audit.YWKsui/data';
const port=Number(process.env.STUDIO_METADATA_PORT||9501);
const extId='online-metadata';
const config=createRequire(import.meta.url)(path.join(data,'config.cjs'));
const req=createRequire(process.env.STUDIO_METADATA_RPC_PACKAGE||'/opt/musicxstudio/metadata-audit.YWKsui/rpc/package.json');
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
ws.addEventListener('close',()=>{rpc.destroy();});
const ext=rpc.createRemoteGroup('extension',{timeout:30000});

const platforms=['wy','tx','kg','kw'];
const required=['musicSearch','songlistSearch','songlist','topSongs'];
const loaded=(await ext.getExtensionList()).find(e=>e.id===extId);
if(!loaded?.loaded||loaded.version!=='0.4.11')throw Error('Official metadata extension not ready');
await rpc.remote.inited();

let failures=0;
async function probe(name,fn){
  const start=performance.now();
  try{const details=await fn();console.log(JSON.stringify({test:name,ok:true,ms:Math.round(performance.now()-start),...details}));}
  catch(e){failures++;console.log(JSON.stringify({test:name,ok:false,ms:Math.round(performance.now()-start),error:String(e?.message??e).slice(0,160)}));}
}
function rows(result){
  const list=Array.isArray(result)?result:result?.list;
  if(!Array.isArray(list)||!list.length)throw Error('Empty list');
  return list;
}
const common=source=>({extensionId:extId,source});
const publicAPI=async params=>{
  const url=new URL('http://127.0.0.1:8734/api/v1/content');
  for(const [k,v] of Object.entries({refresh:'true',limit:12,...params}))url.searchParams.set(k,v);
  const resp=await fetch(url,{signal:AbortSignal.timeout(65000)});
  if(!resp.ok)throw Error('HTTP '+resp.status);
  return rows(await resp.json());
};
try{
  const resources=(await ext.getResourceList()).resources??{};
  if((resources.musicUrl??[]).some(r=>platforms.includes(r.id)))throw Error('Wrong host: playback provider present');
  console.log('RESOURCE_CAPABILITIES',JSON.stringify(Object.fromEntries(Object.entries(resources).map(([k,v])=>[k,v.filter(r=>r.extensionId===extId).map(r=>r.id)]))));
  // NetEase's documented public list is hot, not personalized recommendations.
  // Audit only: never silently equate it with personalized daily recommendations.
  for(const [source,sort] of [['wy','hot'],['tx','-1']]){
    await probe('featured-'+source,async()=>{
      const p=common(source);
      const lists=rows(await rpc.remote.songlist({...p,sort,tag:'',page:1}));
      const first=lists[0];
      const result=await rpc.remote.songlistDetail({...p,id:String(first.id),page:1,limit:100});
      const tracks=rows(result);
      if(!tracks.every(x=>x.meta?.source===source&&x.meta?.musicId))throw Error('Invalid track identity');
      if(result.total!==tracks.length)throw Error('First playlist requires additional pagination');
      return {sort,playlistCount:lists.length,firstId:String(first.id),firstName:first.name,trackCount:tracks.length};
    });
  }
  await Promise.all(platforms.map(async source=>{
    let tracks=[];
    await probe('sample-'+source,async()=>{
      tracks=rows(await rpc.remote.musicSearch({...common(source),name:'hello',page:1,limit:10})).filter(x=>x.meta?.source===source&&x.isLocal===false&&x.meta?.musicId);
      if(!tracks.length)throw Error('No valid sample tracks');
      return {count:tracks.length,withPicture:tracks.filter(x=>x.meta?.picUrl).length};
    });
    if(!tracks.length)return;
    await probe('artwork-'+source,async()=>{
      let hits=0;
      for(const musicInfo of tracks.slice(0,3)){
        try{const result=await rpc.remote.getMusicPic({musicInfo,isRefresh:true});const url=typeof result==='string'?result:result?.url;if(typeof url==='string'&&/^https?:\/\//.test(url))hits++;}catch{}
      }
      if(!hits)throw Error('No valid artwork URL in 3 samples');
      return {successful:hits,sampled:Math.min(tracks.length,3)};
    });
    await probe('lyrics-'+source,async()=>{
      let hits=0,translated=0;
      for(const musicInfo of tracks.slice(0,3)){
        try{const result=await rpc.remote.getMusicLyric({musicInfo,isRefresh:true});const info=result?.info??result; if(typeof info?.lyric==='string'&&info.lyric.trim()){hits++;if(typeof info.tlyric==='string'&&info.tlyric.trim())translated++;}}catch{}
      }
      if(!hits)throw Error('No nonempty lyrics in 3 samples');
      return {successful:hits,sampled:Math.min(tracks.length,3),translated};
    });
  }));
  await probe('scene-public',async()=>{
    const tracks=await publicAPI({operation:'scene',keyword:'驾车'});
    const sources=[...new Set(tracks.map(x=>x.source))];
    if(!tracks.every(x=>x.sourceID&&x.title))throw Error('Missing identity');
    if(sources.length!==4)throw Error('Partial scene: '+sources.join(','));
    return {count:tracks.length,sources};
  });
  // Current album-search remains a legacy route; do not claim official album search exists.
  for(const source of platforms)await probe('legacy-album-search-'+source,async()=>{
    const tracks=await publicAPI({operation:'album-search',platform:source,keyword:'25'});
    if(!tracks.every(x=>x.source===source&&x.sourceID&&x.title))throw Error('Invalid identity');
    return {count:tracks.length,withAlbum:tracks.filter(x=>x.album).length};
  });
  console.log('REMAINING_AUDIT_FAILURES='+failures);
  process.exitCode=failures?1:0;
}finally{
  rpc.destroy();
  if(ws.readyState===WebSocket.OPEN)ws.close(4001,'logout');
  setTimeout(()=>process.exit(process.exitCode??0),1000).unref();
}
