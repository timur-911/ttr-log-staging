'use strict';
// Schedule page: umpire crews from the imported schedules (csdm_api), read only.
// Administrators also see schedules that are not published yet, and publish them.
(function(root){
 const $=id=>document.getElementById(id);
 const el=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e;};
 const CREW=Object.freeze({U:'U',AU:'AU',RESERVE:'R'});
 const CREW_NAMES=Object.freeze({U:'Umpire',AU:'Assistant umpire',RESERVE:'Reserve'});
 let list=[],data=null,day=null,sequence=0,wired=false,unavailable=false,working=false;
 async function api(fn,args){
  const {data:r,error}=await db.schema('csdm_api').rpc(fn,args);
  if(error)throw Object.assign(Error(error.message||'Request failed'),{code:error.code});
  if(r?.status==='ERROR')throw Object.assign(Error(r.message||'Request failed'),{code:r.code});
  return r;
 }
 // Not installed on this server: the page says so instead of failing.
 const missing=e=>['PGRST106','PGRST202'].includes(e.code);
 function today(zone){try{return new Intl.DateTimeFormat('en-CA',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}catch{return '';}}
 const days=()=>[...new Set((data?.duties||[]).map(d=>d.date))].sort();
 const dayLabel=d=>new Date(d+'T00:00:00Z').toLocaleDateString('en-GB',{weekday:'short',day:'numeric',month:'short',timeZone:'UTC'});
 function rangeLabel(a,b){const f=(d,y)=>new Date(d+'T00:00:00Z').toLocaleDateString('en-GB',{day:'numeric',month:'short',...(y?{year:'numeric'}:{}),timeZone:'UTC'});return f(a,a.slice(0,4)!==b.slice(0,4))+' — '+f(b,true);}
 async function open(id){
  const seq=++sequence,next=id?await api('schedule',{competition:id}):null;
  if(seq!==sequence)return false;
  data=next;const all=days(),now=data?today(data.timezone):'';
  if(!all.includes(day))day=all.includes(now)?now:all[0]||null;
  return true;
 }
 // Called by app.js in place of the review datasets.
 async function load(){
  try{list=await api('schedules');unavailable=false;}
  catch(e){if(!missing(e))throw e;list=[];data=null;unavailable=true;return true;}
  const keep=list.some(x=>x.id===data?.id)?data.id:list[0]?.id;
  await open(keep);return true;
 }
 function cell(duties,label){
  const td=el('td',duties.length?'':'sch-empty');td.dataset.label=label;
  for(const d of duties){
   const box=el('div','sch-duty');
   const match=d.match?.tie||d.match?.matchup;
   if(d.match?.round)box.append(el('div','sch-round',d.match.round));
   if(match)box.append(el('div','sch-match',match));
  else if(d.kind==='table_crew')box.append(el('div','sch-match sch-tbc','Teams to be confirmed'));
   for(const p of d.crew){
    const row=el('div','sch-person');
    if(CREW[p.role]&&d.kind==='table_crew'){const r=el('abbr','sch-role',CREW[p.role]);r.title=CREW_NAMES[p.role];row.append(r);}
    row.append(el('span','',p.name||'—'));if(p.association)row.append(el('span','ov-code',p.association));
    box.append(row);
   }
   td.append(box);
  }
  return td;
 }
 function grid(){
  const table=$('schGrid');table.replaceChildren();
  const duties=(data?.duties||[]).filter(d=>d.date===day);if(!duties.length)return;
  const places=new Map();
  for(const d of duties){const key=d.place?.label||'—';if(!places.has(key))places.set(key,d.place?.table_number??Infinity);}
  const columns=[...places].sort((a,b)=>a[1]===b[1]?a[0].localeCompare(b[0]):a[1]-b[1]).map(x=>x[0]);
  const times=[...new Set(duties.map(d=>d.time||''))].sort((a,b)=>!a-!b||a.localeCompare(b));
  const head=el('tr');head.append(el('th','','Time'));for(const c of columns)head.append(el('th','',c));
  for(const th of head.children)th.scope='col';
  const thead=el('thead');thead.append(head);const body=el('tbody');
  for(const t of times){
   const tr=el('tr'),th=el('th','sch-time',t||'No time');th.scope='row';tr.append(th);
   for(const c of columns)tr.append(cell(duties.filter(d=>(d.time||'')===t&&(d.place?.label||'—')===c),c));
   body.append(tr);
  }
  table.append(thead,body);
 }
 function render(){
  wire();
  const select=$('schTournament'),none=!data;
  select.replaceChildren(...list.map(x=>new Option(x.name+(x.published?'':' (not published)'),x.id)));if(data)select.value=data.id;
  $('schControls').hidden=none;$('schGridWrap').hidden=none;$('schLegend').hidden=none;$('schEmpty').hidden=!none;
  $('schEmpty').textContent=unavailable?'Schedules are not available on this site yet.':'No schedule has been published yet.';
  if(none){$('schAdmin').hidden=true;$('schGrid').replaceChildren();return;}
  root.TTREventHeader?.apply(data.name+' | '+rangeLabel(data.starts_on,data.ends_on));
  $('schDays').replaceChildren(...days().map(d=>{const b=el('button',d===day?'active':'',dayLabel(d));b.type='button';b.setAttribute('aria-pressed',String(d===day));b.dataset.day=d;return b;}));
  const updated=data.updated_at?new Date(data.updated_at):null;
  $('schMeta').textContent='Local time, '+data.timezone+(updated&&!isNaN(updated)?' · Updated '+updated.toLocaleString('en-GB',{day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',timeZone:data.timezone}):'');
  $('schAdmin').hidden=!can('schedule.manage');$('schAdmin').dataset.published=String(data.published);
  $('schState').textContent=data.published?'Published: everyone with access to the site sees this schedule.':'Not published: only administrators see this schedule.';
  $('schPublish').textContent=data.published?'Unpublish':'Publish';$('schPublish').disabled=working;
  grid();
 }
 async function run(task){
  if(working)return;working=true;$('schPublish').disabled=true;$('schRefresh').disabled=true;
  try{status('Loading…');if(!await revalidateAuthorization())return;await task();status('Connected');}
  catch(e){status(e.message||'Request failed',true);}
  finally{working=false;$('schRefresh').disabled=false;if(accessValidated&&!leaving)render();}
 }
 function wire(){
  if(wired)return;wired=true;
  $('schTournament').addEventListener('change',e=>{const id=e.target.value;run(()=>open(id));});
  $('schDays').addEventListener('click',e=>{const b=e.target.closest('[data-day]');if(!b)return;day=b.dataset.day;render();$('schDays').querySelector('.active')?.focus();});
  $('schRefresh').addEventListener('click',()=>run(load));
  $('schPublish').addEventListener('click',()=>run(async()=>{requirePermission('schedule.manage');await api('publish_schedule',{competition:data.id,published:!data.published});await load();}));
 }
 root.TTRSchedule=Object.freeze({load,render});
})(window);
