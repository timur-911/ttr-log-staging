'use strict';
// Header event line: shows the tournament chosen on the Tournament page (kept in localStorage).
(function(root){
 const KEY='ttr-event-v1';
 const DEFAULT='ITTF Mixed Team World Cup 2026 | 29 Nov — 6 Dec 2026';
 function read(){try{const v=JSON.parse(localStorage.getItem(KEY)||'null');return v&&typeof v.text==='string'?v:null;}catch(_){return null;}}
 function apply(text){for(const n of document.querySelectorAll('.event-line'))n.textContent=text||DEFAULT;}
 function set(id,text){try{localStorage.setItem(KEY,JSON.stringify({id,text}));}catch(_){}apply(text);}
 function current(){return read()?.id||null;}
 function start(){apply(read()?.text);}
 root.TTREventHeader=Object.freeze({set,current,apply});
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})(window);
