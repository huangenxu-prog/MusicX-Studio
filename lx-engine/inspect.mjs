// Inspect registration of a trusted local LX script using the compiled upstream core.
// No outbound requests during inspection. Run as a dedicated unprivileged user.
import fs from 'node:fs';
import vm from 'node:vm';
const [bundlePath,scriptPath]=process.argv.slice(2);
if(!bundlePath||!scriptPath) throw Error('usage: node inspect.mjs BUNDLE SCRIPT');
const script=fs.readFileSync(scriptPath,'utf8');
if(Buffer.byteLength(script)>1048576) throw Error('script too large');
const context=vm.createContext({studioMetadataRequest:()=>{throw Error('network disabled during registration')}},{codeGeneration:{strings:false,wasm:false}});
try {
 vm.runInContext(fs.readFileSync(bundlePath,'utf8'),context,{timeout:2000});
 const api=context.LXHarness;
 await api.exposeObject.setupEnv({name:'Local source'},script);
 vm.runInContext(script,context,{timeout:2000});
 const registered=JSON.parse(api.state()).registered;
 if(!registered||!Object.keys(registered).length) throw Error('no registered platforms');
 console.log(JSON.stringify({status:'registered',platforms:registered}));
} catch {
 console.log(JSON.stringify({status:'registration_failed'}));
 process.exitCode=1;
}
