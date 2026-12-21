'use strict';
// Tournament page overview + New TTR helpers (UI refresh).
(function(root){
 // 2026 WTT Champions, WTT Smash and ITTF World events (ittf.com/2026-events-calendar). Only Chengdu has data; the rest are a demo list.
 const T=(id,name,start,end,live=false,short=null)=>Object.freeze({id,name,start,end,live,short});
 const TOURNAMENTS=Object.freeze([
  T('wtt-champions-doha-2026','WTT Champions Doha 2026','2026-01-07','2026-01-11'),
  T('singapore-smash-2026','Singapore Smash 2026','2026-02-19','2026-03-01'),
  T('wtt-champions-chongqing-2026','WTT Champions Chongqing 2026','2026-03-10','2026-03-15'),
  T('ittf-world-cup-2026',"ITTF Men's & Women's World Cup 2026",'2026-03-30',null),
  T('ittf-world-masters-2026','ITTF World Masters Championships 2026 · Gangneung','2026-06-05','2026-06-12'),
  T('united-states-smash-2026','United States Smash 2026','2026-06-25','2026-07-05'),
  T('wtt-champions-yokohama-2026','WTT Champions Yokohama 2026','2026-08-05','2026-08-09'),
  T('europe-smash-sweden-2026','Europe Smash – Sweden 2026','2026-08-13','2026-08-23'),
  T('wtt-champions-macao-2026','WTT Champions Macao 2026','2026-09-08','2026-09-13'),
  T('china-smash-2026','China Smash 2026','2026-10-01','2026-10-11'),
  T('wtt-champions-montpellier-2026','WTT Champions Montpellier 2026','2026-10-27','2026-11-01'),
  T('wtt-champions-germany-2026','WTT Champions Germany 2026','2026-11-03','2026-11-08'),
  T('ittf-world-youth-2026','ITTF World Youth Championships 2026 · Manama','2026-11-21','2026-11-28'),
  T('ittf-world-para-2026','ITTF World Para Championships 2026 · Pattaya','2026-11-23','2026-11-29'),
  T('chengdu-2026','ITTF Mixed Team World Cup 2026 · Chengdu','2026-11-29','2026-12-06',true,'ITTF Mixed Team World Cup 2026')
 ]);
 const LIVE='chengdu-2026';
 let lastData=null;
 const $=id=>document.getElementById(id);
 const fmt=d=>{if(!d)return '—';const x=new Date(d+'T00:00:00Z');return isNaN(x)?d:x.toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'});};
 const el=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e;};
 const MON=['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
 const dm=d=>{const[y,m,dd]=d.split('-').map(Number);return{y,t:dd+' '+MON[m-1]};};
 function headerText(x){const a=dm(x.start);const name=x.short||x.name;if(!x.end)return name+' | '+a.t+' '+a.y;const b=dm(x.end);return name+' | '+a.t+(a.y!==b.y?' '+a.y:'')+' — '+b.t+' '+b.y;}
 let wired=false;
 function wire(){
  if(wired)return;wired=true;
  const btn=$('ovImport');
  if(btn)btn.addEventListener('click',()=>{const pnl=$('ovImportPanel');if(!pnl)return;pnl.hidden=!pnl.hidden;btn.setAttribute('aria-expanded',String(!pnl.hidden));if(!pnl.hidden)$('pdfFile')?.focus();});
  const note=$('ovImportNote'),soon=label=>()=>{if(note)note.textContent=label+' import is not available yet.';};
  $('ovImportGeneral')?.addEventListener('click',soon('General schedule'));
  $('ovImportDaily')?.addEventListener('click',soon('Daily schedule'));
 }
 function openImportFromHash(){
  if(location.hash!=='#schedule-import')return;const d=$('scheduleEdit');if(!d||d.hidden)return;
  d.open=true;const f=$('pdfFile');(f||d).scrollIntoView({block:'center'});f?.focus();
  history.replaceState(null,'',location.pathname+location.search);
 }
 function render(data){
  if(!$('ovStart'))return;wire();
  lastData=data;const sel=$('ovTournament');
  if(sel&&!sel.options.length){for(const x of TOURNAMENTS)sel.append(new Option(x.name+(x.live?'':' (demo)'),x.id));const saved=root.TTREventHeader?.current();sel.value=TOURNAMENTS.some(x=>x.id===saved)?saved:LIVE;sel.addEventListener('change',()=>{const x=TOURNAMENTS.find(y=>y.id===sel.value);if(x)root.TTREventHeader?.set(x.id,headerText(x));render(lastData);});}
  const t=TOURNAMENTS.find(x=>x.id===sel?.value)||TOURNAMENTS.find(x=>x.live);
  const note=$('ovDemoNote');if(note)note.hidden=t.live;
  if(!t.live){$('ovStart').textContent=fmt(t.start);$('ovEnd').textContent=fmt(t.end);$('ovTables').textContent='—';$('ovOfficialsCount').textContent='';
   for(const id of ['ovOfficials','ovDays','ovAppoint']){const l0=$(id);if(!l0)continue;const l=$(id);l.replaceChildren(el('li','muted','No data for this tournament yet.'));}
   const imp=$('ovImports');if(imp)imp.hidden=true;return;}
  const matches=Array.isArray(data?.matches)?data.matches:[],officials=Array.isArray(data?.officials)?data.officials:[];
  const dates=[...new Set(matches.map(m=>m.match_date).filter(Boolean))].sort();
  const tables=new Set(matches.map(m=>m.table_number).filter(x=>x!=null));
  $('ovStart').textContent=fmt(t.start);
  $('ovEnd').textContent=fmt(t.end);
  $('ovTables').textContent=String(tables.size||2);
  const roster=(root.TTRRoster||{})[t.id]||null;
  const list=$('ovOfficials');list.replaceChildren();
  if(roster){
   $('ovOfficialsCount').textContent='('+roster.length+')';
   for(const o of roster){const li=el('li');li.append(el('span','',o.name));li.append(el('span','ov-code',[o.role,o.country].filter(Boolean).join(' · ')));list.append(li);}
  }else{
   $('ovOfficialsCount').textContent=officials.length?'('+officials.length+')':'';
   for(const o of officials){const li=el('li');li.append(el('span','',o.name||'—'));if(o.association_code)li.append(el('span','ov-code',o.association_code));list.append(li);}
   if(!officials.length)list.append(el('li','muted','No match officials loaded.'));
  }
  const ttr=(roster||[]).filter(o=>o.role==='TTR Match Official');
  const days=$('ovDays');days.replaceChildren();
  const span=[];for(let d=new Date(t.start+'T00:00:00Z'),e=new Date((t.end||t.start)+'T00:00:00Z');d<=e;d.setUTCDate(d.getUTCDate()+1))span.push(d.toISOString().slice(0,10));
  span.forEach((d,i)=>{const on=ttr.filter(o=>!o.days||(o.days[0]<=d&&d<=o.days[1])).map(o=>o.name);const li=el('li');li.append(el('span','ov-day','Day '+(i+1)+' · '+fmt(d)));li.append(el('span',on.length?'':'muted',on.length?on.join(', '):'No TTR match official'));days.append(li);});
  if(!ttr.length)days.replaceChildren(el('li','muted','No TTR match officials in the roster.'));
  const ap=$('ovAppoint');
  if(ap){ap.replaceChildren();let saved={};try{saved=JSON.parse(localStorage.getItem('ttr-mo-tables-v1:'+t.id)||'{}')||{};}catch{}
   for(const o of ttr){const li=el('li');li.append(el('span','',o.name));const s=document.createElement('select');s.setAttribute('aria-label','Table for '+o.name);for(const [v,l] of [['','Not assigned'],['1','Table 1'],['2','Table 2']])s.append(new Option(l,v));s.value=saved[o.name]||'';
    s.addEventListener('change',()=>{saved[o.name]=s.value;try{localStorage.setItem('ttr-mo-tables-v1:'+t.id,JSON.stringify(saved));}catch{}});li.append(s);ap.append(li);}
   if(!ttr.length)ap.append(el('li','muted','No TTR match officials in the roster.'));}
  const imp=$('ovImports');if(imp)imp.hidden=!data?.canImport;
 }
 root.TTROverview=Object.freeze({render,openImportFromHash});
})(window);
// Games score (sets won A : B) is display-only for now: it is not saved. The hidden #game keeps an existing record's game number on edit.
(function(){
 function start(){
  const g=document.getElementById('game'),a=document.getElementById('gamesA'),b=document.getElementById('gamesB');
  if(!g||!a||!b||g.type!=='hidden')return;
  const d=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');
  Object.defineProperty(g,'value',{configurable:true,get(){return d.get.call(g);},set(x){d.set.call(g,x);a.value='';b.value='';}});
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
// Operational Dashboard: "Service Toss Angle" tab (panel moved from Statistics).
(function(){
 function start(){
  const sec=document.getElementById('dashboard'),tab=document.getElementById('dashTabAngle'),panel=document.getElementById('dashAnglePanel');
  if(!sec||!tab||!panel)return;
  const themes=()=>[...sec.querySelectorAll('[data-dash-theme]')];
  function setAngle(on){
   sec.classList.toggle('angle-mode',on);panel.hidden=!on;tab.classList.toggle('active',on);tab.setAttribute('aria-selected',String(on));tab.tabIndex=on?0:-1;
   for(const b of themes()){const sel=!on&&b.classList.contains('active');b.setAttribute('aria-selected',String(sel));}
  }
  tab.addEventListener('click',()=>setAngle(true));
  for(const b of themes())b.addEventListener('click',()=>setAngle(false),true);
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
// Challenge type order switch: Normal order (ids 1-10) / Frequent first.
(function(){
 const FREQ=[4,5,1,10,2,3,6,7,8,9],KEY='ttr-type-order-v1';
 function start(){
  const box=document.getElementById('types'),btns=[...document.querySelectorAll('[data-type-order]')];
  if(!box||!btns.length)return;
  let mode='frequent';try{if(localStorage.getItem(KEY)==='normal')mode='normal';}catch{}
  const rank=id=>{const n=Number(id);if(mode==='normal')return n;const i=FREQ.indexOf(n);return i<0?99:i;};
  function apply(){
   for(const b of btns){const on=b.dataset.typeOrder===mode;b.classList.toggle('active',on);b.setAttribute('aria-pressed',String(on));}
   const items=[...box.children],sorted=[...items].sort((x,y)=>rank(x.dataset.id)-rank(y.dataset.id));
   if(sorted.some((e,i)=>e!==items[i]))box.append(...sorted);
  }
  for(const b of btns)b.addEventListener('click',()=>{mode=b.dataset.typeOrder;try{localStorage.setItem(KEY,mode);}catch{}apply();});
  new MutationObserver(apply).observe(box,{childList:true});apply();
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
