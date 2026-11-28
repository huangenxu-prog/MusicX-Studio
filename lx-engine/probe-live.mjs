// One-shot LX live resolution over a local metadata broker. No media GET.
import fs from 'node:fs';
import vm from 'node:vm';
import net from 'node:net';
const [bundlePath,scriptPath,socketPath]=process.argv.slice(2);
const start=Date.now(), timers=new Map();
let seq=0,requests=0,phase='registration',status='error',platforms={},host=null,deadline,candidate=null,returnURL=false;
const errors={};
let failure=null,scheme=null,brokerTimeoutMs=6500;
function metadataRequest(opts) {
  requests++;
  return new Promise((resolve,reject)=>{
    const socket=net.createConnection(socketPath);
    let data='',settled=false;
    function finish(error,value) {
      if(settled)return;settled=true;socket.destroy();
      if(error){errors[error]=(errors[error]||0)+1;reject(Error(error));}
      else resolve(value);
    }
    socket.setEncoding('utf8');
    socket.setTimeout(brokerTimeoutMs,()=>finish('broker_timeout'));
    socket.on('error',()=>finish('broker_connection'));
    socket.on('connect',()=>{try{socket.write(JSON.stringify(opts)+'\n');}catch{finish('request_encoding');}});
    socket.on('data',chunk=>{
      data+=chunk;if(data.length>400000){finish('response_limit');return;}
      if(!data.includes('\n'))return;
      try{const answer=JSON.parse(data.split('\n',1)[0]);if(answer.ok)finish(null,answer.result);else finish(answer.error||'broker_error');}
      catch{finish('response_encoding');}
    });
    socket.on('end',()=>finish('broker_closed'));
  });
}
const context=vm.createContext({
  studioMetadataRequest:metadataRequest,
  setTimeout:(fn,ms,...args)=>{const id=++seq;timers.set(id,setTimeout(()=>{timers.delete(id);try{fn(...args)}catch{}},Math.min(60000,Math.max(0,Number(ms)||0))));return id;},
  clearTimeout:id=>{clearTimeout(timers.get(id));timers.delete(id);}
},{codeGeneration:{strings:false,wasm:false}});
try {
  const input=JSON.parse(fs.readFileSync(0,'utf8'));
  returnURL=input.returnURL===true;
  if(input.compatibilityProbe===true&&input.brokerTimeoutMs===14000)brokerTimeoutMs=14000;
  const script=fs.readFileSync(scriptPath,'utf8');
  vm.runInContext(fs.readFileSync(bundlePath,'utf8'),context,{timeout:1500});
  const api=context.LXHarness;
  // The original iOS host supplies the actual @version, not an empty string.
  const version=script.match(/@version\s+([^\s*]+)/)?.[1]||'1';
  const metadata={name:input.name||'Local source',version};
  for(const key of ['author','description','homepage']){
    const match=script.match(new RegExp('@'+key+'\\s+([^\\r\\n]+)'));
    if(match)metadata[key]=match[1].replace(/\s*\*\/$/,'').trim();
  }
  await api.exposeObject.setupEnv(metadata,script);
  vm.runInContext(script,context,{timeout:1500});
  if(input.compatibilityProbe===true){
    const until=Date.now()+8000;
    while(!JSON.parse(api.state()).registered&&Date.now()<until)await new Promise(resolve=>setTimeout(resolve,100));
  }
  const registered=JSON.parse(api.state()).registered;
  if(!registered)throw Error('not_ready');
  platforms=registered;
  phase='resolution';
  if(!platforms[input.source]?.includes(input.quality))status='unsupported';
  else {
    const url=await Promise.race([api.exposeObject.getMusicUrl({...input.musicInfo,source:input.source},input.quality),new Promise((_,reject)=>{deadline=setTimeout(()=>reject(Error('deadline')),input.compatibilityProbe===true?15000:12000);})]);
    const u=new URL(url);
    scheme=u.protocol.slice(0,-1);
    if(!['http:','https:'].includes(u.protocol)||!u.hostname||u.username||u.password)throw Error('invalid URL');
    host=u.hostname;
    if(u.protocol==='http:'&&input.compatibilityProbe!==true)throw Error('invalid URL');
    candidate=u.href;status='candidate';
  }
}catch(e){
  status=phase==='registration'?'registration_failed':'resolution_failed';
  const message=typeof e?.message==='string'?e.message:'';
  failure=message==='deadline'?'deadline':message==='not_ready'?'not_ready':message==='invalid URL'?'invalid_url':message==='Invalid response'?'invalid_response':e?.name==='TypeError'?'type_error':e?.name==='ReferenceError'?'reference_error':'script_rejected';
}
finally{clearTimeout(deadline);for(const t of timers.values())clearTimeout(t);}
process.stdout.write(JSON.stringify({status,phase,requests,platforms,host,scheme,errors,failure,ms:Date.now()-start,...(returnURL&&candidate?{url:candidate}:{})})+'\n',()=>process.exit(0));
