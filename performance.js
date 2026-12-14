'use strict';
(function(root){
 const perf=root.performance, clock=()=>perf?.now?.()??Date.now(), LIMIT=500, HISTORY=40, KEY='ttr-perf-v1';
 const allowedPages=new Set(['entry','journal','dashboard','statistics','export','loginLog']);
 const allowedNames=new Set(['auth.session','auth.profile','auth.signin','auth.audit','auth.loginLogPermission','auth.loginLogRead','navigation.ready','workspace.ready','workspace.paint','workspace.fetch','workspace.refresh','workspace.swr','render','journal.filter','dataset','db.request','library.pdf','library.xlsx','realtime.subscribe']);
 const tables=new Set(['teams','players','officials','challenge_types','review_decisions','competition_entries','team_matches','ttr_reviews','ttr_analytics_angle_observations','ttr_analytics_observations']);
 let page='unknown', events=[], dropped=0, saved=false, attempt=0;
 const round=x=>Math.round(Math.max(0,x)*100)/100;
 function meta(m={}){const o={};if(tables.has(m.table))o.table=m.table;if(['cache','network','stale'].includes(m.source))o.source=m.source;if(['ok','error','cancelled'].includes(m.outcome))o.outcome=m.outcome;if(Number.isSafeInteger(m.rows)&&m.rows>=0)o.rows=m.rows;if(Number.isSafeInteger(m.attempt)&&m.attempt>=0)o.attempt=m.attempt;return o;}
 function add(name,start,end,m){if(!allowedNames.has(name))return;try{const e={name,startMs:round(start),durationMs:round(end-start),...meta(m)};if(events.length>=LIMIT){events.shift();dropped++;}events.push(e);}catch{}}
 function begin(name,m){const start=clock(),a=attempt;let done=false;return extra=>{if(done)return;done=true;add(name,start,clock(),{...m,...extra,attempt:a});};}
 async function measure(name,fn,m){const end=begin(name,m);try{const value=await fn();end({outcome:value?.error?'error':'ok'});return value;}catch(e){end({outcome:'error'});throw e;}}
 function sync(name,fn,m){const end=begin(name,m);try{const value=fn();end({outcome:'ok'});return value;}catch(e){end({outcome:'error'});throw e;}}
 function mark(name,m){add(name,0,clock(),{...m,attempt});}
 function paint(){const a=attempt;if(typeof root.requestAnimationFrame==='function')root.requestAnimationFrame(()=>root.requestAnimationFrame(()=>{if(a===attempt&&!root.document?.hidden)mark('workspace.paint');}));}
 function nav(){try{const n=perf?.getEntriesByType?.('navigation')?.[0];if(!n)return null;return {type:['navigate','reload','back_forward','prerender'].includes(n.type)?n.type:'unknown',responseEndMs:round(n.responseEnd),domContentLoadedMs:round(n.domContentLoadedEventEnd),loadEndMs:round(n.loadEventEnd),transferBytes:n.transferSize||0};}catch{return null;}}
 function snapshot(){return {schema:1,version:'0.9.0-rc8',page,attempt,clock:'milliseconds since navigation start',navigation:nav(),events:events.map(x=>({...x})),dropped};}
 function history(){try{const h=JSON.parse(root.sessionStorage.getItem(KEY)||'[]');return Array.isArray(h)?h.slice(-HISTORY):[];}catch{return [];}}
 function save(){if(saved)return;saved=true;try{const h=history();h.push(snapshot());root.sessionStorage.setItem(KEY,JSON.stringify(h.slice(-HISTORY)));}catch{}}
 function clear(){events=[];dropped=0;try{root.sessionStorage.removeItem(KEY);}catch{}}
 function summary(){const s=snapshot(),e=s.events;const latest=n=>e.filter(x=>x.name===n).at(-1)?.durationMs??null;return {page,attempt,sessionMs:latest('auth.session'),profileMs:latest('auth.profile'),navigationReadyMs:latest('navigation.ready'),workspaceReadyMs:latest('workspace.ready'),paintApproxMs:latest('workspace.paint'),fetchMs:latest('workspace.fetch'),renderMs:latest('render'),datasetReads:e.filter(x=>x.name==='dataset').length,cacheHits:e.filter(x=>x.name==='dataset'&&['cache','stale'].includes(x.source)).length,staleHits:e.filter(x=>x.name==='dataset'&&x.source==='stale').length,dbRequests:e.filter(x=>x.name==='db.request').length,dropped};}
 function download(){const data={previous:history(),current:snapshot()};const url=root.URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'}));const a=root.document.createElement('a');a.href=url;a.download='ttr-performance.json';a.click();root.setTimeout(()=>root.URL.revokeObjectURL(url),1000);}
 function init(p){page=allowedPages.has(p)?p:'unknown';}
 function nextAttempt(){attempt++;}
 root.addEventListener?.('pagehide',save);
 root.TTRPerf=Object.freeze({init,nextAttempt,begin,measure,sync,mark,paint,snapshot,summary,history,clear,download});
})(window);
