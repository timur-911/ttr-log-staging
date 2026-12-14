'use strict';
(function(root){
 const LIB=Object.freeze({pdf:{url:'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js',global:'pdfjsLib',valid:x=>typeof x?.getDocument==='function'},xlsx:{url:'https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js',global:'XLSX',valid:x=>typeof x?.utils?.book_new==='function'&&typeof x?.writeFile==='function'}});
 const pending=new Map(),prefetched=new Set();
 const pages=Object.freeze({"index.html":["schedule-import.js?v=0.9.0-rc6"],"journal.html":[],"dashboard.html":["analytics-core.js?v=0.4.5","dashboard.js?v=0.4.9"],"statistics.html":["angle-report-snapshot.js?v=0.7.38","angle-viz.js?v=0.7.39"],"export.html":[],"login-log.html":[]});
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
 root.TTRResources=Object.freeze({load,prefetch,bind});
})(window);
