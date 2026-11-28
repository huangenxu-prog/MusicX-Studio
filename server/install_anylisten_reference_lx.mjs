// Install the verified official LX extension via Any Listen's authenticated RPC.
// This client changes only the isolated reference service, never the production services.
import { readFileSync } from 'node:fs';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';

const base = 'http://127.0.0.1:9500';
const data = '/var/lib/musicxstudio-reference-anylisten';
const archive = join(data, 'temp', 'lx-api-source-loader_v0.1.7.alix');
const hash = 'c4bd2f58a63e8774ed329e1bec75cae45bbc3ac37dede40d73cece66dd862377';
const sha = createHash('sha256').update(readFileSync(archive)).digest('hex');
if (sha !== hash) throw new Error('Extension archive SHA256 mismatch');
const config = createRequire(import.meta.url)(join(data, 'config.cjs'));
if (typeof config.password !== 'string' || !config.password) throw new Error('Missing reference service password');
const requireClient = createRequire('/opt/musicxstudio-reference/rpc-client/package.json');
const lib = await import(pathToFileURL(requireClient.resolve('message2call')).href);
const createMessage2Call = lib.createMessage2Call ?? lib.default?.createMessage2Call;
if (typeof createMessage2Call !== 'function') throw new Error('message2call export unavailable');

const salt = randomBytes(16).toString('hex');
const proof = createHash('sha256').update(config.password + salt).digest('hex');
const response = await fetch(base + '/api/ipc/ah', {
  method: 'POST', headers: { m: proof, s: salt }, signal: AbortSignal.timeout(10000),
});
const token = response.headers.get('token');
if (!response.ok || !token) throw new Error('Official authentication failed: HTTP ' + response.status);

const socket = new WebSocket('ws://127.0.0.1:9500/api/ipc/socket?m=' + encodeURIComponent(token) + '&t=main');
let rpc;
let timer;
const summary = (ext) => ({ id: ext.id, name: ext.name, version: ext.version, enabled: ext.enabled, loaded: ext.loaded, errorMessage: ext.errorMessage });
try {
  await new Promise((resolve, reject) => {
    timer = setTimeout(() => reject(new Error('WebSocket connection timeout')), 10000);
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', () => reject(new Error('WebSocket connection failed')), { once: true });
    socket.addEventListener('close', () => reject(new Error('WebSocket closed before connection')), { once: true });
  });
  clearTimeout(timer);
  rpc = createMessage2Call({
    exposeObj: {},
    timeout: 60000,
    sendMessage: (message) => socket.send(JSON.stringify(message)),
    onError: (error, path) => console.error('RPC error:', path.join('.'), error.message),
  });
  socket.addEventListener('message', ({ data: message }) => {
    if (message !== 'ping') {
      try { rpc.message(JSON.parse(message)); }
      catch (error) { console.error('RPC message error:', error.message); }
    }
  });
  socket.addEventListener('close', () => rpc.destroy());
  const remote = rpc.createRemoteGroup('extension', { timeout: 60000 });
  const before = await remote.getExtensionList();
  if (!Array.isArray(before)) throw new Error('Unexpected extension list response');
  console.log('Before:', JSON.stringify(before.map(summary)));
  const parsed = await remote.downloadAndParseExtension(archive);
  if (!parsed?.id || parsed.version !== '0.1.7') throw new Error('Unexpected parsed extension identity or version');
  console.log('Official parser verified:', JSON.stringify(summary(parsed)));
  const existing = before.find(ext => ext.id === parsed.id);
  if (existing && existing.version !== parsed.version) throw new Error('Different installed version; no automatic replacement');
  if (!existing) await remote.installExtension(parsed);
  else console.log('Already installed; not reinstalling');
  const after = await remote.getExtensionList();
  const installed = after.find(ext => ext.id === parsed.id);
  if (!installed) throw new Error('Extension not present after installation');
  if (!installed.enabled) await remote.enableExtension(installed.id);
  const final = (await remote.getExtensionList()).find(ext => ext.id === parsed.id);
  console.log('Final:', JSON.stringify(summary(final)));
  if (!final.enabled || !final.loaded) throw new Error('Extension installation recorded, but runtime load not confirmed');
  console.log('Official LX extension installed and loaded.');
} finally {
  clearTimeout(timer);
  if (socket.readyState === WebSocket.OPEN) socket.close(4001, 'logout');
  else if (socket.readyState === WebSocket.CONNECTING) socket.close();
  setTimeout(() => process.exit(process.exitCode ?? 0), 1500).unref();
}
