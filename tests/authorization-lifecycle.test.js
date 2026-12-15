'use strict';
// Run: node tests/authorization-lifecycle.test.js
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const a=fs.readFileSync(path.join(__dirname,'../app.js'),'utf8');
const start=a.indexOf("function authorizationCurrent("),end=a.indexOf("function auditCurrent(",start);
assert.ok(start>=0&&end>start);
const core=a.slice(start,end);
const make=new Function("roleResult","ownerResult",`let leaving=false,authCycle=1,reviewLoadSequence=0,accessValidated=true,permissionContext={userId:'u',role:'match_official'},authorizationTask=null,authorizationChecking=false,channel=null,page='journal';let purges=0,reloads=0,reads=0,reset=0;const el={inert:false,onclick:null},$=()=>el,location={reload(){reloads++}},status=()=>{},authView=()=>{},clearDataCache=()=>purges++,resetLoginLogAccess=()=>reset++,permissions={validRole:r=>['admin','match_official','observer'].includes(r)},perfLog={measure:(_,fn)=>fn()},db={from:()=>({select:()=>({eq:()=>({single:()=>{reads++;return roleResult()}})})}),rpc:()=>ownerResult()};${core};return {revalidateAuthorization,confirmWriteResult,isAuthorizationError,retireAuthorization,authorizationCurrent,setPage:p=>page=p,stats:()=>({leaving,authCycle,reviewLoadSequence,accessValidated,permissionContext,authorizationChecking,purges,reloads,reads,reset,inert:el.inert})}`);
(async()=>{
let n=0;const check=(v,m)=>{assert.ok(v,m);n++};const good=()=>Promise.resolve({data:{role:"match_official"},error:null});
let h=make(good,()=>({data:true}));check(await h.revalidateAuthorization(),"unchanged");check(h.stats().reads===1&&!h.stats().inert&&!h.stats().leaving,"same role state");
for(const role of ['observer','admin']){h=make(()=>({data:{role}}),()=>({data:true}));check(!await h.revalidateAuthorization(),"role change");check(h.stats().leaving&&h.stats().purges===1&&h.stats().reloads===1&&!h.stats().permissionContext,"role change teardown");check(!h.authorizationCurrent(1),"late epoch");}
for(const result of [{error:{code:"42501"}},{data:null},{data:{role:"invalid"}}]){h=make(()=>result,()=>({data:true}));check(!await h.revalidateAuthorization(),"invalid denied");check(h.stats().leaving&&h.stats().purges===1&&h.stats().reloads===0&&h.stats().inert,"fail closed");}
h=make(()=>Promise.reject(Error("network")),()=>({data:true}));check(!await h.revalidateAuthorization()&&h.stats().leaving,"network failure");
let resolve;h=make(()=>new Promise(r=>resolve=r),()=>({data:true}));const p=h.revalidateAuthorization(),q=h.revalidateAuthorization();check(p===q&&h.stats().reads===1&&h.stats().inert,"coalescing");h.retireAuthorization("test");resolve({data:{role:"match_official"}});check(!await p&&h.stats().leaving&&h.stats().inert,"late revalidation cannot restore");
h=make(good,()=>({data:false}));h.setPage("loginLog");check(!await h.revalidateAuthorization()&&h.stats().leaving,"owner revoked");
h=make(good,()=>({data:true}));h.setPage("loginLog");check(await h.revalidateAuthorization()&&!h.stats().inert,"owner retained");
h=make(good,()=>({data:true}));await h.confirmWriteResult(null,[{id:"r"}],"r");check(h.stats().reads===0,"success no lookup");
for(const [error,data,id] of [[null,[],"r"],[null,[{id:"other"}],"r"],[{code:"42501"},null,"r"]]){h=make(good,()=>({data:true}));let denied=false;try{await h.confirmWriteResult(error,data,id)}catch{denied=true}check(denied&&h.stats().reads===1&&!h.stats().leaving,"ambiguous write recheck");}
h=make(good,()=>({data:true}));let denied=false;try{await h.confirmWriteResult({code:"23514"},null,"r")}catch{denied=true}check(denied&&h.stats().reads===0,"ordinary validation no lookup");
console.log(n+" lifecycle assertions passed");
})().catch(e=>{throw e});