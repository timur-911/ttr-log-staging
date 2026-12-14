'use strict';
(function(root){
 const TTL=Object.freeze({teams:3600000,players:3600000,officials:3600000,challenge_types:86400000,review_decisions:86400000,competition_entries:1800000,team_matches:300000,ttr_reviews:60000,ttr_analytics_angle_observations:60000,ttr_analytics_observations:60000});
 // Maximum total age (not an additional duration) for read-only SWR admission.
 const MAX_AGE=Object.freeze({teams:86400000,players:86400000,officials:86400000,challenge_types:604800000,review_decisions:604800000,competition_entries:21600000,team_matches:1800000,ttr_reviews:300000,ttr_analytics_angle_observations:300000,ttr_analytics_observations:300000});
 const PREFIX='ttr-data-cache-v1:', SIGNAL='ttr-data-invalidate-v1:';
 const reviews=['ttr_reviews','ttr_analytics_angle_observations','ttr_analytics_observations'];
 const safe=(fn,fallback=null)=>{try{return fn()}catch{return fallback}};
 function create({storage,signals,environment,competition,userId,role,clock=Date.now}){
  if(!environment||!competition||!userId||!role)throw Error('Cache requires validated identity and competition');
  const scope=[environment,competition,userId,role].map(encodeURIComponent).join(':')+':';
  const key=t=>PREFIX+scope+t, signal=t=>SIGNAL+[environment,competition,t].map(encodeURIComponent).join(':');
  let active=true;const generations=new Map(),pending=new Map(),latest=new Map();
  const stamp=t=>safe(()=>signals.getItem(signal(t)),'unavailable');
  const epoch=t=>String(generations.get(t)||0)+'|'+stamp(t);
  const remove=t=>safe(()=>storage.removeItem(key(t)));
  function read(t,{allowStale=false}={}){
   if(!active||!Object.hasOwn(TTL,t))return null;
   const x=safe(()=>JSON.parse(storage.getItem(key(t))||'null'));
   if(!x||!Array.isArray(x.data)||!Number.isFinite(x.at)||x.stamp!==stamp(t)||clock()<x.at||clock()-x.at>=MAX_AGE[t]){remove(t);return null;}
   const stale=clock()-x.at>=TTL[t];
   if(stale&&!allowStale)return null;
   return {data:x.data,at:x.at,source:'cache',stale};
  }
  async function get(t,fetcher,{force=false,allowStale=false}={}){
   if(!Object.hasOwn(TTL,t))throw Error('Unapproved cache dataset');
   if(!active)throw Error('Cache scope closed');
   const hit=!force&&read(t,{allowStale});if(hit)return hit;
   const e=epoch(t),p=pending.get(t);if(p&&p.epoch===e&&(!force||p.force))return p.promise;
   const n=(latest.get(t)||0)+1;latest.set(t,n);
   const promise=Promise.resolve().then(fetcher).then(data=>{
    if(!active)throw Error('Cache scope closed');
    if(!Array.isArray(data))throw Error('Invalid dataset');
    if(epoch(t)!==e||latest.get(t)!==n)throw Error('Dataset invalidated during request; retry');
    const at=clock();safe(()=>storage.setItem(key(t),JSON.stringify({data,at,stamp:stamp(t)})));
    return {data,at,source:'network'};
   }).finally(()=>{if(pending.get(t)?.promise===promise)pending.delete(t)});
   pending.set(t,{epoch:e,force,promise});return promise;
  }
  function invalidate(tables){
   for(const t of new Set(tables)){if(!Object.hasOwn(TTL,t))continue;
    generations.set(t,(generations.get(t)||0)+1);remove(t);
    safe(()=>signals.setItem(signal(t),String(clock())+':'+Math.random()));
   }
  }
  function close(){active=false;pending.clear();}
  return {read,get,invalidate,close};
 }
 function purge(storage){safe(()=>{for(let i=storage.length-1;i>=0;i--){const k=storage.key(i);if(k?.startsWith(PREFIX))storage.removeItem(k)}});}
 function retainScope(storage,environment,competition,userId,role){const prefix=PREFIX+[environment,competition,userId,role].map(encodeURIComponent).join(':')+':';safe(()=>{for(let i=storage.length-1;i>=0;i--){const k=storage.key(i);if(k?.startsWith(PREFIX)&&!k.startsWith(prefix))storage.removeItem(k)}});}
 root.TTRCache=Object.freeze({create,purge,retainScope,TTL,MAX_AGE,reviews:Object.freeze(reviews)});
})(typeof window!=='undefined'?window:globalThis);
