// Exercise actual imported source callbacks without contacting their endpoints.
// No URLs, credentials, script text or exception messages are printed.
import fs from 'node:fs';
import vm from 'node:vm';
const [bundlePath,scriptPath]=process.argv.slice(2);
const started=Date.now();
let requests=0, phase='registration', timer;
const pending=new Map();
let seq=0;
const context=vm.createContext({
 setTimeout:(fn,ms,...args)=>{const id=++seq;pending.set(id,setTimeout(()=>{pending.delete(id);try{fn(...args)}catch{}},Math.min(1000,Math.max(0,Number(ms)||0))));return id;},
 clearTimeout:id=>{clearTimeout(pending.get(id));pending.delete(id);},
 studioMetadataRequest:()=>{requests++;return Promise.reject(Error('offline diagnostic')); }
},{codeGeneration:{strings:false,wasm:false}});
let status='error',platforms={};
try {
 const input=JSON.parse(fs.readFileSync(0,'utf8'));
 const script=fs.readFileSync(scriptPath,'utf8');
 vm.runInContext(fs.readFileSync(bundlePath,'utf8'),context,{timeout:1500});
 const api=context.LXHarness;
 await api.exposeObject.setupEnv({name:'Local diagnostic'},script);
 vm.runInContext(script,context,{timeout:1500});
 platforms=JSON.parse(api.state()).registered||{};
 phase='resolution';
 if(!platforms[input.source]?.includes(input.quality)){status='unsupported';}
 else {
  try {
   await Promise.race([api.exposeObject.getMusicUrl({...input.musicInfo,source:input.source},input.quality),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('deadline')),2500)})]);
   status=requests?'request_attempted':'returned_without_request';
  }catch{status=requests?'request_attempted':'failed_before_request';}
 }
}catch{status='error';}
finally{clearTimeout(timer);for(const t of pending.values())clearTimeout(t);}
console.log(JSON.stringify({status,phase,requests,platforms,ms:Date.now()-started}));
