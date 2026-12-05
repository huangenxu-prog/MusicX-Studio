'use strict';
const $=id=>document.getElementById(id);
const platforms={wy:'网易云音乐',tx:'QQ音乐',kw:'酷我音乐',kg:'酷狗音乐'};
const labels={select:'选用',pin:'置顶',lock:'锁定（旧版）',exclude:'排除'};
const orderRank={pin:0,lock:1,select:2,exclude:3};
const modes={auto:'自动',mixed:'混合',manual:'手动'};
let state,current,items=[],choices=[],page='overview',chosen=false,dirty=false,libraryItems=[],libraryToken=0,busy=false;
function option(el,value,label){el.add(new Option(label,value));}
function message(s){$('status').textContent=s;$('status').hidden=!s;}
function node(tag,text,cls){const e=document.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e;}
async function api(path,data){const r=await fetch('/admin/'+path,data===undefined?{cache:'no-store'}:{method:'POST',headers:{'Content-Type':'application/json','X-Studio-Request':'1'},body:JSON.stringify(data)});if(!r.ok)throw Error((await r.text()).slice(0,250));return r.json();}
function action(id,fn){$(id).onclick=async()=>{if(busy)return;busy=true;$(id).disabled=true;try{await fn();}catch(e){message(e.message);window.scrollTo(0,0);}finally{busy=false;$(id).disabled=false;}};}
function leave(){return !dirty||confirm('当前栏目有未保存修改，放弃修改？');}
function show(p){page=p;for(const k of ['overview','sections','editor','library','sources','settings'])$('page-'+k).hidden=k!==p;for(const b of document.querySelectorAll('[data-page]')){if(b.dataset.page===(p==='editor'?'sections':p))b.setAttribute('aria-current','page');else b.removeAttribute('aria-current');}window.scrollTo(0,0);}
function navigate(p){if(busy||p===page||!leave())return;dirty=false;current=null;message('');show(p);if(p==='library')loadLibrary().catch(e=>message(e.message));if(p==='sources')loadSources().catch(e=>message(e.message));}
function sortedSections(){return [...state.sections].sort((a,b)=>a.position-b.position);}
function drawState(){
 const libraryKey=$('librarySection').value;
 for(const id of ['versions','types','librarySection'])$(id).replaceChildren();
 for(const [k,v] of Object.entries(state.types))option($('types'),k,v);
 for(const v of state.versions)option($('versions'),v.id,'#'+v.id+' · '+new Date(v.created*1000).toLocaleString());
 const list=$('sectionList');list.replaceChildren();
 for(const s of sortedSections()){
   option($('librarySection'),s.id,s.name);
   const b=node('button',undefined,'listbutton'),body=node('span');body.append(node('strong',s.name),node('small',(s.enabled?'显示':'隐藏')+' · '+modes[s.mode]+' · '+s.count+' 项'));b.append(body,node('span','›','arrow'));b.onclick=()=>{if(!busy)openEditor(s.id).catch(e=>{message(e.message);show('sections');});};list.append(b);
 }
 if(state.sections.some(s=>s.id===libraryKey))$('librarySection').value=libraryKey;
 $('revision').textContent=state.versions.length?'V'+state.versions[0].id:'—';
 $('healthSummary').replaceChildren();let good=0;
 for(const [k,v] of Object.entries(platforms)){const records=state.health.filter(h=>h.platform===k),ok=records.filter(h=>!h.error).length;const row=node('div',undefined,'line'),body=node('div');body.append(node('strong',v),node('small',records.length?'最近记录 '+new Date(Math.max(...records.map(h=>h.attempt))*1000).toLocaleString():'暂无记录'));const healthy=records.length>0&&ok===records.length;if(healthy)good++;row.append(body,node('small',records.length?ok+'/'+records.length+' 正常':'未采集',healthy?'ok':'bad'));$('healthSummary').append(row);}
 $('platformCount').textContent=good+' / 4';
 $('health').textContent=state.health.map(h=>platforms[h.platform]+' · '+h.feed+' · '+(h.error||'正常')+' · '+new Date(h.attempt*1000).toLocaleString()).join('\n');
 $('rollback').disabled=!state.versions.length;
}
async function load(){state=await api('state');drawState();}
async function openEditor(id){
 const c=state.sections.find(s=>s.id===id);if(!c)return;current=c;choices=c.choices.map(x=>({...x})).sort((a,b)=>orderRank[a.state]-orderRank[b.state]);items=[];dirty=false;chosen=false;
 for(const k of ['name','position','count','hours','mode'])$(k).value=c[k];
 $('enabled').checked=c.enabled;for(const k of Object.keys(platforms))$(k).checked=c.platforms.includes(k);
 $('sectionScope').textContent=c.type.startsWith('home_')?'发布后影响首页专题栏目。':'不同客户端版本和主题的固定入口不一定受栏目配置控制。';
 $('editorTitle').textContent=c.name;$('search').value='';$('filter').value='';message('');show('editor');render();
 const data=await api('pool/'+id);if(current!==c||page!=='editor')return;items=data;render();
}
function filterItems(data,q,p){q=q.trim().toLowerCase();return data.filter(x=>(!p||x.platforms.includes(p))&&(x.title+' '+(x.artist||'')).toLowerCase().includes(q));}
function visible(){return filterItems(items,$('search').value,$('filter').value);}
function setChoice(id,value){const prev=choices.find(x=>x.id===id);if(prev&&value)prev.state=value;else if(prev)choices=choices.filter(x=>x!==prev);else if(value)choices.push({id,state:value});dirty=true;}
function songText(x){const t=node('div',undefined,'songtext');t.append(node('strong',x.title),node('small',[x.artist,x.platforms.map(p=>platforms[p]||p).join(' / ')].filter(Boolean).join(' · ')));return t;}
function render(){
 const automatic=$('mode').value==='auto';$('autoNotice').hidden=!automatic;$('manualTools').hidden=automatic;if(automatic)return;
 $('poolTab').setAttribute('aria-pressed',String(!chosen));$('chosenTab').setAttribute('aria-pressed',String(chosen));$('poolTools').hidden=chosen;
 const byId=new Map(items.map(x=>[x.id,x]));const result=chosen?[...choices].sort((a,b)=>orderRank[a.state]-orderRank[b.state]).map(c=>byId.get(c.id)||{id:c.id,title:'资源暂不可用',platforms:[]}):visible();
 $('countLabel').textContent=result.length+' 项 · 已编排 '+choices.length+' 项';const rows=$('rows');rows.replaceChildren();
 if(!result.length){rows.append(node('p',chosen?'尚未手动编排内容':'暂无候选内容','muted'));return;}
 for(const x of result){
 const row=node('div',undefined,'song'),sel=node('select');row.append(songText(x));sel.setAttribute('aria-label',x.title+' 状态');option(sel,'','未选');for(const [k,v] of Object.entries(labels))if(k!=='lock'||choices.find(c=>c.id===x.id)?.state==='lock')option(sel,k,v);sel.value=choices.find(c=>c.id===x.id)?.state||'';sel.onchange=()=>{setChoice(x.id,sel.value);render();};row.append(sel);
 if(chosen){const order=node('div',undefined,'order');for(const [symbol,d] of [['↑',-1],['↓',1]]){const b=node('button',symbol);const i=choices.findIndex(c=>c.id===x.id),state=choices[i].state;const peers=choices.map((c,j)=>c.state===state?j:-1).filter(j=>j>=0);const j=peers[peers.indexOf(i)+d];b.disabled=j===undefined||state==='exclude';b.setAttribute('aria-label',symbol==='↑'?'同状态上移':'同状态下移');b.onclick=()=>{if(j!==undefined&&state!=='exclude'){[choices[i],choices[j]]=[choices[j],choices[i]];dirty=true;render();}};order.append(b);}row.append(order);}
 rows.append(row);}
}
async function save(){
 if(!current)throw Error('请先选择栏目');
 const data={choices,platforms:Object.keys(platforms).filter(k=>$(k).checked),enabled:$('enabled').checked};
 for(const k of ['name','mode'])data[k]=$(k).value;
 for(const k of ['position','count','hours']){if(!$(k).checkValidity())throw Error('请检查 '+k+' 的数值');data[k]=Number($(k).value);}
 await api('save/'+current.id,data);Object.assign(current,data);dirty=false;$('editorTitle').textContent=current.name;drawState();message('草稿已保存；正式首页需发布后更新');
}
async function preview(){const sections=await api('preview');const out=$('output');out.replaceChildren();out.hidden=false;for(const s of sections){const block=node('div');block.append(node('h2',s.name+'（'+s.items.length+'）'),node('p',s.items.map(x=>x.title).join('、')||'暂无内容','muted'));out.append(block);}show('overview');}
async function loadLibrary(){const token=++libraryToken,id=$('librarySection').value;libraryItems=[];renderLibrary();if(!id)return;const data=await api('pool/'+id);if(token!==libraryToken)return;libraryItems=data;renderLibrary();}
function renderLibrary(){const result=filterItems(libraryItems,$('librarySearch').value,$('libraryFilter').value);$('libraryCount').textContent=result.length+' 项';$('libraryRows').replaceChildren();for(const x of result){const row=node('div',undefined,'song');row.append(songText(x));$('libraryRows').append(row);}}
for(const [k,v] of Object.entries(platforms)){const box=node('input'),label=node('label');box.type='checkbox';box.id=k;box.onchange=()=>dirty=true;label.append(box,document.createTextNode(v));$('platforms').append(label);option($('filter'),k,v);option($('libraryFilter'),k,v);}
for(const k of ['name','position','count','hours','enabled'])$(k).oninput=()=>dirty=true;
$('mode').onchange=()=>{dirty=true;render();};
for(const b of document.querySelectorAll('[data-page]'))b.onclick=()=>navigate(b.dataset.page);
$('back').onclick=()=>navigate('sections');$('poolTab').onclick=()=>{chosen=false;render();};$('chosenTab').onclick=()=>{chosen=true;render();};
$('search').oninput=render;$('filter').onchange=render;$('librarySearch').oninput=renderLibrary;$('libraryFilter').onchange=renderLibrary;$('librarySection').onchange=()=>loadLibrary().catch(e=>message(e.message));
action('add',async()=>{const id=await api('add/'+$('types').value,{});await load();await openEditor(id);});
action('save',save);action('saveBottom',save);
action('all',()=>{visible().forEach(x=>{if(!choices.some(c=>c.id===x.id))setChoice(x.id,'select');});render();});
action('none',()=>{visible().forEach(x=>setChoice(x.id,''));render();});
action('preview',async()=>{await save();await preview();});action('overviewPreview',preview);
action('publish',async()=>{if(confirm('发布全部已保存草稿？')){await api('publish',{});await load();$('output').hidden=true;message('全部栏目已发布');}});
action('refresh',async()=>{await load();message('状态已刷新');});
action('rollback',async()=>{if($('versions').value&&confirm('恢复所选版本的内容和栏目设置？')){await api('rollback/'+$('versions').value,{});await load();message('已回滚');}});
load().catch(e=>message(e.message));


