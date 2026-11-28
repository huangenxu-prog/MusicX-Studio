'use strict';
const $=id=>document.getElementById(id);
const platforms={wy:'网易云音乐',tx:'QQ音乐',kw:'酷我音乐',kg:'酷狗音乐'};
const labels={select:'选用',pin:'置顶',lock:'锁定',exclude:'排除'};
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
 const c=state.sections.find(s=>s.id===id);if(!c)return;current=c;choices=c.choices.map(x=>({...x}));items=[];dirty=false;chosen=false;
 for(const k of ['name','position','count','hours','mode'])$(k).value=c[k];
 $('enabled').checked=c.enabled;for(const k of Object.keys(platforms))$(k).checked=c.platforms.includes(k);
 $('editorTitle').textContent=c.name;$('search').value='';$('filter').value='';message('');show('editor');render();
 const data=await api('pool/'+id);if(current!==c||page!=='editor')return;items=data;render();
}
function filterItems(data,q,p){q=q.trim().toLowerCase();return data.filter(x=>(!p||x.platforms.includes(p))&&(x.title+' '+(x.artist||'')).toLowerCase().includes(q));}
function visible(){return filterItems(items,$('search').value,$('filter').value);}
function setChoice(id,value){const prev=choices.find(x=>x.id===id);if(prev&&value)prev.state=value;else if(prev)choices=choices.filter(x=>x!==prev);else if(value)choices.push({id,state:value});dirty=true;}
function songText(x){const t=node('div',undefined,'songtext');t.append(node('strong',x.title),node('small',[x.artist,x.platforms.map(p=>platforms[p]||p).join(' / ')].filter(Boolean).join(' · ')));return t;}
function render(){
 $('poolTab').setAttribute('aria-pressed',String(!chosen));$('chosenTab').setAttribute('aria-pressed',String(chosen));$('poolTools').hidden=chosen;
 const byId=new Map(items.map(x=>[x.id,x]));const result=chosen?choices.map(c=>byId.get(c.id)||{id:c.id,title:'资源暂不可用',platforms:[]}):visible();
 $('countLabel').textContent=result.length+' 项 · 已编排 '+choices.length+' 项';const rows=$('rows');rows.replaceChildren();
 if(!result.length){rows.append(node('p',chosen?'尚未手动编排内容':'暂无候选内容','muted'));return;}
 for(const x of result){
 const row=node('div',undefined,'song'),sel=node('select');row.append(songText(x));sel.setAttribute('aria-label',x.title+' 状态');option(sel,'','未选');for(const [k,v] of Object.entries(labels))option(sel,k,v);sel.value=choices.find(c=>c.id===x.id)?.state||'';sel.onchange=()=>{setChoice(x.id,sel.value);render();};row.append(sel);
 if(chosen){const order=node('div',undefined,'order');for(const [symbol,d] of [['↑',-1],['↓',1]]){const b=node('button',symbol);const i=choices.findIndex(c=>c.id===x.id);b.disabled=i+d<0||i+d>=choices.length;b.setAttribute('aria-label',symbol==='↑'?'上移':'下移');b.onclick=()=>{const j=i+d;if(j>=0&&j<choices.length){[choices[i],choices[j]]=[choices[j],choices[i]];dirty=true;render();}};order.append(b);}row.append(order);}
 rows.append(row);}
}
async function save(){
 if(!current)throw Error('请先选择栏目');
 const data={choices,platforms:Object.keys(platforms).filter(k=>$(k).checked),enabled:$('enabled').checked};
 for(const k of ['name','mode'])data[k]=$(k).value;
 for(const k of ['position','count','hours']){if(!$(k).checkValidity())throw Error('请检查 '+k+' 的数值');data[k]=Number($(k).value);}
 await api('save/'+current.id,data);Object.assign(current,data);dirty=false;$('editorTitle').textContent=current.name;drawState();message('草稿已保存');
}
async function preview(){const sections=await api('preview');const out=$('output');out.replaceChildren();out.hidden=false;for(const s of sections){const block=node('div');block.append(node('h2',s.name+'（'+s.items.length+'）'),node('p',s.items.map(x=>x.title).join('、')||'暂无内容','muted'));out.append(block);}show('overview');}
async function loadLibrary(){const token=++libraryToken,id=$('librarySection').value;libraryItems=[];renderLibrary();if(!id)return;const data=await api('pool/'+id);if(token!==libraryToken)return;libraryItems=data;renderLibrary();}
function renderLibrary(){const result=filterItems(libraryItems,$('librarySearch').value,$('libraryFilter').value);$('libraryCount').textContent=result.length+' 项';$('libraryRows').replaceChildren();for(const x of result){const row=node('div',undefined,'song');row.append(songText(x));$('libraryRows').append(row);}}
for(const [k,v] of Object.entries(platforms)){const box=node('input'),label=node('label');box.type='checkbox';box.id=k;box.onchange=()=>dirty=true;label.append(box,document.createTextNode(v));$('platforms').append(label);option($('filter'),k,v);option($('libraryFilter'),k,v);}
for(const k of ['name','position','count','hours','mode','enabled'])$(k).oninput=()=>dirty=true;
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

async function loadSources(){
 const data=await api('sources');
 const rows=$('sourceRows'),builtins=$('builtinRows');rows.replaceChildren();builtins.replaceChildren();
 for(const x of data.imported){const row=node('div',undefined,'line'),body=node('div');body.append(node('strong',x.name),node('small',' · '+(x.requested_platforms.map(p=>platforms[p]||p).join(' / ')||'待识别')));row.append(body,node('small','待接入'));rows.append(row);}
 for(const x of data.builtin_preferences){const row=node('div',undefined,'line');row.append(node('span',x.id),node('small','缺少脚本'));builtins.append(row);}
 if(!data.imported.length)rows.append(node('p','尚无导入音源','muted'));
 if(!data.builtin_preferences.length)builtins.append(node('p','尚无内置配置','muted'));
}
action('sourceRefresh',loadSources);
action('sourceImport',async()=>{
 const file=$('sourceFile').files[0];if(!file)throw Error('请选择 JS 或 JSON 文件');
 const js=file.name.toLowerCase().endsWith('.js');if(!js&&!file.name.toLowerCase().endsWith('.json'))throw Error('文件格式不支持');
 if(file.size>(js?1048576:8388608))throw Error('文件过大');
 const r=await fetch('/admin/sources/'+(js?'import-js':'import'),{method:'POST',headers:{'Content-Type':'application/octet-stream','X-Studio-Request':'1'},body:file});
 if(!r.ok)throw Error('导入失败 HTTP '+r.status);
 $('sourceFile').value='';await loadSources();message('音源已保存，等待引擎接入');
});
