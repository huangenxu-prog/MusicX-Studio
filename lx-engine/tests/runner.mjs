// Offline fixture runner only. No network or imported scripts.
import fs from 'node:fs';
const raw = fs.readFileSync(0,'utf8');
if(raw.length>4096) process.exit(2);
const req=JSON.parse(raw);
if(req.platform==='wy' && req.source_id==='42' && req.quality==='128k'){
  process.stdout.write(JSON.stringify({url:'https://audio.example.invalid/fixture.mp3',quality:'128k'}));
}else{
  process.stdout.write(JSON.stringify({status:'no_match'}));
}