function platformBoxes(parent,selected=[]){
 const boxes=[];for(const [k,v] of Object.entries(platforms)){
 const l=node('label'),b=node('input');b.type='checkbox';b.value=k;b.checked=selected.includes(k);l.append(b,document.createTextNode(v));parent.append(l);boxes.push(b);}
 return ()=>boxes.filter(b=>b.checked).map(b=>b.value);
}
const proposed=platformBoxes($('sourcePlatforms'));
$('sourceFile').onchange=()=>{if(!$('sourceName').value&&$('sourceFile').files[0])$('sourceName').value=$('sourceFile').files[0].name.replace(/\.js$/i,'').slice(0,256);};
async function loadSources(){
 const data=await api('sources'),rows=$('sourceRows'),builtins=$('builtinRows');
 rows.replaceChildren();builtins.replaceChildren();
 for(const x of data.imported){
 const body=node('div',undefined,'stack');body.style.padding='14px 0';body.style.borderBottom='1px solid var(--line)';
 body.append(node('strong',x.name),node('small','指纹 '+x.fingerprint.slice(0,12)));
 const draft=x.web_staged===true&&x.review_required===true&&!(x.requested_platforms||[]).length&&!x.requested_enabled&&!x.enabled;
 if(draft){
 body.append(node('small','待审核 · 未执行'));
 const name=node('input');name.value=x.name;name.maxLength=256;name.setAttribute('aria-label','音源名称');body.append(name);
 const group=node('div',undefined,'pair'),read=platformBoxes(group,x.proposed_platforms||[]);body.append(group);
 const controls=node('div',undefined,'pair'),save=node('button','保存配置'),del=node('button','删除草稿','danger');
 const run=async fn=>{if(busy)return;busy=true;save.disabled=del.disabled=true;try{await fn();await loadSources();}catch(e){message(e.message);}finally{busy=false;save.disabled=del.disabled=false;}};
 save.onclick=()=>run(async()=>{await api('sources/draft/'+x.fingerprint,{name:name.value,platforms:read()});message('草稿已保存，未启用');});
 del.onclick=()=>{if(confirm('删除此未审核草稿？'))run(async()=>{await api('sources/draft/'+x.fingerprint+'/delete',{});message('草稿已删除');});};
 controls.append(save,del);body.append(controls);
 }else body.append(node('small','库存配置：'+((x.requested_platforms||[]).map(p=>platforms[p]||p).join(' / ')||'未登记')),node('small','运行状态未核实 · 保留原配置'));
 rows.append(body);
 }
 for(const x of data.builtin_preferences){const r=node('div',undefined,'line');r.append(node('span',x.id),node('small',(x.requested_platforms||[]).map(p=>platforms[p]||p).join(' / ')||'未登记'));builtins.append(r);}
 if(!data.imported.length)rows.append(node('p','尚无导入音源','muted'));
 if(!data.builtin_preferences.length)builtins.append(node('p','尚无内置配置','muted'));
 const engines=$('engineRows');engines.replaceChildren();
 try{const s=await api('engines');for(const e of s.engines){const r=node('div',undefined,'line'),t=node('div');t.append(node('strong',e.name==='native_lx'?'Native + LX':'Coda'),node('small',e.role==='primary'?'主引擎':'备用引擎'));const states={reachable:'Socket 可达',unavailable:'Socket 不可达',active:'进程运行中',inactive:'进程停止',failed:'进程异常',not_checked:'未检查',unknown:'未知'};r.append(t,node('small',(states[e.service_state||e.transport]||'未知')+(e.playback_enabled===false?' · 未接入播放':'')));engines.append(r);}}catch(e){engines.append(node('p','引擎状态读取失败','bad'));}
}
action('sourceRefresh',loadSources);
action('sourceImport',async()=>{
 const f=$('sourceFile').files[0],name=$('sourceName').value.trim();
 if(!f||!f.name.toLowerCase().endsWith('.js')||!name)throw Error('请选择 JS 文件并填写名称');
 if(f.size>1048576)throw Error('文件过大');
 const q=new URLSearchParams({name,platforms:proposed().join(',')});
 const r=await fetch('/admin/sources/stage?'+q,{method:'POST',headers:{'Content-Type':'application/octet-stream','X-Studio-Request':'1'},body:f});
 if(!r.ok)throw Error((await r.text()).slice(0,250));
 $('sourceFile').value='';$('sourceName').value='';await loadSources();message('音源草稿已保存，未执行');
});
action('backupImport',async()=>{
 const f=$('backupFile').files[0];if(!f||!f.name.toLowerCase().endsWith('.json')||f.size>8388608)throw Error('请选择不超过8MB的 JSON 备份');
 if(!confirm('导入可信旧备份？可能改变库存平台偏好。'))return;
 const r=await fetch('/admin/sources/import',{method:'POST',headers:{'Content-Type':'application/octet-stream','X-Studio-Request':'1'},body:f});
 if(!r.ok)throw Error('导入失败 HTTP '+r.status);
 $('backupFile').value='';await loadSources();message('备份已入库，运行状态未核实');
});
