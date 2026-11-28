'use strict';
const $ = id => document.getElementById(id);
const platforms = {wy:'网易云音乐',tx:'QQ音乐',kw:'酷我音乐',kg:'酷狗音乐'};
const labels = {select:'选用',pin:'置顶',lock:'锁定',exclude:'排除'};
let state, current, items=[], choices=[];
function option(el,value,label){el.add(new Option(label,value));}
function message(s){$('status').textContent=s;}
async function api(path,data){
  const r=await fetch('/admin/'+path,data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json','X-Studio-Request':'1'},body:JSON.stringify(data)});
  if(!r.ok)throw Error((await r.text()).slice(0,250));
  return r.json();
}
function action(id,fn){$(id).onclick=async()=>{try{await fn();}catch(e){message(e.message);}};}
async function load(key){
  state=await api('state');
  for(const id of ['sections','versions','types'])$(id).replaceChildren();
  for(const s of state.sections)option($('sections'),s.id,s.name);
  for(const [k,v] of Object.entries(state.types))option($('types'),k,v);
  for(const v of state.versions)option($('versions'),v.id,'#'+v.id+' · '+new Date(v.created*1000).toLocaleString());
  $('health').textContent=state.health.map(h=>platforms[h.platform]+' · '+h.feed+' · '+(h.error || '正常')+' · '+new Date(h.attempt*1000).toLocaleString()).join('\n');
  if(key)$('sections').value=key;
  await edit();
}
async function edit(){
  const c=state.sections.find(s=>s.id===$('sections').value);
  current=c;choices=c.choices.map(x=>({...x}));
  for(const id of ['name','position','count','hours','mode'])$(id).value=c[id];
  $('enabled').checked=c.enabled;
  for(const k of Object.keys(platforms))$(k).checked=c.platforms.includes(k);
  const data=await api('pool/'+c.id);
  if(current!==c)return;
  items=data;render();
}
function visible(){const q=$('search').value.trim().toLowerCase();return items.filter(x=>(!$('filter').value||x.platforms.includes($('filter').value))&&(x.title+' '+x.artist).toLowerCase().includes(q));}
function setChoice(id,state){
  const prev=choices.find(x=>x.id===id);
  if(prev && state)prev.state=state;
  else if(prev)choices=choices.filter(x=>x!==prev);
  else if(state)choices.push({id,state});
}
function render(){
  const result=visible(),order=new Map(choices.map((x,i)=>[x.id,i]));
  result.sort((a,b)=>(order.get(a.id)??Infinity)-(order.get(b.id)??Infinity));
  const rows=document.createDocumentFragment();
  for(const x of result){
    const row=document.createElement('div'),label=document.createElement('span'),sel=document.createElement('select');
    const check=document.createElement('input');check.type='checkbox';check.setAttribute('aria-label','选用 '+x.title);
    const selected=choices.find(c=>c.id===x.id);check.checked=!!selected&&selected.state!=='exclude';
    check.onchange=()=>{setChoice(x.id,check.checked?'select':'');render();};row.append(check);
    label.className='label';label.textContent=x.title+' '+(x.artist||'')+' · '+x.platforms.map(p=>platforms[p]).join(' / ');row.append(label,sel);
    option(sel,'','未选');for(const [k,v] of Object.entries(labels))option(sel,k,v);
    sel.value=choices.find(c=>c.id===x.id)?.state||'';
    sel.onchange=()=>{setChoice(x.id,sel.value);render();};
    for(const [symbol,d] of [['↑',-1],['↓',1]]){
      const b=document.createElement('button');b.textContent=symbol;b.disabled=!sel.value;
      b.onclick=()=>{const i=choices.findIndex(c=>c.id===x.id),j=i+d;if(j>=0&&j<choices.length){[choices[i],choices[j]]=[choices[j],choices[i]];render();}};row.append(b);
    }rows.append(row);
  }$('rows').replaceChildren(rows);
}
async function save(){
 const data={choices,platforms:Object.keys(platforms).filter(k=>$(k).checked),enabled:$('enabled').checked};
 for(const id of ['name','mode'])data[id]=$(id).value;
 for(const id of ['position','count','hours'])data[id]=Number($(id).value);
 await api('save/'+current.id,data);Object.assign(current,data);message('草稿已保存');
}
for(const [k,v] of Object.entries(platforms)){
 const box=document.createElement('input'),label=document.createElement('label');box.type='checkbox';box.id=k;label.append(box,v);$('platforms').append(label);option($('filter'),k,v);
}
$('sections').onchange=()=>edit().catch(e=>message(e.message));$('search').oninput=render;$('filter').onchange=render;
action('add',async()=>load(await api('add/'+$('types').value,{})));
action('save',async()=>{await save();await load(current.id);});
action('all',()=>{visible().forEach(x=>{if(!choices.some(c=>c.id===x.id))setChoice(x.id,'select');});render();});
action('none',()=>{visible().forEach(x=>setChoice(x.id,''));render();});
action('preview',async()=>{await save();$('output').textContent=(await api('preview')).map(s=>s.name+'（'+s.items.length+'）\n'+s.items.map(x=>x.title).join('、')).join('\n\n');});
action('publish',async()=>{await save();await api('publish',{});await load(current.id);message('已发布');});
action('rollback',async()=>{if(confirm('用此版本恢复内容和栏目设置？')){await api('rollback/'+$('versions').value,{});await load();message('已回滚');}});
load().catch(e=>message(e.message));
