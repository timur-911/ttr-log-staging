'use strict';
// Tournament page overview + New TTR helpers (UI refresh).
(function(root){
 const TOURNAMENTS=Object.freeze([{id:'chengdu-2026',name:'ITTF Mixed Team World Cup · Chengdu 2026',start:'2026-11-29',end:'2026-12-06',tables:2}]);
 const $=id=>document.getElementById(id);
 const fmt=d=>{if(!d)return '—';const x=new Date(d+'T00:00:00Z');return isNaN(x)?d:x.toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'});};
 const el=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e;};
 let wired=false;
 function wire(){
  if(wired)return;wired=true;
  const btn=$('ovImport');
  if(btn)btn.addEventListener('click',()=>{location.href='index.html#schedule-import';});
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
  const t=TOURNAMENTS[0],sel=$('ovTournament');
  if(sel&&!sel.options.length)for(const x of TOURNAMENTS)sel.append(new Option(x.name,x.id));
  const matches=Array.isArray(data?.matches)?data.matches:[],officials=Array.isArray(data?.officials)?data.officials:[];
  const dates=[...new Set(matches.map(m=>m.match_date).filter(Boolean))].sort();
  const tables=new Set(matches.map(m=>m.table_number).filter(x=>x!=null));
  $('ovStart').textContent=fmt(dates[0]||t.start);
  $('ovEnd').textContent=fmt(dates[dates.length-1]||t.end);
  $('ovTables').textContent=String(tables.size||t.tables);
  const list=$('ovOfficials');list.replaceChildren();
  $('ovOfficialsCount').textContent=officials.length?'('+officials.length+')':'';
  for(const o of officials){const li=el('li');li.append(el('span','',o.name||'—'));if(o.association_code)li.append(el('span','ov-code',o.association_code));list.append(li);}
  if(!officials.length)list.append(el('li','muted','No match officials loaded.'));
  const days=$('ovDays');days.replaceChildren();
  dates.forEach((d,i)=>{const n=matches.filter(m=>m.match_date===d);const tb=[...new Set(n.map(m=>m.table_number))].sort();const li=el('li');li.append(el('span','ov-day','Day '+(i+1)+' · '+fmt(d)));li.append(el('span','muted',n.length+' team matches · Table'+(tb.length>1?'s ':' ')+tb.join(' & ')));days.append(li);});
  if(!dates.length)days.append(el('li','muted','No competition dates in the schedule yet.'));
  const imp=$('ovImports');if(imp)imp.hidden=!data?.canImport;
 }
 root.TTROverview=Object.freeze({render,openImportFromHash});
})(window);
// Challenge type hints (UI refresh, sketch 3): matched by label so ids may differ between databases.
(function(){
 const HINTS={'service toss angle':'Max. 30 degrees','service toss height':'Min. 16 centimeters','service centre line':'Doubles','service center line':'Doubles','below the playing surface':'Entire ball invisible','inside the end line':'Entire ball is inside'};
 function apply(box){for(const b of box.querySelectorAll('button')){if(b.querySelector('.type-hint'))continue;const h=HINTS[b.textContent.trim().toLowerCase()];if(h){const s=document.createElement('small');s.className='type-hint';s.textContent=h;b.append(s);}}}
 function start(){const box=document.getElementById('types');if(!box)return;apply(box);new MutationObserver(()=>apply(box)).observe(box,{childList:true});}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
