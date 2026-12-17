import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {performance} from 'node:perf_hooks';
import {randomUUID} from 'node:crypto';

export async function finalValidation(h){
 const {dirs,context,login,ready,nav,open,create,byNote,count,waitText,api,payload,XLSX,blocked,errors}=h;
 const results=[];
 async function check(id,fn){const b=blocked.length,e=errors.length;try{const detail=await fn();assert.equal(blocked.length,b,'external request');assert.equal(errors.length,e,'browser exception');results.push({id,status:'PASS',detail});}catch(err){results.push({id,status:'FAIL',detail:String(err.message).slice(0,250)});}console.log('FINAL '+JSON.stringify(results.at(-1)));}
 const files=fs.readdirSync(dirs.rc).filter(n=>/\.html$/.test(n));
 const sources=files.map(n=>[n,fs.readFileSync(path.join(dirs.rc,n),'utf8')]);
 const loader=fs.readFileSync(path.join(dirs.rc,'resource-loader.js'),'utf8');
 const importer=fs.readFileSync(path.join(dirs.rc,'schedule-import.js'),'utf8');
 await check('SEC-03',async()=>{const found=sources.flatMap(([n,s])=>[...s.matchAll(/https:\/\/cdn\.jsdelivr\.net\/npm\/@supabase\/supabase-js@([^"'\s<>]+)/g)].map(m=>[n,m[1]]));assert.ok(found.length,'no Supabase references found');assert.ok(found.every(([,v])=>v==='2.89.0'||v.startsWith('2.89.0/')),'Supabase CDN version differs from tested 2.89.0');return {references:found.length};});
 await check('SEC-04',async()=>{const missing=sources.flatMap(([n,s])=>[...s.matchAll(/<script\b[^>]*\bsrc=["']https:\/\/[^>]+>/gi)].filter(m=>! /\bintegrity=["']sha(?:256|384|512)-/.test(m[0])).map(()=>n));assert.equal(missing.length,0,'external script tags without SRI: '+missing.join(', '));assert.ok(!/https:\/\//.test(loader),'dynamic CDN loader requires verified integrity evidence');assert.ok(!/workerSrc\s*=\s*['"]https:\/\//.test(importer),'remote worker requires integrity evidence');});
 const notes=['=1+1',' +1+1','-1+1','@SUM(1,2)','\t=1+1'];
 await check('SEC-05',async()=>{const note='<b data-rbac11f-marker="yes">RBAC11F literal</b>';const p=await context();try{await login(p,'mo','index.html');await ready(p,'entry');await create(p,note);const r=byNote(note);assert.ok(r);await open(p,'index.html?edit='+r.id);await ready(p,'entry');await p.waitForFunction(n=>document.querySelector('#notes')?.value===n,note);assert.equal(await p.locator('[data-rbac11f-marker]').count(),0);return 'literal Notes round-trip; no injected HTML element';}finally{await p.context().close();}});
 await check('SEC-06',async()=>{for(const note of notes){const r=await api.mo.from('ttr_reviews').insert({...payload,notes:note});assert.ok(!r.error,r.error?.code);}const p=await context();try{await login(p,'observer','export.html');await ready(p,'export');for(const ext of ['csv','xlsx']){const [d]=await Promise.all([p.waitForEvent('download'),p.locator('#'+ext).click()]);const bytes=fs.readFileSync(await d.path());if(ext==='csv'){for(const n of notes)assert.ok(bytes.toString().includes('"\''+n.replaceAll('"','""')+'"'),'CSV formula neutralization');}else{const sh=XLSX.read(bytes,{type:'buffer',cellFormula:true}).Sheets['Raw TTR Data'];const cells=Object.entries(sh).filter(([k])=>!k.startsWith('!')).map(([,v])=>v);for(const n of notes)assert.ok(cells.some(c=>c.v===n&&c.t==='s'&&!c.f),'XLSX text cell missing');}}}finally{await p.context().close();}});
 const N=30;
 async function measure(id,limit,fn){await check(id,async()=>{const values=[];for(let i=0;i<N;i++){const t=performance.now();await fn(i);values.push(performance.now()-t);}values.sort((a,b)=>a-b);const q=p=>values[Math.ceil(p*N)-1];const detail={n:N,p50:Math.round(q(.5)),p95:Math.round(q(.95)),max:Math.round(values.at(-1)),limit,rows:count()};console.log('METRIC '+id+' '+JSON.stringify(detail));assert.ok(q(.95)<=limit,id+' p95 exceeds '+limit);return detail;});}
 await measure('P01',5000,async()=>{const p=await context();try{await login(p,'observer');await ready(p,'journal');await waitText(p,'#journalCount',new RegExp('^'+count()+' records'));}finally{await p.context().close();}});
 const p=await context();try{await login(p,'observer');await ready(p,'journal');
 await measure('P02',3000,async()=>{await nav(p,'export');await nav(p,'journal');await waitText(p,'#journalCount',new RegExp('^'+count()+' records'));});
 await measure('P03',500,async()=>{const r=await api.observer.from('ttr_reviews').select('id').eq('competition_id',payload.competition_id).limit(500);assert.ok(!r.error,r.error?.code);});
 const writer=await context();try{await login(writer,'mo','index.html');await ready(writer,'entry');await measure('P04',1500,async()=>{const note='perf-save-'+randomUUID();await create(writer,note);assert.ok(byNote(note));});}finally{await writer.context().close();}
 await open(p,'journal.html');await ready(p,'journal');await waitText(p,'#journalCount',new RegExp('^'+count()+' records'));
 await measure('P05',3000,async()=>{const expected=count()+1;const r=await api.mo.from('ttr_reviews').insert({...payload,notes:'perf-live-'+randomUUID()});assert.ok(!r.error,r.error?.code);await waitText(p,'#journalCount',new RegExp('^'+expected+' records'));});
 await nav(p,'export');await measure('P06',5000,async()=>{const [d]=await Promise.all([p.waitForEvent('download'),p.locator('#xlsx').click()]);assert.ok(fs.statSync(await d.path()).size>0);await p.locator('#xlsx').waitFor({state:'visible'});await p.waitForFunction(()=>!document.querySelector('#xlsx').disabled);});
 await nav(p,'journal');await measure('P07',300,async i=>{await p.locator('#search').fill(i%2?'RBAC11F':'');await p.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));});
 }finally{await p.context().close();}
 console.log('FINAL VALIDATION SUMMARY '+JSON.stringify(results));
 assert.equal(results.length,11);assert.ok(results.every(r=>r.status==='PASS'),'RBAC-11F release gate failed');
}
