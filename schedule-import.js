'use strict';
// Text-layer parser for the Chengdu 2026 daily umpire schedule template.
function parseSchedulePages(pages, officialList, teamList) {
  const norm=s=>s.normalize('NFKC').replace(/[‐‑–—]/g,'-').replace(/\s+/g,' ').trim().toUpperCase();
  const officialKey=s=>norm(s).replace(/^\d+\s*/, '').replace(/\s+(SIN|SGP)$/, ' SIN');
  const lookup=r=>{if(!r)throw Error('Missing official');const found=officialList.filter(o=>officialKey(o.name+' '+o.association_code)===officialKey(r.s));if(found.length!==1)throw Error('Unknown or ambiguous official: '+r.s);return found[0].id;};
  const codes=new Set(teamList.map(t=>t.code));
  const result=[]; let date=null;
  for(const page of pages){
    const items=page.items.filter(i=>i.str.trim()).map(i=>({s:i.str,x:i.transform[4]*841.68/page.width,y:(page.height-i.transform[5])*595.2/page.height}));
    const lines=(a)=>{let rows=[];for(const i of [...a].sort((a,b)=>a.y-b.y)){let r=rows.find(r=>Math.abs(r.y-i.y)<3);if(!r){r={y:i.y,items:[]};rows.push(r);}r.items.push(i);}return rows.map(r=>({y:r.y,s:r.items.sort((a,b)=>a.x-b.x).map(i=>i.s).join(' ').replace(/\s+/g,' ').trim()}));};
    // Day 8 portrait PDF: the date is not in the text layer (banner is raster).
    // Accept only the exact five final-day slots, and validate all teams and officials.
    const singleFinal=items.some(i=>norm(i.s)==='TABLE 1')&&items.some(i=>norm(i.s)==='RESERVE/CALL AREA')&&!items.some(i=>/^TABLE [2-4]$/.test(norm(i.s)));
    if(singleFinal){
      const d='2026-12-06';
      if(date&&date!==d)throw Error('Import one competition day at a time.');date=d;
      const times=lines(items.filter(i=>i.x<130&&i.y>140&&i.y<510)).filter(r=>/^\d{1,2}:\d{2}$/.test(r.s));
      const quals=lines(items.filter(i=>i.x>=130&&i.x<250&&i.y>140&&i.y<510));
      const rr=lines(items.filter(i=>i.x>=250&&i.x<545&&i.y>140&&i.y<510));
      const expected=[['09:30','9/10','SVK','CRO','NB'],['11:30','5/6','FRA','RUS','FB'],['13:30','3/4','GER','KOR','FB'],['18:00','7/8','TPE','HKG','NB'],['20:00','F','CHN','JPN','NB']];
      if(times.length!==expected.length)throw Error('Unsupported single-table final-day schedule.');
      for(const [time,stage,a,b,q] of expected){
        const t=times.find(x=>x.s===time),j=rr.findIndex(x=>norm(x.s)===stage+' '+a+' / '+b);
        if(!t||j<0||t.y-rr[j].y<10||t.y-rr[j].y>40||!codes.has(a)||!codes.has(b))throw Error('Cannot verify final-day match '+time);
        const u=rr[j+1],au=rr[j+2];
        if(!u||!au||Math.abs(u.y-t.y)>10||au.y-u.y<10||au.y-u.y>35)throw Error('Missing officials for '+time);
        const uid=lookup(u),aid=lookup(au),qual=quals.find(x=>Math.abs(x.y-t.y)<8)?.s||'';
        if(uid===aid||(q==='NB'?!/not before/i.test(qual):!/followed by/i.test(qual)))throw Error('Invalid crew or qualifier for '+time);
        result.push({match_date:d,scheduled_time:time,table_number:1,stage:stage==='F'?'Final':stage,team_a:a,team_b:b,umpire_id:uid,assistant_umpire_id:aid,time_qualifier:q});
      }
      continue;
    }
    const footer=norm(lines(items.filter(i=>i.y>510)).map(r=>r.s).join(' '));
    const dm=footer.match(/\b(\d{1,2})\s+(NOVEMBER|DECEMBER)\s+2026\b/);
    if(!dm)throw Error('Could not identify schedule date in PDF footer.');
    const d=`2026-${dm[2]==='NOVEMBER'?'11':'12'}-${dm[1].padStart(2,'0')}`;
    if(date&&date!==d)throw Error('Import one competition day at a time.');date=d;
    // Day 7 adds a second start-time column and placement matches / TBD teams.
    const splitStart=items.some(i=>/T2\s*\/\s*T3/i.test(i.s)&&i.y<180);
    if(splitStart){
      const headers=items.filter(i=>i.y>115&&i.y<155).map(i=>({n:Number(norm(i.s).match(/^TABLE\s+([1-4])$/)?.[1]),x:i.x})).filter(i=>i.n);
      const h1=headers.find(h=>h.n===1),h2=headers.find(h=>h.n===2);
      if(!h1||!h2)throw Error('Cannot find split-start table headers.');
      const pitch=h2.x-h1.x,left=h1.x-pitch/2+18;
      const times1=lines(items.filter(i=>i.x<90&&i.y>170&&i.y<515)).filter(r=>/^\d{1,2}:\d{2}$/.test(r.s));
      const times2=lines(items.filter(i=>i.x>=90&&i.x<135&&i.y>170&&i.y<515)).filter(r=>/^\d{1,2}:\d{2}$/.test(r.s));
      const qualifiers=lines(items.filter(i=>i.x>=135&&i.x<left&&i.y>170&&i.y<515));
      if(!times1.length||times1.length!==times2.length)throw Error('Incomplete split-start time columns.');
      const before=result.length;
      for(let table=1;table<=2;table++){
        const rr=lines(items.filter(i=>i.x>=left+(table-1)*pitch&&i.x<left+table*pitch&&i.y>170&&i.y<515));
        const times=table===1?times1:times2;
        for(const time of times){
          const head=rr.find(r=>r.y<time.y&&time.y-r.y<38&&/^(?:SF|FINAL|\d+\s*\/\s*\d+)\s+(?:[A-Z]{3}\s*\/\s*[A-Z]{3}|TBD)$/.test(norm(r.s)));
          if(!head)throw Error('Missing match heading: '+time.s+' T'+table);
          const pair=norm(head.s).match(/^(SF|FINAL|\d+\s*\/\s*\d+)\s+(?:([A-Z]{3})\s*\/\s*([A-Z]{3})|(TBD))$/);
          const u=rr.find(r=>Math.abs(r.y-time.y)<7&&r.y>head.y);
          const a=rr.find(r=>r.y-time.y>12&&r.y-time.y<35);
          const uid=lookup(u),aid=lookup(a);
          if(uid===aid)throw Error('Same U and AU');
          if(!pair[4]&&(!codes.has(pair[2])||!codes.has(pair[3])||pair[2]===pair[3]))throw Error('Unknown teams: '+head.s);
          const q=qualifiers.find(r=>Math.abs(r.y-time.y)<7)?.s||'';
          if(!/not before|followed by/i.test(q))throw Error('Missing time qualifier: '+time.s);
          result.push({match_date:date,scheduled_time:time.s.padStart(5,'0'),table_number:table,stage:pair[1],team_a:pair[2]||null,team_b:pair[3]||null,umpire_id:uid,assistant_umpire_id:aid,time_qualifier:/not before/i.test(q)?'NB':'FB',split_start:true});
        }
      }
      if(result.length-before!==times1.length*2)throw Error('Incomplete split-start schedule.');
      continue;
    }
    const times=lines(items.filter(i=>i.x<90&&i.y>170&&i.y<515)).filter(r=>/^\d{1,2}:\d{2}$/.test(r.s));
    const qualifiers=lines(items.filter(i=>i.x>=90&&i.x<143&&i.y>170&&i.y<515));
    if(!times.length)throw Error('No scheduled time rows found.');
    // Column widths change when the daily schedule has three rather than four match tables.
    // Derive the pitch from the actual Table 1 and Table 2 headers, not a fixed four-table grid.
    const headers=items.filter(i=>i.y>115&&i.y<155).map(i=>({n:Number(norm(i.s).match(/^TABLE\s+([1-4])$/)?.[1]),x:i.x})).filter(i=>i.n);
    const h1=headers.find(i=>i.n===1),h2=headers.find(i=>i.n===2);
    if(!h1||!h2||h2.x-h1.x<80||h2.x-h1.x>220)throw Error('Could not identify match-table column widths from PDF headers.');
    const pitch=h2.x-h1.x;
    // The template's first table starts just after the fixed time/qualifier columns.
    const firstLeft=143;
    for(let table=1;table<=2;table++){
      const left=firstLeft+(table-1)*pitch,right=left+pitch;
      const rr=lines(items.filter(i=>i.x>=left&&i.x<right&&i.y>170&&i.y<515));
      for(let j=0;j<rr.length;j++){
        const pair=norm(rr[j].s).match(/^(G[12]|SF|FINAL|\d+\s*[-–]\s*\d+\s*POS\.?)?\s*([A-Z]{3})\s*\/\s*([A-Z]{3})$/);
        if(!pair)continue;
        const time=times.find(t=>t.y>rr[j].y&&t.y-rr[j].y<52);
        if(!time)throw Error('Cannot associate match with scheduled time: '+rr[j].s);
        if(!codes.has(pair[2])||!codes.has(pair[3])||pair[2]===pair[3])throw Error('Unknown or repeated team: '+rr[j].s);
        const u=rr[j+1],a=rr[j+2];if(!u||!a||u.y-rr[j].y>40||a.y-rr[j].y>70)throw Error('Missing officials for '+rr[j].s);
        const uid=lookup(u),aid=lookup(a);if(uid===aid)throw Error('Same U and AU');
        const q=qualifiers.find(r=>Math.abs(r.y-time.y)<6)?.s||'';
        result.push({match_date:date,scheduled_time:time.s.padStart(5,'0'),table_number:table,stage:pair[1]||null,team_a:pair[2],team_b:pair[3],umpire_id:uid,assistant_umpire_id:aid,time_qualifier:/not before/i.test(q)?'NB':/followed by/i.test(q)?'FB':null});j+=2;
      }
    }
    // Refuse incomplete pages rather than silently losing matches.
    if(result.length!==times.length*2)throw Error('Incomplete or unsupported layout: expected '+times.length*2+' T1/T2 matches, found '+result.length+'.');
  }
  if(!result.length||new Set(result.map(r=>r.match_date+r.scheduled_time+r.table_number)).size!==result.length)throw Error('Empty or duplicate schedule rows.');
  return result.sort((a,b)=>a.scheduled_time.localeCompare(b.scheduled_time)||a.table_number-b.table_number);
}
function buildScheduleDraft(parsed,matches,reviews,competitionId){
 return parsed.map(r=>{
  const daySlots=matches.filter(m=>m.match_date===r.match_date&&m.table_number===r.table_number);
  const old=daySlots.find(m=>m.scheduled_time.slice(0,5)===r.scheduled_time);
  if(!old){
   // The official Day 7 PDF adds the 14:00 T1 match missing in the original general schedule.
   // Never repurpose another match or silently insert arbitrary unmatched times.
   if(!r.split_start||r.match_date!=='2026-12-05'||r.table_number!==1||r.scheduled_time!=='14:00'||r.team_a!=='FRA'||r.team_b!=='TPE')throw Error('No existing slot: '+r.match_date+' '+r.scheduled_time+' T'+r.table_number+'. Update general schedule manually.');
   const peer=matches.find(m=>m.match_date===r.match_date&&m.table_number===2&&m.scheduled_time.slice(0,5)==='14:00');
   if(!peer||peer.session_number!==13)throw Error('Cannot verify Day 7 afternoon session for new T1 slot.');
   const patch={competition_id:competitionId,match_date:r.match_date,session_number:peer.session_number,scheduled_time:r.scheduled_time+':00',table_number:r.table_number,stage:r.stage,team_a:r.team_a,team_b:r.team_b,umpire_id:r.umpire_id,assistant_umpire_id:r.assistant_umpire_id,time_qualifier:r.time_qualifier};
   return {...r,old:null,patch,changed:true,create:true};
  }
  const patch={team_a:r.split_start&&r.team_a===null?old.team_a:r.team_a,team_b:r.split_start&&r.team_b===null?old.team_b:r.team_b,umpire_id:r.umpire_id,assistant_umpire_id:r.assistant_umpire_id,stage:r.stage||old.stage,time_qualifier:r.time_qualifier};
  if(reviews.some(x=>x.match_id===old.id)&&(old.team_a!==patch.team_a||old.team_b!==patch.team_b))throw Error('Existing TTR records prevent changing teams for '+r.scheduled_time+' T'+r.table_number);
  return {...r,team_a:patch.team_a,team_b:patch.team_b,old,patch,changed:Object.keys(patch).some(k=>patch[k]!==old[k]),create:false};
 });
}
let scheduleDraft=[];
function scheduleMessage(s){$('pdfMessage').textContent=s;}
function previewSchedule(){const cols=['Date','Time','Table','Group / stage','Team A','Team B','Umpire','Assistant umpire','Action'];$('pdfPreview').innerHTML='<thead><tr>'+cols.map(c=>`<th>${c}</th>`).join('')+'</tr></thead><tbody>'+scheduleDraft.map(r=>'<tr>'+[r.match_date,r.scheduled_time,r.table_number,r.stage||r.old?.stage,r.team_a,r.team_b,name(officials,r.umpire_id),name(officials,r.assistant_umpire_id),r.create?'Create new slot':r.changed?'Update':'No change'].map(c=>`<td>${esc(c)}</td>`).join('')+'</tr>').join('')+'</tbody>';$('pdfApply').disabled=!scheduleDraft.some(r=>r.changed);}
$('pdfFile').onchange=async()=>{scheduleDraft=[];$('pdfApply').disabled=true;$('pdfPreview').replaceChildren();try{requirePermission('schedule.import');const f=$('pdfFile').files[0];if(!f)return;if(f.size>15*1024*1024)throw Error('PDF exceeds 15 MB.');$('pdfFile').disabled=true;scheduleMessage('Reading PDF…');scheduleMessage('Loading PDF reader…');await perfLog.measure('library.pdf',()=>window.TTRResources.load('pdf'));requirePermission('schedule.import');scheduleMessage('Reading PDF…');pdfjsLib.GlobalWorkerOptions.workerSrc='https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js';const doc=await pdfjsLib.getDocument({data:new Uint8Array(await f.arrayBuffer()),isEvalSupported:false}).promise;let pages=[];try{for(let i=1;i<=doc.numPages;i++){const p=await doc.getPage(i),vp=p.getViewport({scale:1});pages.push({width:vp.width,height:vp.height,items:(await p.getTextContent()).items});}}finally{await doc.destroy();}await loadRefs();await loadReviews();requirePermission('schedule.import');const parsed=parseSchedulePages(pages,officials,teams);scheduleDraft=buildScheduleDraft(parsed,matches,reviews,C);previewSchedule();scheduleMessage(`${scheduleDraft.length} matches found. Check teams and officials before applying.`);}catch(e){scheduleDraft=[];scheduleMessage(e.message);}finally{$('pdfFile').disabled=false;}};
$('pdfApply').onclick=async()=>{if(!accessValidated||!workspaceReady||!can('schedule.import')||!scheduleDraft.length)return;if(!confirm('Apply these schedule changes to the shared database?'))return;let n=0;$('pdfApply').disabled=true;$('pdfFile').disabled=true;try{if(!await revalidateAuthorization())return;await loadReviews();for(const r of scheduleDraft.filter(r=>r.changed)){requirePermission('schedule.import');if(r.create){const {data,error}=await db.from('team_matches').insert(r.patch).select('id');await confirmWriteResult(error,data,null);invalidateScheduleCache();n++;continue;}if(reviews.some(x=>x.match_id===r.old.id)&&(r.old.team_a!==r.patch.team_a||r.old.team_b!==r.patch.team_b||r.patch.scheduled_time))throw Error('Match now has TTR records. Recheck schedule.');let q=db.from('team_matches').update(r.patch).eq('id',r.old.id).eq('competition_id',C);for(const k of Object.keys(r.patch))q=r.old[k]==null?q.is(k,null):q.eq(k,r.old[k]);const {data,error}=await q.select('id');await confirmWriteResult(error,data,r.old.id);invalidateScheduleCache();n++;}scheduleMessage(`${n} slots saved successfully. Match officials: use Refresh data before entering the next review.`);scheduleDraft=[];await loadRefs();await loadReviews();}catch(e){if(!leaving)scheduleMessage(`${n} slots saved before interruption. ${e.message} Re-select PDF to retry remaining changes.`);}finally{$('pdfFile').disabled=false;$('pdfFile').value='';$('pdfApply').disabled=true;}};
