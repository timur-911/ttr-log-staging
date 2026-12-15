'use strict';
// Paired local Chromium benchmark; no Production or external network.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');
const roots={RC10:path.resolve(process.env.RC10_ROOT),RC11:path.resolve(__dirname,'..')};
const libs=new Map([['https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js',path.join(path.dirname(require.resolve('d3')),'../dist/d3.min.js')]]);
const servers=[];
const pages=['entry','journal','dashboard','statistics','export','loginLog','journal','dashboard','statistics','dashboard'];
const filenames={entry:'index.html',journal:'journal.html',dashboard:'dashboard.html',statistics:'statistics.html',export:'export.html',loginLog:'login-log.html'};
const warm=new Set([1,6,7,8,9]);
const limits={nav:400,ready:500,paint:650};
const results=[];
const median=a=>{const s=[...a].sort((a,b)=>a-b),m=Math.floor(s.length/2);return s.length%2?s[m]:(s[m-1]+s[m])/2;};
const percentile=(a,p)=>[...a].sort((a,b)=>a-b)[Math.ceil(a.length*p)-1];
async function serve(root){const server=http.createServer((req,res)=>{try{let p=path.resolve(root,'.'+decodeURIComponent(new URL(req.url,'http://localhost').pathname));if(p===root)p=path.join(root,'index.html');assert.ok(p.startsWith(root+path.sep));const ext=path.extname(p);assert.ok(['.js','.html','.css'].includes(ext));res.writeHead(200,{'Content-Type':{'.js':'text/javascript','.html':'text/html; charset=utf-8','.css':'text/css'}[ext],'Cache-Control':'no-store'});res.end(fs.readFileSync(p));}catch{res.writeHead(404);res.end('Not found');}});servers.push(server);await new Promise(r=>server.listen(0,'127.0.0.1',r));return 'http://127.0.0.1:'+server.address().port;}
async function route(ctx,origin,blocked){await ctx.route('**/*',async r=>{const u=r.request().url();if(u.startsWith(origin+'/'))return r.continue();if(libs.has(u))return r.fulfill({status:200,contentType:'application/javascript',headers:{'Access-Control-Allow-Origin':'*'},body:fs.readFileSync(libs.get(u))});blocked.push(u);return r.abort('blockedbyclient');});}
async function visit(p,origin,name){await p.goto(origin+'/'+filenames[name],{waitUntil:'domcontentloaded'});await p.locator('#'+name).waitFor({state:'visible'});await p.waitForFunction(()=>window.TTRPerf?.snapshot().events.some(e=>e.name==='workspace.paint'),null,{timeout:15000});return p.evaluate(()=>TTRPerf.snapshot());}
async function round(browser,version,origin,round,account='admin@example.test',sequence=pages){
 const ctx=await browser.newContext({viewport:{width:1440,height:900}}),blocked=[],errors=[];await route(ctx,origin,blocked);const p=await ctx.newPage();p.on('pageerror',e=>errors.push(e.message));
 try{
  await p.goto(origin+'/'+filenames[sequence[0]]);await p.locator('#email').fill(account);await p.locator('#password').fill('synthetic-demo');await p.locator('#loginForm button').click();await p.locator('#'+sequence[0]).waitFor({state:'visible'});await p.waitForFunction(()=>TTRPerf.snapshot().events.some(e=>e.name==='workspace.paint'));
  await p.evaluate(()=>{for(const k of Object.keys(sessionStorage))if(k.startsWith('ttr-data-cache-v1:'))sessionStorage.removeItem(k);TTRPerf.clear();});
  for(const [index,name] of sequence.entries()){
   const s=await visit(p,origin,name);assert.equal(s.schema,3);assert.ok(s.version.includes(version.toLowerCase()));assert.equal(s.page,name);assert.equal(s.dropped,0);
   const e=s.events.filter(x=>x.attempt===s.attempt),metric=n=>{const a=e.filter(x=>x.name===n);assert.equal(a.length,1,n);assert.ok(Number.isFinite(a[0].durationMs));return a[0].durationMs;};
   const ready=metric('workspace.ready'),ds=e.filter(x=>x.name==='dataset'&&x.startMs+x.durationMs<=ready+0.02);
   const r={version,round,account,index,page:name,nav:metric('navigation.ready'),ready,paint:metric('workspace.paint'),profile:e.filter(x=>x.name==='auth.profile').length,profileMs:e.find(x=>x.name==='auth.profile')?.durationMs,cache:ds.filter(x=>x.source==='cache').length,stale:ds.filter(x=>x.source==='stale').length,network:ds.filter(x=>x.source==='network').length,datasets:ds.map(x=>({table:x.table,source:x.source,rows:x.rows})),db:e.filter(x=>x.name==='db.request'&&x.startMs<=ready).length,events:e};
   assert.equal(r.profile,1,'one startup profile request');assert.ok(r.nav<=r.ready&&r.ready<=r.paint,'metric ordering');results.push(r);
  }
  assert.deepEqual(blocked,[],'unexpected network');assert.deepEqual(errors,[],'uncaught JS errors');
 }finally{await ctx.close();}
}
function metrics(rs){const out={};for(const k of Object.keys(limits)){const a=rs.map(r=>r[k]);out[k]={median:median(a),p95:percentile(a,.95),max:Math.max(...a)};}return out;}
(async()=>{
 const origins={RC10:await serve(roots.RC10),RC11:await serve(roots.RC11)};const browser=await chromium.launch({headless:true});console.log('Chromium '+browser.version());
 try{
  for(let i=1;i<=3;i++)for(const v of i%2?['RC10','RC11']:['RC11','RC10'])await round(browser,v,origins[v],i);
  for(const [account,sequence] of [['match-official@example.test',pages.filter(x=>x!=='loginLog')],['observer@example.test',pages.filter(x=>!['entry','loginLog'].includes(x))]])await round(browser,'RC11',origins.RC11,1,account,sequence);
 }finally{await browser.close();}
 const summaries={};
 for(const v of ['RC10','RC11']){
  const rs=results.filter(r=>r.version===v&&r.account==='admin@example.test');assert.equal(rs.length,30);const w=rs.filter(r=>warm.has(r.index));const cache=w.reduce((a,r)=>a+r.cache,0),total=w.reduce((a,r)=>a+r.cache+r.stale+r.network,0);assert.ok(total>0);
  const byPage={};for(const p of new Set(pages))byPage[p]=metrics(rs.filter(r=>r.page===p));
  summaries[v]={n:rs.length,metrics:metrics(rs),warm:{cache,total,percent:100*cache/total},profileRequests:rs.reduce((a,r)=>a+r.profile,0),pages:byPage};
 }
 const roles={};for(const a of ['match-official@example.test','observer@example.test']){const rs=results.filter(r=>r.account===a);roles[a]={n:rs.length,metrics:metrics(rs),profileRequests:rs.reduce((n,r)=>n+r.profile,0)};}
 const gate=Object.fromEntries(Object.entries(limits).map(([k,limit])=>[k,summaries.RC11.metrics[k].median<=limit]));gate.warm=summaries.RC11.warm.percent===100;
 console.log('PERF SUMMARY '+JSON.stringify({summaries,roles,gate}));const output=process.env.PERF_RESULTS;fs.mkdirSync(output,{recursive:true});fs.writeFileSync(path.join(output,'performance.json'),JSON.stringify({summaries,roles,gate,results},null,2));if(Object.values(gate).includes(false))process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>servers.forEach(s=>s.close()));
