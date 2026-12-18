'use strict';
(function(root){
 const LIB=Object.freeze({pdf:{url:root.TTREnv.libraries.pdf,global:'pdfjsLib',valid:x=>typeof x?.getDocument==='function'},xlsx:{url:root.TTREnv.libraries.xlsx,global:'XLSX',valid:x=>typeof x?.utils?.book_new==='function'&&typeof x?.writeFile==='function'}});
 const pending=new Map(),prefetched=new Set();
 const pages=Object.freeze({"index.html":["schedule-import.js?v=0.9.0-rc12-env1"],"journal.html":[],"dashboard.html":["dashboard-bundle.js?v=0.9.0-rc12-env1"],"statistics.html":["statistics-bundle.js?v=0.9.0-rc12-env1"],"export.html":[],"login-log.html":[]});
 const pageTasks=new Map(),scriptTasks=new Map();
 const definitions=Object.freeze({
  entry:[{src:'schedule-import.js?v=0.9.0-rc12-env1',asset:'schedule-import.js',valid:()=>typeof root.parseSchedulePages==='function'&&typeof document.getElementById('pdfFile')?.onchange==='function'}],
  dashboard:[{src:'dashboard-bundle.js?v=0.9.0-rc12-env1',asset:'dashboard-bundle.js',valid:()=>typeof root.renderTTRDashboard==='function'&&typeof root.restoreDashboardState==='function'&&typeof root.TTRAnalytics?.normalizeReviews==='function'}],
  statistics:[{src:root.TTREnv.libraries.angleSnapshot,asset:'angle-report-snapshot.js',valid:()=>Array.isArray(root.angleReportSnapshot)},{src:root.TTREnv.libraries.d3,asset:'d3',valid:()=>typeof root.d3?.csvParseRows==='function'&&typeof root.d3?.select==='function'},{src:'statistics-bundle.js?v=0.9.0-rc12-env1',asset:'statistics-bundle.js',valid:()=>typeof root.renderAngleViz==='function'&&typeof root.restoreAngleState==='function'}]
 });
 function pageScript(spec){
  const {src,asset,valid}=spec;
  if(scriptTasks.has(src))return scriptTasks.get(src);
  const end=root.TTRPerf?.begin('startup.module',{asset})||(()=>{});
  let retryable=false;
  const task=new Promise((resolve,reject)=>{
   const script=document.createElement('script');let timer,settled=false;
   function finish(reason){
    if(settled)return;settled=true;clearTimeout(timer);script.onload=script.onerror=null;
    end({outcome:reason?'error':'ok',reason:reason||'none'});
    if(reason){script.remove();retryable=reason==='network';reject(Error(asset+': '+(retryable?'load failed. Retry.':reason+' failure. Reload page.')));}else resolve();
   }
   script.src=src;script.async=true;
   if(src.startsWith('https://'))script.crossOrigin='anonymous';
   script.onload=()=>{try{finish(valid()?null:'initialization');}catch{finish('initialization');}};
   script.onerror=()=>finish('network');
   timer=setTimeout(()=>finish('timeout'),20000);
   try{document.head.appendChild(script);}catch{finish('network');}
  });
  scriptTasks.set(src,task);
  void task.catch(()=>{if(retryable&&scriptTasks.get(src)===task)scriptTasks.delete(src);});
  return task;
 }
 function loadPage(page){
  if(!Object.hasOwn(definitions,page))return Promise.resolve();
  if(pageTasks.has(page))return pageTasks.get(page);
  // Independent files execute independently; dependent local modules share one ordered bundle.
  const task=Promise.allSettled(definitions[page].map(pageScript)).then(results=>{
   const failure=results.find(r=>r.status==='rejected');if(failure)throw failure.reason;
  });
  pageTasks.set(page,task);
  void task.catch(()=>{if(pageTasks.get(page)===task)pageTasks.delete(page);});
  return task;
 }
 function load(name){
  if(!Object.hasOwn(LIB,name))return Promise.reject(Error('Unknown library'));
  const lib=LIB[name];if(lib.valid(root[lib.global]))return Promise.resolve(root[lib.global]);
  if(pending.has(name))return pending.get(name);
  const p=new Promise((resolve,reject)=>{
   const script=document.createElement('script');let timer;
   function finish(error){clearTimeout(timer);script.onload=script.onerror=null;if(error){script.remove();reject(error);}else resolve(root[lib.global]);}
   script.src=lib.url;script.async=true;script.crossOrigin='anonymous';
   script.onload=()=>finish(lib.valid(root[lib.global])?null:Error('Library loaded without expected API. Retry.'));
   script.onerror=()=>finish(Error('Library unavailable. Check connection and retry.'));
   timer=setTimeout(()=>finish(Error('Library load timed out. Retry.')),20000);
   try{document.head.appendChild(script);}catch(e){finish(e);}
  });
  pending.set(name,p);void p.then(()=>pending.delete(name),()=>pending.delete(name));return p;
 }
 function prefetch(href){
  if(navigator.connection?.saveData||['slow-2g','2g'].includes(navigator.connection?.effectiveType))return false;
  let u;try{u=new URL(href,location.href);}catch{return false;}
  const page=u.pathname.split('/').pop();
  if(u.origin!==location.origin||u.search||u.hash||!Object.hasOwn(pages,page))return false;
  if(u.pathname!==new URL(page,location.href).pathname)return false;
  if(u.pathname===location.pathname||prefetched.has(u.href))return false;
  const probe=document.createElement('link');if(!probe.relList?.supports?.('prefetch'))return false;
  prefetched.add(u.href);
  for(const [url,as] of [[u.href,'document'],...pages[page].map(x=>[new URL(x,location.href).href,'script'])]){
   if(url!==u.href&&prefetched.has(url))continue;
   prefetched.add(url);const link=document.createElement('link');link.rel='prefetch';link.href=url;link.as=as;document.head.appendChild(link);
  }
  return true;
 }
 function bind(nav,allowed){
  if(!nav||nav.dataset.prefetchBound)return;nav.dataset.prefetchBound='true';
  let timer=null;
  function cancel(){if(timer!==null){clearTimeout(timer);timer=null;}}
  function intent(e){cancel();const link=e.target.closest?.('a[href]');if(!link||link.hidden||link.getAttribute('aria-current')==='page')return;
   timer=setTimeout(()=>{timer=null;if(allowed()&&!link.hidden)prefetch(link.href);},120);
  }
  nav.addEventListener('pointerover',intent);nav.addEventListener('focusin',intent);
  nav.addEventListener('pointerout',cancel);nav.addEventListener('focusout',cancel);
 }
 root.TTRResources=Object.freeze({load,loadPage,prefetch,bind});
})(window);
