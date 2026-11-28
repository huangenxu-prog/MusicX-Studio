// Offline fixture runner only. No network or imported scripts.
import fs from 'node:fs';
import vm from 'node:vm';
const raw = fs.readFileSync(0,'utf8');
if(raw.length>4096 || !process.argv[2]) process.exit(2);
const req=JSON.parse(raw);
if(req.platform!=='wy' || req.source_id!=='42' || req.quality!=='128k'){
  process.stdout.write(JSON.stringify({status:'no_match'}));
} else {
  const context=vm.createContext({}, {codeGeneration:{strings:false,wasm:false}});
  vm.runInContext(fs.readFileSync(process.argv[2],'utf8'),context,{timeout:1000});
  const api=context.LXHarness;
  const fixture=`
lx.on(lx.EVENT_NAMES.request, async ({source,action,info}) => {
 if(source!=='wy'||action!=='musicUrl'||info.musicInfo.songmid!=='42'||info.type!=='128k') throw Error('bad request');
 return new Promise((resolve,reject)=>lx.request('https://metadata.example.invalid/fixture',{},(err,resp,body)=>err?reject(err):resolve(body.url)));
});
lx.send(lx.EVENT_NAMES.inited,{sources:{wy:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});
`;
  await api.exposeObject.setupEnv({name:'Offline fixture'},fixture);
  vm.runInContext(fixture,context,{timeout:1000});
  if(!JSON.parse(api.state()).registered?.wy?.includes(req.quality)) process.exit(3);
  const url=await api.exposeObject.getMusicUrl({source:req.platform,songmid:req.source_id},req.quality);
  process.stdout.write(JSON.stringify({url,quality:req.quality}));
}
