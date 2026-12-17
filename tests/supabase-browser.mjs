import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import {createRequire} from 'node:module';
import {execFileSync} from 'node:child_process';
import {randomBytes,randomUUID} from 'node:crypto';
import {createClient} from '@supabase/supabase-js';
import {chromium} from 'playwright';
const require=createRequire(import.meta.url),XLSX=require('xlsx');
const cfg=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
assert.equal(cfg.API_URL,'http://127.0.0.1:54321');
assert.equal(cfg.DB_URL,'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const containers=execFileSync('docker',['ps','--format','{{.Names}}'],{encoding:'utf8'}).trim().split('\n').filter(n=>n.startsWith('supabase_db_'));
assert.deepEqual(containers,['supabase_db_ttr-isolated-supabase']);
const sql=q=>execFileSync('docker',['exec','-i',containers[0],'psql','-X','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-At'],{input:q,encoding:'utf8'}).trim();
const lit=s=>"'"+String(s).replaceAll("'","''")+"'",json=q=>JSON.parse(sql(q));
const key=cfg.ANON_KEY||cfg.PUBLISHABLE_KEY,service=cfg.SERVICE_ROLE_KEY||cfg.SECRET_KEY;
assert.ok(key&&service);
const options={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const root=createClient(cfg.API_URL,service,options);
const accounts={},contexts=[],blocked=[],errors=[];
const dirs={rc:path.resolve(process.argv[3]),legacy:path.resolve(process.argv[4])};
const libs=new Map([
 ['https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2',path.join(path.dirname(require.resolve('@supabase/supabase-js')),'../umd/supabase.js')],
 ['https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js',path.join(path.dirname(require.resolve('d3')),'../dist/d3.min.js')],
 ['https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js',path.join(path.dirname(require.resolve('xlsx')),'dist/xlsx.full.min.js')],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js',require.resolve('pdfjs-dist/build/pdf.min.js')],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js',require.resolve('pdfjs-dist/build/pdf.worker.min.js')]
]);
for(const file of libs.values())assert.ok(fs.existsSync(file),'local dependency missing '+path.basename(file));
let browser,origin,passed=0,slot1,slot2;
const server=http.createServer((req,res)=>{try{
 const u=new URL(req.url,'http://localhost'),parts=u.pathname.split('/').filter(Boolean),variant=parts.shift(),file=parts.join('/')||'index.html';
 if(!dirs[variant]||! /^[a-zA-Z0-9_.-]+\.(js|html|css)$/.test(file))throw Error('invalid path');
 let body=fs.readFileSync(path.join(dirs[variant],file),'utf8');
 if(file==='app.js'){
  let n=0;body=body.replace(/supabase\.createClient\(\s*(['"])[^'"]+\1\s*,\s*(['"])[^'"]+\2\s*\)/g,()=>{n++;return 'supabase.createClient('+JSON.stringify(cfg.API_URL)+','+JSON.stringify(key)+')';});assert.equal(n,1);
 }
 // Static public snapshot is deliberately not used in this synthetic environment.
 if(file==='angle-report-snapshot.js')body='window.angleReportSnapshot=[];';
 res.writeHead(200,{'Content-Type':{js:'text/javascript',html:'text/html; charset=utf-8',css:'text/css'}[file.split('.').pop()],'Cache-Control':'no-store'});res.end(body);
}catch{res.writeHead(404);res.end('Not found');}});
const ok=async(id,fn)=>{const b=blocked.length,e=errors.length;await fn();assert.equal(blocked.length,b,'unexpected external request');assert.equal(errors.length,e,'uncaught browser error');passed++;console.log('PASS '+id);};
const visible=async(p,s,want=true)=>{await p.locator(s).waitFor({state:want?'visible':'hidden',timeout:15000});assert.equal(await p.locator(s).isVisible(),want,s);};
const waitText=async(p,s,re)=>p.waitForFunction(({s,re})=>new RegExp(re).test(document.querySelector(s)?.textContent||''),{s,re:re.source},{timeout:15000});
const ready=async(p,name)=>{await visible(p,'#'+name);};
const open=(p,file,variant='rc')=>p.goto(origin+'/'+variant+'/'+file,{waitUntil:'domcontentloaded'});
async function context(){
 const c=await browser.newContext({acceptDownloads:true,serviceWorkers:'block'});contexts.push(c);
 await c.route('**/*',async r=>{const u=r.request().url();if(u.startsWith(origin+'/')||u.startsWith(cfg.API_URL+'/'))return r.continue();if(libs.has(u))return r.fulfill({status:200,contentType:'application/javascript',headers:{'Access-Control-Allow-Origin':'*'},body:fs.readFileSync(libs.get(u))});if(u.startsWith('https://docs.google.com/spreadsheets/'))return r.fulfill({status:503,headers:{'Access-Control-Allow-Origin':'*'},body:'Synthetic external source disabled'});blocked.push(new URL(u).origin);return r.abort();});
 await c.routeWebSocket('**/*',ws=>{if(ws.url().startsWith('ws://127.0.0.1:54321/'))ws.connectToServer();else{blocked.push('unexpected websocket');ws.close();}});
 const p=await c.newPage();p.on('pageerror',e=>errors.push(e.message));p.on('dialog',d=>d.accept());return p;
}
async function login(p,name,file='journal.html',variant='rc'){
 await open(p,file,variant);await visible(p,'#login');await p.locator('#email').fill(accounts[name].email);await p.locator('#password').fill(accounts[name].password);await p.locator('#loginForm button').click();
 if(name==='none'){await visible(p,'#authRetry');await visible(p,'#app',false);return;}
 await waitText(p,'#identity',new RegExp(accounts[name].email.replace('.','\\.')));
}
const nav=async(p,name)=>{await p.locator('[data-nav-page="'+name+'"]').click();await ready(p,name);};
const rows=()=>json("select coalesce(jsonb_agg(to_jsonb(t) order by id),'[]') from public.ttr_reviews t where competition_id='chengdu-2026';");
const byNote=n=>rows().find(r=>r.notes===n);
const own=a=>rows().find(r=>r.created_by===accounts[a].id);
const snapshot=()=>JSON.stringify(rows());
const count=()=>rows().length;
const role=(a,r)=>sql("update public.profiles set role="+lit(r)+" where user_id="+lit(accounts[a].id)+";");
const fill=async(p,n)=>{const d=p.locator('details').filter({has:p.locator('#notes')});if(!await d.locator('#notes').isVisible())await d.locator('summary').click();await p.locator('#notes').fill(n);};
async function create(p,n,expect=true){
 await p.locator('#day').selectOption('2026-12-01');await p.locator('#table').selectOption('1');await p.locator('#match').selectOption(String(slot1));
 await p.locator('#types button[data-id="1"]').click();await p.locator('#challenger').selectOption('1');await p.locator('#caller').selectOption('U');await p.locator('#decision').selectOption('12');await p.locator('#outcome').selectOption('unsuccessful');await fill(p,n);
 await p.locator('#saveReview').click();await waitText(p,'#status',expect?/Review saved/:/Not confirmed|row.level security|permission|denied|failed/i);
}
async function pdf(){
 const texts=[[200,130,'TABLE 1'],[360,130,'TABLE 2'],[40,225,'14:00'],[98,225,'Not before'],[155,195,'G1 AAA / BBB'],[155,225,'Synthetic Official U AAA'],[155,248,'Synthetic Official C CCC'],[315,195,'G1 AAA / BBB'],[315,225,'Synthetic Official U AAA'],[315,248,'Synthetic Official C CCC'],[50,550,'1 DECEMBER 2026']];
 const stream=texts.map(([x,y,t])=>'BT /F1 9 Tf 1 0 0 1 '+x+' '+(595.2-y)+' Tm ('+t+') Tj ET').join('\n');
 const objects=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 841.68 595.2] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>','<< /Length '+Buffer.byteLength(stream)+' >>\nstream\n'+stream+'\nendstream'];
 let p='%PDF-1.4\n',offsets=[0];objects.forEach((o,i)=>{offsets.push(Buffer.byteLength(p));p+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});const xref=Buffer.byteLength(p);p+='xref\n0 '+offsets.length+'\n0000000000 65535 f \n'+offsets.slice(1).map(n=>String(n).padStart(10,'0')+' 00000 n \n').join('')+'trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n';return Buffer.from(p);
}
try{
 // Reuse six real accounts after D01-D18; reset synthetic passwords only.
 for(const [name,email] of Object.entries({owner:'admin@example.test',admin:'admin2@example.test',mo:'match-official@example.test',mo2:'match-official2@example.test',observer:'observer@example.test',none:'no-profile@example.test'})){
  const id=sql('select id from auth.users where email='+lit(email)+';');assert.match(id,/^[0-9a-f-]{36}$/i);const password=randomBytes(24).toString('hex')+'Aa1!';
  assert.ok(!(await root.auth.admin.updateUserById(id,{password})).error);accounts[name]={id,email,password};
 }
 // Client expects literal competition ID; create an additional synthetic competition instead of altering application code.
 sql("begin; insert into public.competitions values ('chengdu-2026','Synthetic Browser Cup','2026-12-01','2026-12-02','UTC','synthetic'); insert into public.competition_entries select 'chengdu-2026',player_id,team_code from public.competition_entries where competition_id='synthetic-cup'; insert into public.team_matches(competition_id,match_date,session_number,scheduled_time,table_number,stage,team_a,team_b,umpire_id,assistant_umpire_id,time_qualifier) values ('chengdu-2026','2026-12-01',1,'14:00',1,'G1','AAA','BBB',1,2,'NB'),('chengdu-2026','2026-12-01',1,'14:00',2,'G1','AAA','BBB',2,1,'NB'); commit;");
 // The migrated API tests already reference match 1; do not move existing matches if composite FK forbids it.
 // Browser-specific rows are inserted via real JWT, using the synthetic competition and matching scheduled slots.
 const api={};for(const name of ['owner','admin','mo','mo2','observer']){const c=createClient(cfg.API_URL,key,options);assert.ok(!(await c.auth.signInWithPassword({email:accounts[name].email,password:accounts[name].password})).error);api[name]=c;}
 slot1=Number(sql("select id from public.team_matches where competition_id='chengdu-2026' and table_number=1;"));slot2=Number(sql("select id from public.team_matches where competition_id='chengdu-2026' and table_number=2;"));
 const payload={competition_id:'chengdu-2026',match_id:slot1,umpire_id:1,assistant_umpire_id:2,challenger_id:1,subject_player_id:1,challenge_type_id:1,decision_id:12,challenge_target:'official',calling_official:'U',outcome:'unsuccessful'};
 for(const name of ['owner','admin','mo','mo2']){const r=await api[name].from('ttr_reviews').insert({...payload,notes:'browser-seed-'+name});assert.ok(!r.error,'browser seed '+(r.error?.code||''));}
 await new Promise(r=>server.listen(0,'127.0.0.1',r));origin='http://127.0.0.1:'+server.address().port;browser=await chromium.launch({headless:true});
 await ok('E01 anonymous and no profile',async()=>{const p=await context();for(const f of ['index','journal','dashboard','statistics','export','login-log']){await open(p,f+'.html');await visible(p,'#login');await visible(p,'#app',false);}await login(p,'none');});
 await ok('E02 navigation and row ownership all five roles',async()=>{for(const a of ['owner','admin','mo','mo2','observer']){const p=await context();await login(p,a);await ready(p,'journal');await waitText(p,'#journalCount',new RegExp('^'+count()+' records'));await visible(p,'[data-nav-page="entry"]',a!=='observer');await visible(p,'#loginLogTab',a==='owner');for(const r of rows()){assert.equal(await p.locator('[data-edit="'+r.id+'"]').count(),Number(a==='owner'||a==='admin'||(['mo','mo2'].includes(a)&&r.created_by===accounts[a].id)));}await nav(p,'dashboard');await nav(p,'statistics');await nav(p,'export');}});
 await ok('E03 actual create and own edit',async()=>{const p=await context();await login(p,'mo','index.html');await ready(p,'entry');await create(p,'browser-created');const r=byNote('browser-created');assert.equal(r.created_by,accounts.mo.id);await open(p,'index.html?edit='+r.id);await ready(p,'entry');await waitText(p,'#saveReview',/Update review/);await fill(p,'browser-edited');await p.locator('#saveReview').click();await waitText(p,'#status',/Review saved/);assert.equal(byNote('browser-edited').id,r.id);});
 await ok('E04 direct unauthorized entry/edit',async()=>{const p=await context();await login(p,'observer','index.html');await ready(p,'journal');await visible(p,'#accessNotice');const before=snapshot();await open(p,'index.html?edit='+own('mo').id);await ready(p,'journal');assert.equal(snapshot(),before);const m=await context();await login(m,'mo');await open(m,'index.html?edit='+own('mo2').id);await ready(m,'journal');await visible(m,'#accessNotice');assert.equal(snapshot(),before);});
 await ok('E05 owner log and nonowner denial',async()=>{const p=await context();await login(p,'owner','login-log.html');await ready(p,'loginLog');assert.ok(await p.locator('#loginLogBody tr').count()>0);const n=await context();await login(n,'admin','login-log.html');await ready(n,'entry');await visible(n,'#accessNotice');});
 await ok('E06 CSV JSON XLSX exports all roles',async()=>{for(const a of ['owner','mo','observer']){const p=await context();await login(p,a,'export.html');await ready(p,'export');for(const ext of ['csv','json','xlsx']){const [d]=await Promise.all([p.waitForEvent('download'),p.locator('#'+ext).click()]);assert.ok(d.suggestedFilename().endsWith('.'+ext));const data=fs.readFileSync(await d.path());if(ext==='json')assert.equal(JSON.parse(data).reviews.length,count());else if(ext==='xlsx')assert.equal(XLSX.utils.sheet_to_json(XLSX.read(data,{type:'buffer'}).Sheets['Raw TTR Data']).length,count());else assert.ok(data.toString().includes('created_by')&&data.toString().includes(accounts.mo.id));}}});
 await ok('E07 manual schedule update',async()=>{const p=await context();await login(p,'admin','index.html');await ready(p,'entry');await p.locator('#match').selectOption(String(slot1));await p.locator('#scheduleEdit summary').click();await p.locator('#umpire').selectOption('3');await p.locator('#assistant').selectOption('1');await p.locator('#saveMatch').click();await waitText(p,'#status',/Schedule updated/);assert.equal(sql('select umpire_id from public.team_matches where id='+slot1+';'),'3');});
 await ok('E08 real PDF import preview/apply',async()=>{const p=await context();await login(p,'owner','index.html');await ready(p,'entry');await p.locator('#scheduleEdit summary').click();await p.locator('#pdfFile').setInputFiles({name:'synthetic.pdf',mimeType:'application/pdf',buffer:await pdf()});await waitText(p,'#pdfMessage',/2 matches found/);assert.equal(await p.locator('#pdfPreview tbody tr').count(),2);await p.locator('#pdfApply').click();await waitText(p,'#pdfMessage',/slots saved successfully/);assert.equal(sql('select assistant_umpire_id from public.team_matches where id='+slot2+';'),'3');});
 await ok('E09 active role transition',async()=>{const p=await context();await login(p,'mo');await ready(p,'journal');role('mo','observer');await p.locator('#reloadJournal').click();await waitText(p,'#identity',/Observer/);await visible(p,'[data-nav-page="entry"]',false);assert.equal(await p.locator('[data-edit]').count(),0);role('mo','match_official');await p.locator('#reloadJournal').click();await waitText(p,'#identity',/Match Official/);await visible(p,'[data-nav-page="entry"]');});
 await ok('E10 missing profile and session isolation',async()=>{const p=await context();await login(p,'mo');await ready(p,'journal');sql('delete from public.profiles where user_id='+lit(accounts.mo.id)+';');await p.locator('#reloadJournal').click();await visible(p,'#authRetry');await visible(p,'#app',false);sql("insert into public.profiles values ("+lit(accounts.mo.id)+",'match_official');");const q=await context();await login(q,'owner','login-log.html');await ready(q,'loginLog');await q.locator('#logout').click();await visible(q,'#login');await q.locator('#email').fill(accounts.observer.email);await q.locator('#password').fill(accounts.observer.password);await q.locator('#loginForm button').click();await ready(q,'journal');await visible(q,'#loginLogTab',false);assert.equal(await q.evaluate(id=>Object.keys(sessionStorage).filter(k=>k.startsWith('ttr-data-cache-v1:')&&k.includes(id)).length,accounts.owner.id),0);});
 await ok('E11 actual cross-user realtime',async()=>{const p=await context();await login(p,'observer');await ready(p,'journal');await waitText(p,'#status',/Connected/);let warm=false;for(let i=0;i<6;i++){const id=randomUUID();assert.ok(!(await api.mo.from('ttr_reviews').insert({...payload,id,notes:'warmup-'+i})).error);try{await waitText(p,'#journalCount',new RegExp('^'+count()+' records'));warm=true;break;}catch{}}assert.ok(warm,'Realtime readiness');const expected=count()+1;const w=await context();await login(w,'mo','index.html');await ready(w,'entry');await create(w,'realtime-independent');await waitText(p,'#journalCount',new RegExp('^'+expected+' records'));assert.ok(byNote('realtime-independent'));});
 await ok('E12 legacy permitted and forbidden operations',async()=>{const p=await context();await login(p,'mo','index.html','legacy');await ready(p,'entry');await create(p,'legacy-allowed');assert.equal(byNote('legacy-allowed').created_by,accounts.mo.id);const q=await context();await login(q,'observer','index.html','legacy');await ready(q,'entry');const before=snapshot();await create(q,'legacy-denied',false);assert.equal(snapshot(),before);});
 assert.equal(passed,12);console.log('REAL BROWSER INTEGRATION PASS 12/12');
}finally{for(const c of contexts)await c.close();if(browser)await browser.close();server.close();}
