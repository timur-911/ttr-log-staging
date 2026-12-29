'use strict';
// RBAC-09: real Chromium against an exact local checkout, never Production.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict'),XLSX=require('xlsx');
const root=path.resolve(__dirname,'..');
const libs=new Map([
 ['https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js',path.join(path.dirname(require.resolve('d3')),'../dist/d3.min.js')],
 ['https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js',path.join(path.dirname(require.resolve('xlsx')),'dist/xlsx.full.min.js')],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js',require.resolve('pdfjs-dist/build/pdf.min.js')],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js',require.resolve('pdfjs-dist/build/pdf.worker.min.js')]
]);
const server=http.createServer((req,res)=>{let p;try{p=path.resolve(root,'.'+decodeURIComponent(new URL(req.url,'http://localhost').pathname));if(p===root)p=path.join(root,'index.html');if(!p.startsWith(root+path.sep))throw Error('outside root');const ext=path.extname(p);if(!['.js','.html','.css'].includes(ext))throw Error('unexpected extension');res.writeHead(200,{'Content-Type':{'.js':'text/javascript','.html':'text/html; charset=utf-8','.css':'text/css'}[ext],'Cache-Control':'no-store'});res.end(fs.readFileSync(p));}catch{res.writeHead(404);res.end('Not found');}});
const accounts={owner:'admin@example.test',admin:'admin2@example.test',mo:'match-official@example.test',mo2:'match-official2@example.test',observer:'observer@example.test'};
const role={owner:'Administrator',admin:'Administrator',mo:'Match Official',mo2:'Match Official',observer:'Observer'};
let origin,browser,passes=0,failures=0;
const output=process.env.BROWSER_RESULTS||path.join(root,'browser-results');fs.mkdirSync(output,{recursive:true});
const report=[];
const visible=async(p,s,want=true)=>{await p.locator(s).waitFor({state:want?'visible':'hidden',timeout:12000});assert.equal(await p.locator(s).isVisible(),want,s);};
const waitText=async(p,s,pattern)=>{await p.waitForFunction(({s,pattern})=>new RegExp(pattern).test(document.querySelector(s)?.textContent||''),{s,pattern:pattern.source},{timeout:12000});};
const ready=async(p,name)=>{await p.waitForURL(new RegExp('/'+({entry:'index',loginLog:'login-log'}[name]||name)+'\\.html(?:\\?|$)'));await visible(p,'#'+name);};
const open=async(p,file)=>p.goto(origin+'/'+file,{waitUntil:'domcontentloaded'});
const login=async(p,who,file='journal.html')=>{await open(p,file);await visible(p,'#login');await p.locator('#email').fill(accounts[who]);await p.locator('#password').fill('synthetic-demo');await p.locator('#loginForm button').click();await waitText(p,'#identity',new RegExp(role[who]));};
const rows=p=>p.evaluate(async()=>{const r=await window.stagingDB.from('ttr_reviews').select();if(r.error)throw Error(r.error.message);return r.data;});
const db=p=>p.evaluate(async()=>{const r=await window.stagingDB.from('team_matches').select();if(r.error)throw Error(r.error.message);return r.data;});
const byAuthor=(rs,a)=>rs.find(x=>x.created_by===a);
const link=(p,n)=>p.locator('[data-nav-page="'+n+'"]');
const nav=async(p,n)=>{await link(p,n).click();await ready(p,n);};
const idButton=(p,k,id)=>p.locator('button[data-'+k+'="'+id+'"]');
const unchanged=async(p,before)=>assert.deepEqual(await rows(p),before);
async function scenario(id,title,fn){
 const ctx=await browser.newContext({acceptDownloads:true});const blocked=[],errors=[];
 await ctx.route('**/*',async route=>{const url=route.request().url();if(url.startsWith(origin+'/'))return route.continue();if(libs.has(url))return route.fulfill({status:200,contentType:'application/javascript',headers:{'Access-Control-Allow-Origin':'*'},body:fs.readFileSync(libs.get(url))});blocked.push(url);return route.abort('blockedbyclient');});
 const p=await ctx.newPage();p.on('pageerror',e=>errors.push(e.message));p.on('dialog',d=>d.accept());
 try{await fn(p,ctx);assert.deepEqual(blocked,[],'unexpected external requests');assert.deepEqual(errors,[],'uncaught browser errors');passes++;console.log('PASS '+id+' '+title);report.push({id,title,status:'PASS'});}
 catch(e){failures++;console.error('FAIL '+id+' '+title+': '+e.stack);const status=await p.locator('#status').textContent().catch(()=>null);console.error('Application status: '+status);report.push({id,title,status:'FAIL',error:String(e),url:p.url(),statusText:status,blocked,errors});await p.screenshot({path:path.join(output,id+'.png'),fullPage:true}).catch(()=>{});await fs.promises.writeFile(path.join(output,id+'.html'),await p.content().catch(()=>''));}
 finally{await ctx.close();}
}
async function selectFirstMatch(p){const id=await p.locator('#match option').evaluateAll(xs=>xs.find(x=>x.value)?.value);assert.ok(id,'scheduled match option');await p.locator('#match').selectOption(id);}
async function fillNotes(p,notes){await p.locator('#notes').fill(notes);}
async function create(p,notes){
 await selectFirstMatch(p);
 await p.locator('#types button[data-id="1"]').click();
 const option=await p.locator('#challenger option').evaluateAll(xs=>xs.find(x=>x.value)?.value);assert.ok(option,'eligible challenger');
 await p.locator('#challenger').selectOption(option);
 await p.locator('#caller').selectOption('U');
 await p.locator('#decision').selectOption('11');
 await p.locator('#outcome').selectOption('unsuccessful');
 await fillNotes(p,notes);
 await p.locator('#saveReview').click();await waitText(p,'#status',/Review saved/);
}
async function editNote(p,id,note){await open(p,'index.html?edit='+id);await ready(p,'entry');await waitText(p,'#saveReview',/Update review/);await fillNotes(p,note);await p.locator('#saveReview').click();await waitText(p,'#status',/Review saved/);}
function schedulePdf(){
 // Minimal text-layer PDF: existing synthetic 1 Dec, 14:00 T1/T2 slots, same teams, changed officials.
 const texts=[[200,130,'TABLE 1'],[360,130,'TABLE 2'],[40,225,'14:00'],[98,225,'Not before'],[155,195,'G1 AAA / BBB'],[155,225,'Demo Official 3 ZZZ'],[155,248,'Demo Official 4 ZZZ'],[315,195,'G1 CCC / DDD'],[315,225,'Demo Official 4 ZZZ'],[315,248,'Demo Official 5 ZZZ'],[50,550,'1 DECEMBER 2026']];
 const stream=texts.map(([x,y,t])=>'BT /F1 9 Tf 1 0 0 1 '+x+' '+(595.2-y)+' Tm ('+t+') Tj ET').join('\n');
 const objects=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 841.68 595.2] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>','<< /Length '+Buffer.byteLength(stream)+' >>\nstream\n'+stream+'\nendstream'];
 let pdf='%PDF-1.4\n',offsets=[0];objects.forEach((o,i)=>{offsets.push(Buffer.byteLength(pdf));pdf+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});const xref=Buffer.byteLength(pdf);pdf+='xref\n0 '+offsets.length+'\n0000000000 65535 f \n'+offsets.slice(1).map(n=>String(n).padStart(10,'0')+' 00000 n \n').join('')+'trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n';return Buffer.from(pdf);
}
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));origin='http://127.0.0.1:'+server.address().port;
 browser=await chromium.launch({headless:true});console.log('Chromium '+browser.version());
 await scenario('B01','Anonymous access all seven routes',async p=>{for(const file of ['schedule','index','journal','dashboard','statistics','export','login-log']){await open(p,file+'.html');await visible(p,'#login');await visible(p,'#app',false);}});
 for(const who of Object.keys(accounts))await scenario('B02-'+who,'Role navigation and journal actions: '+who,async p=>{
  await login(p,who);await ready(p,'journal');const rs=await rows(p);assert.equal(rs.length,32);assert.equal(await p.locator('#journalTable tbody tr').count(),32);
  await visible(p,'[data-nav-page="entry"]',who!=='observer');await visible(p,'#loginLogTab',who==='owner');
  for(const r of rs){assert.equal(await idButton(p,'edit',r.id).count(),Number(who==='owner'||who==='admin'||(['mo','mo2'].includes(who)&&r.created_by==='demo-match-official'+(who==='mo2'?'2':''))));assert.equal(await idButton(p,'delete',r.id).count(),Number(who==='owner'||who==='admin'));}
  await nav(p,'dashboard');await nav(p,'statistics');await nav(p,'export');await nav(p,'journal');
 });
 await scenario('B03','Observer direct Entry and direct edit redirects',async p=>{await login(p,'observer','index.html');await ready(p,'journal');await visible(p,'#accessNotice');const rs=await rows(p);await open(p,'index.html?edit='+rs[0].id);await ready(p,'journal');await visible(p,'#accessNotice');await unchanged(p,rs);});
 await scenario('B04','Match Official own edit, foreign URL denied',async p=>{await login(p,'mo');await ready(p,'journal');const rs=await rows(p),own=byAuthor(rs,'demo-match-official'),foreign=byAuthor(rs,'demo-match-official2');await idButton(p,'edit',own.id).click();await ready(p,'entry');await waitText(p,'#saveReview',/Update review/);await visible(p,'#scheduleEdit',false);await open(p,'index.html?edit='+foreign.id);await ready(p,'journal');await visible(p,'#accessNotice');await unchanged(p,rs);await open(p,'index.html?edit=missing-record');await ready(p,'journal');await visible(p,'#accessNotice');});
 for(const who of ['owner','admin','mo','mo2'])await scenario('B05-'+who,'Create review via actual Entry form: '+who,async p=>{await login(p,who,'index.html');await ready(p,'entry');const before=await rows(p);await create(p,'browser-'+who);const after=await rows(p);assert.equal(after.length,before.length+1);const r=after.find(x=>x.notes==='browser-'+who);assert.equal(r.created_by,'demo-'+({owner:'admin',admin:'admin2',mo:'match-official',mo2:'match-official2'}[who]));assert.equal(r.updated_by,r.created_by);});
 await scenario('B06','Match Official edits own existing review via form',async p=>{await login(p,'mo');await ready(p,'journal');const rs=await rows(p),own=rs.find(r=>r.created_by==='demo-match-official'&&r.challenge_type_id===1);await editNote(p,own.id,'browser-own-edit');const after=await rows(p),r=after.find(r=>r.id===own.id);assert.equal(r.notes,'browser-own-edit');assert.equal(r.created_by,own.created_by);assert.equal(r.created_at,own.created_at);assert.equal(after.length,rs.length);});
 await scenario('B07','Non-owner Administrator edits foreign and deletes through Journal',async p=>{await login(p,'admin');await ready(p,'journal');const rs=await rows(p),r=rs.find(r=>r.created_by==='demo-match-official'&&r.challenge_type_id===1);await editNote(p,r.id,'browser-admin-edit');assert.equal((await rows(p)).find(x=>x.id===r.id).notes,'browser-admin-edit');await open(p,'journal.html');await ready(p,'journal');await idButton(p,'delete',r.id).click();await waitText(p,'#status',/Review deleted/);assert.equal((await rows(p)).length,31);assert.ok(!(await rows(p)).some(x=>x.id===r.id));});
 await scenario('B08','Owner Login Log renders and deduplicates sessions',async p=>{await login(p,'owner');await ready(p,'journal');await nav(p,'loginLog');assert.ok(await p.locator('#loginLogBody tr').count()>=1);const n=await p.locator('#loginLogBody tr').count();await p.reload();await ready(p,'loginLog');assert.equal(await p.locator('#loginLogBody tr').count(),n);});
 for(const who of ['admin','mo','mo2','observer'])await scenario('B09-'+who,'Direct Login Log denied: '+who,async p=>{await login(p,who,'login-log.html');await ready(p,who==='observer'?'journal':'entry');await visible(p,'#accessNotice');await visible(p,'#loginLogTab',false);});
 for(const who of ['owner','mo','observer'])await scenario('B10-'+who,'CSV, JSON and XLSX downloads: '+who,async p=>{await login(p,who,'export.html');await ready(p,'export');for(const kind of ['csv','json','xlsx']){const [download]=await Promise.all([p.waitForEvent('download'),p.locator('#'+kind).click()]);assert.ok(download.suggestedFilename().endsWith('.'+kind));const data=fs.readFileSync(await download.path());if(kind==='json')assert.equal(JSON.parse(data.toString()).reviews.length,32);else if(kind==='csv')assert.ok(data.toString().includes('created_by')&&data.toString().includes('demo-match-official'));else{const wb=XLSX.read(data,{type:'buffer'});assert.equal(XLSX.utils.sheet_to_json(wb.Sheets['Raw TTR Data']).length,32);}}});
 await scenario('B11','Administrator manual schedule update',async p=>{await login(p,'admin','index.html');await ready(p,'entry');await visible(p,'#scheduleEdit');await selectFirstMatch(p);await p.locator('#scheduleEdit summary').click();await p.locator('#umpire').selectOption('5');await p.locator('#assistant').selectOption('6');const id=Number(await p.locator('#match').inputValue());await p.locator('#saveMatch').click();await waitText(p,'#status',/Schedule updated/);const m=(await db(p)).find(x=>x.id===id);assert.equal(m.umpire_id,5);assert.equal(m.assistant_umpire_id,6);});
 await scenario('B12','Administrator actual PDF preview and apply',async p=>{await login(p,'owner','tournament.html');await ready(p,'tournament');await p.locator('#ovImport').click();await p.locator('#pdfFile').setInputFiles({name:'synthetic-schedule.pdf',mimeType:'application/pdf',buffer:schedulePdf()});await waitText(p,'#pdfMessage',/2 matches found/);assert.equal(await p.locator('#pdfPreview tbody tr').count(),2);await p.locator('#pdfApply').click();await waitText(p,'#pdfMessage',/2 slots saved successfully/);const ms=await db(p);assert.equal(ms.find(x=>x.id===1).umpire_id,3);assert.equal(ms.find(x=>x.id===2).assistant_umpire_id,5);});
 await scenario('B13','Role downgrade and promotion with real page refresh',async p=>{await login(p,'mo');await ready(p,'journal');await p.evaluate(()=>TTRStaging.setRole('demo-match-official','observer'));await p.locator('#reloadJournal').click();await waitText(p,'#identity',/Observer/);await ready(p,'journal');await visible(p,'[data-nav-page="entry"]',false);assert.equal(await p.locator('[data-edit]').count(),0);await p.evaluate(()=>TTRStaging.setRole('demo-match-official','match_official'));await p.locator('#reloadJournal').click();await waitText(p,'#identity',/Match Official/);await ready(p,'journal');await visible(p,'[data-nav-page="entry"]');assert.equal(await p.locator('[data-edit]').count(),6);});
 await scenario('B14','Missing profile fails closed after refresh',async p=>{await login(p,'mo');await ready(p,'journal');await p.evaluate(()=>TTRStaging.removeProfile('demo-match-official'));await p.locator('#reloadJournal').click();await visible(p,'#authRetry');await visible(p,'#app',false);assert.equal(await p.evaluate(()=>Object.keys(sessionStorage).filter(k=>k.startsWith('ttr-data-cache-v1:')).length),0);});
 await scenario('B15','Owner entitlement independent of role and revoked without profile',async p=>{await login(p,'owner');await ready(p,'journal');await p.evaluate(()=>TTRStaging.setRole('demo-admin','observer'));await p.locator('#reloadJournal').click();await waitText(p,'#identity',/Observer/);await ready(p,'journal');await nav(p,'loginLog');await p.evaluate(()=>TTRStaging.removeProfile('demo-admin'));await p.locator('#loginLogRefresh').click();await visible(p,'#authRetry');await visible(p,'#app',false);assert.equal(await p.locator('#loginLogBody tr').count(),0);});
 await scenario('B16','Signout then different account clears old workspace/cache',async p=>{await login(p,'owner');await ready(p,'journal');await nav(p,'loginLog');await p.locator('#logout').click();await visible(p,'#login');await visible(p,'#app',false);assert.equal(await p.locator('#loginLogBody tr').count(),0);await p.locator('#email').fill(accounts.observer);await p.locator('#password').fill('synthetic-demo');await p.locator('#loginForm button').click();await ready(p,'journal');await waitText(p,'#identity',/Observer/);await visible(p,'#loginLogTab',false);assert.equal(await p.locator('[data-edit]').count(),0);assert.equal(await p.evaluate(()=>Object.keys(sessionStorage).filter(k=>k.startsWith('ttr-data-cache-v1:')&&k.includes('demo-admin')).length),0);});
 await scenario('B17','Direct mock API bypass and denied state unchanged in browser',async p=>{await login(p,'observer');await ready(p,'journal');const before=await rows(p);const r=await p.evaluate(async()=>{const db=window.stagingDB,a=(await db.from('ttr_reviews').select()).data[0];return [await db.from('ttr_reviews').insert({...a,id:'bypass'}),await db.from('ttr_reviews').update({notes:'bypass'}).eq('id',a.id).select(),await db.from('ttr_reviews').delete().eq('id',a.id).select(),await db.from('profiles').update({role:'admin'}).select(),await db.rpc('ttr_can_view_login_log')];});assert.equal(r[0].error.code,'42501');assert.deepEqual(r[1].data,[]);assert.deepEqual(r[2].data,[]);assert.equal(r[3].error.code,'42501');assert.equal(r[4].data,false);await unchanged(p,before);});
 for(const who of ['mo','observer'])await scenario('S01-'+who,'Schedule page: published crews only, no publishing: '+who,async p=>{
  await login(p,who);await ready(p,'journal');await nav(p,'schedule');
  assert.deepEqual(await p.locator('#schTournament option').allTextContents(),['Demo Team Cup 2026']);await visible(p,'#schAdmin',false);
  assert.deepEqual(await p.locator('#schGrid thead th').allTextContents(),['Time','Table 1','Table 2','Table 3','Table 4','Call area']);
  assert.deepEqual(await p.locator('#schGrid .sch-time').allTextContents(),['10:00','14:00','18:30']);
  const first=p.locator('#schGrid tbody tr').first().locator('td').first();assert.equal(await first.locator('.sch-match').textContent(),'AAA-BBB');assert.deepEqual(await first.locator('.sch-role').allTextContents(),['U','AU','R']);
  await p.locator('#schDays button').nth(2).click();assert.equal(await p.locator('#schDays .active').getAttribute('data-day'),'2026-12-03');assert.deepEqual(await p.locator('#schGrid tbody tr').last().locator('.sch-match').allTextContents(),Array(4).fill('Teams to be confirmed'));assert.equal(await p.locator('#schGrid tbody tr').last().locator('.sch-role').first().textContent(),'U');
  const r=await p.evaluate(async()=>{const api=window.stagingDB.schema('csdm_api');return [(await api.rpc('schedule',{competition:'demo-open'})).data.code,(await api.rpc('publish_schedule',{competition:'demo-open',published:true})).data.code];});assert.deepEqual(r,['NOT_FOUND','V12_AUTH_DENIED']);
 });
 await scenario('S05','Match official enters teams, admin corrects, stale entry refused, observer cannot',async p=>{
  const slot=n=>p.locator('#schGrid tbody tr').last().locator('td').nth(n),openDay=async()=>{await ready(p,'schedule');await p.locator('#schDays button').nth(2).click();};
  const put=async(n,a,b)=>{await slot(n).locator('.sch-enter').click();await slot(n).locator('input').nth(0).fill(a);await slot(n).locator('input').nth(1).fill(b);await slot(n).locator('.primary').click();};
  await login(p,'mo','schedule.html');await openDay();await put(0,'jpn','JPN');await waitText(p,'#status',/two different team codes/);assert.equal(await slot(0).locator('input').first().inputValue(),'jpn','typed text kept');
  await slot(0).locator('input').nth(1).fill('kor');await slot(0).locator('.primary').click();await waitText(p,'#schGrid tbody tr:last-child td .sch-match',/^JPN-KOR$/);assert.match(await slot(0).locator('.sch-by').textContent(),/^Entered by DEMO Match Official, /);assert.equal(await p.locator('#schDays .active').getAttribute('data-day'),'2026-12-03');
  await slot(1).locator('.sch-enter').click();await slot(1).getByText('Cancel').click();assert.equal(await slot(1).locator('.sch-match').textContent(),'Teams to be confirmed');
  await p.locator('#logout').click();await visible(p,'#login');await login(p,'admin','schedule.html');await openDay();await slot(0).locator('.sch-enter').click();
  await p.evaluate(()=>window.stagingDB.schema('csdm_api').rpc('enter_match',{competition:'demo-cup',duty:'2026-12-03-18:30-1',tie:'CHN-IND',seen:'JPN-KOR'}));
  await slot(0).locator('input').nth(0).fill('AAA');await slot(0).locator('.primary').click();await waitText(p,'#status',/just been changed to CHN-IND/);assert.equal(await slot(0).locator('.sch-match').textContent(),'CHN-IND');
  await slot(0).locator('.sch-enter').click();await slot(0).getByText('Remove').click();await waitText(p,'#schGrid tbody tr:last-child td .sch-match',/to be confirmed/);await put(0,'CHN','JPN');await waitText(p,'#schGrid tbody tr:last-child td .sch-match',/^CHN-JPN$/);
  await p.locator('#logout').click();await visible(p,'#login');await login(p,'observer','schedule.html');await openDay();assert.equal(await slot(0).locator('.sch-match').textContent(),'CHN-JPN');assert.equal(await p.locator('.sch-enter').count(),0);
  assert.equal(await p.evaluate(async()=>(await window.stagingDB.schema('csdm_api').rpc('enter_match',{competition:'demo-cup',duty:'2026-12-03-18:30-1',tie:'AAA-BBB',seen:'CHN-JPN'})).data.code),'V12_AUTH_DENIED');
 });
 await scenario('S02','Administrator publishes and withdraws a schedule',async p=>{
  await login(p,'admin','schedule.html');await ready(p,'schedule');await p.locator('#schTournament').selectOption('demo-open');await waitText(p,'#schState',/^Not published/);
  await p.locator('#schPublish').click();await waitText(p,'#schState',/^Published/);assert.equal(await p.locator('#schTournament').inputValue(),'demo-open');
  await p.locator('#logout').click();await visible(p,'#login');await login(p,'observer','schedule.html');await ready(p,'schedule');assert.equal(await p.locator('#schTournament option').count(),2);
  await p.locator('#logout').click();await visible(p,'#login');await login(p,'admin','schedule.html');await ready(p,'schedule');for(const id of ['demo-cup','demo-open']){await p.locator('#schTournament').selectOption(id);await waitText(p,'#schMeta',id==='demo-cup'?/Shanghai/:/Kolkata/);await p.locator('#schPublish').click();await waitText(p,'#schState',/^Not published/);}
  await p.locator('#logout').click();await visible(p,'#login');await login(p,'observer','schedule.html');await ready(p,'schedule');await visible(p,'#schEmpty');await visible(p,'#schGridWrap',false);assert.match(await p.locator('#schEmpty').textContent(),/No schedule has been published/);
 });
 await scenario('S03','Schedule page before the database update, and on a failure',async p=>{
  await login(p,'mo');await ready(p,'journal');await p.addInitScript(()=>{let real;Object.defineProperty(window,'stagingDB',{configurable:true,get:()=>real,set:v=>{real={...v,schema:()=>({rpc:async()=>({data:null,error:{code:window.scheduleCode||'PGRST106',message:'synthetic failure'}})})};}});});
  await open(p,'schedule.html');await ready(p,'schedule');await visible(p,'#schEmpty');assert.match(await p.locator('#schEmpty').textContent(),/not available/);
  await p.addInitScript(()=>{window.scheduleCode='XX000';});await open(p,'schedule.html');await waitText(p,'#status',/synthetic failure/);
 });
 await scenario('S04','Schedule on a phone: no sideways scrolling',async p=>{await p.setViewportSize({width:390,height:844});await login(p,'mo','schedule.html');await ready(p,'schedule');assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'page wider than the screen');assert.equal(await p.locator('#schGrid td').first().evaluate(e=>getComputedStyle(e).display),'block');});
 console.log('BROWSER SUMMARY '+passes+' PASS / '+failures+' FAIL');fs.writeFileSync(path.join(output,'report.json'),JSON.stringify({passes,failures,report},null,2));if(failures)process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(async()=>{if(browser)await browser.close();server.close();});
