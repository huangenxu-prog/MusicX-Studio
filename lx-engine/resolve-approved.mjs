// Execute a locally approved LX adapter against its explicitly authorized metadata broker.
// Input comes from stdin; output contains only the resolved URL or a status.
// Run trusted scripts as the dedicated service user, not root.
import fs from 'node:fs';
import vm from 'node:vm';
import {execFileSync} from 'node:child_process';
const [bundlePath,scriptPath,policyPath]=process.argv.slice(2);
const start=Date.now();
let stage='input', calls=0;
function output(status,extra={}){process.stdout.write(JSON.stringify({status,stage,requests:calls,ms:Date.now()-start,...extra}));}
try {
 const track=JSON.parse(fs.readFileSync(0,'utf8'));
 if(!['wy','tx','kw','kg','mg'].includes(track.source)||!['128k','320k','flac','flac24bit'].includes(track.quality)) throw Error('invalid input');
 const script=fs.readFileSync(scriptPath,'utf8');
 if(Buffer.byteLength(script)>1048576)throw Error('script too large');
 const timers=new Set();
 const context=vm.createContext({
   setTimeout:(fn,ms,...args)=>{const t=setTimeout(()=>{timers.delete(t);fn(...args);},Math.min(5000,Math.max(0,Number(ms)||0)));timers.add(t);return t;},
   clearTimeout:t=>{clearTimeout(t);timers.delete(t);},
   studioMetadataRequest:opts=>{
     if(++calls>8)throw Error('request limit');
     const remaining=10000-(Date.now()-start);
     if(remaining<=0)throw Error('deadline');
     return JSON.parse(execFileSync('python3',['-m','server.lx_authorized_broker',policyPath],{input:JSON.stringify(opts),encoding:'utf8',timeout:Math.min(5500,remaining),maxBuffer:524288,stdio:['pipe','pipe','ignore']}));
   }
 },{codeGeneration:{strings:false,wasm:false}});
 try {
  stage='registration';
  vm.runInContext(fs.readFileSync(bundlePath,'utf8'),context,{timeout:2000});
  const api=context.LXHarness;
  await api.exposeObject.setupEnv({name:'Approved source'},script);
  vm.runInContext(script,context,{timeout:2000});
  const registered=JSON.parse(api.state()).registered;
  if(!registered?.[track.source]?.includes(track.quality)){output('no_match');}
  else {
   stage='resolution';
   let deadline;
   try {
    const url=await Promise.race([api.exposeObject.getMusicUrl({...track.musicInfo,source:track.source},track.quality),new Promise((_,reject)=>{deadline=setTimeout(()=>reject(Error('deadline')),Math.max(1,10000-(Date.now()-start)));})]);
    const u=new URL(url);
    if(u.protocol!=='https:'||u.username||u.password)throw Error('invalid URL');
    output('candidate',{url,quality:track.quality});
   } finally {clearTimeout(deadline);}
  }
 } finally {for(const t of timers)clearTimeout(t);}
} catch {output('error');process.exitCode=1;}
