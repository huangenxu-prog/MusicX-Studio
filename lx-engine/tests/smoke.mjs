// Offline smoke test of the pinned upstream preload. Only trusted, synthetic
// fixtures run here. node:vm is NOT a security boundary for imported scripts.
import vm from 'node:vm';
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const upstream = process.argv[2];
const esbuild = process.argv[3];
if (!upstream || !esbuild) throw new Error('usage: node smoke.mjs UPSTREAM ESBUILD');
const entry = `
import { exposeObject } from './src/isolate-preload/exposeObject';
import { setExtensionObject } from './src/isolate-preload/extensionObject';
let registered = null;
let requests = 0;
setExtensionObject({
  async inited(info, ok) { if (!ok) throw Error('registration failed'); registered = info; },
  async request(opts) {
    requests++;
    if (typeof globalThis.studioMetadataRequest === 'function') return globalThis.studioMetadataRequest(opts);
    if (opts.url !== 'https://metadata.example.invalid/fixture') throw Error('network forbidden');
    return {statusCode:200, headers:{'content-type':'application/json'}, body:{url:'https://audio.example.invalid/fixture.mp3'}};
  },
  async showUpdateAlert() {},
  async log() {}, async error() {}, async warn() {}, async debug() {}
});
export { exposeObject };
export const state = () => JSON.stringify({registered, requests});
`;
const bundle = execFileSync(esbuild, ['--bundle','--loader=ts','--platform=neutral','--format=iife','--global-name=LXHarness','--log-level=error'], {cwd:upstream,input:entry,encoding:'utf8',maxBuffer:4*1024*1024});
if (process.argv[4]) fs.writeFileSync(process.argv[4], bundle, {mode:0o600});
const context = vm.createContext({}, {codeGeneration:{strings:false,wasm:false}});
vm.runInContext(bundle, context, {timeout:2000});
const api = context.LXHarness;
const fixture = `
lx.on(lx.EVENT_NAMES.request, async ({source, action, info}) => {
  if (source !== 'wy' || action !== 'musicUrl' || info.type !== '128k' || info.musicInfo.songmid !== '42') throw Error('bad input');
  return new Promise((resolve,reject) => lx.request('https://metadata.example.invalid/fixture', {}, (err, resp, body) => err ? reject(err) : resolve(body.url)));
});
lx.send(lx.EVENT_NAMES.inited, {sources:{wy:{type:'music',actions:['musicUrl'],qualitys:['128k','bogus']}}});
`;
await api.exposeObject.setupEnv({name:'Offline fixture'}, fixture);
vm.runInContext(fixture, context, {timeout:2000});
assert.deepEqual(JSON.parse(api.state()).registered,{wy:['128k']});
assert.equal(await api.exposeObject.getMusicUrl({source:'wy',songmid:'42'},'128k'),'https://audio.example.invalid/fixture.mp3');
assert.equal(JSON.parse(api.state()).requests,1);
await assert.rejects(api.exposeObject.getMusicUrl({source:'wy',songmid:'wrong'},'128k'));
assert.equal(vm.runInContext('typeof require',context),'undefined');
assert.equal(vm.runInContext('typeof process',context),'undefined');
if (process.env.STUDIO_LX_BRIDGE_TEST === '1') {
  context.studioMetadataRequest = opts => JSON.parse(execFileSync('python3',['-m','server.lx_bridge_probe'],{input:JSON.stringify(opts),encoding:'utf8',cwd:process.cwd(),timeout:10000}));
  assert.equal(await api.exposeObject.getMusicUrl({source:'wy',songmid:'42'},'128k'),'https://audio.example.invalid/fixture.mp3');
  console.log('LX callback to Python metadata transport and back passed');
  const liveFixture=fixture.replace('https://metadata.example.invalid/fixture','https://api.github.com/repos/any-listen/any-listen-extension-lx-api-source-loader').replace('resolve(body.url)','resolve(body.html_url)');
  const liveContext=vm.createContext({studioMetadataRequest:context.studioMetadataRequest},{codeGeneration:{strings:false,wasm:false}});
  vm.runInContext(bundle,liveContext,{timeout:2000});
  const live=liveContext.LXHarness;
  await live.exposeObject.setupEnv({name:'Public metadata test'},liveFixture);
  vm.runInContext(liveFixture,liveContext,{timeout:2000});
  assert.equal(await live.exposeObject.getMusicUrl({source:'wy',songmid:'42'},'128k'),'https://github.com/any-listen/any-listen-extension-lx-api-source-loader');
  console.log('Actual LX callback through HTTPS metadata transport passed; not an audio URL');
  const musicFixture=fixture.replace('https://metadata.example.invalid/fixture',"https://commons.wikimedia.org/w/api.php?action=query&format=json&prop=imageinfo&iiprop=url%7Cmime&titles=File%3ABach_Cello_Suite_1_Prelude_%28BWV_1007%29_Played_by_Chris.ogg").replace('resolve(body.url)', 'resolve(Object.values(body.query.pages)[0].imageinfo[0].url)');
  const musicContext=vm.createContext({studioMetadataRequest:context.studioMetadataRequest},{codeGeneration:{strings:false,wasm:false}});
  vm.runInContext(bundle,musicContext,{timeout:2000});
  const music=musicContext.LXHarness;
  await music.exposeObject.setupEnv({name:'CC0 music test'},musicFixture);
  vm.runInContext(musicFixture,musicContext,{timeout:2000});
  const audioURL=await music.exposeObject.getMusicUrl({source:'wy',songmid:'42'},'128k');
  const parsed=new URL(audioURL);
  assert.equal(parsed.protocol,'https:');
  assert.equal(parsed.hostname,'upload.wikimedia.org');
  assert.ok(parsed.pathname.endsWith('.ogg'));
  console.log('CC0 music URL resolved by LX; no media body fetched');
}
console.log('Upstream preload: registration, metadata bridge, URL result and error path passed (offline fixture only).');
