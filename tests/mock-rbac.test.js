'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const source=fs.readFileSync(path.join(__dirname,'../mock-db.js'),'utf8');
const m=new Map(),storage={getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k),get length(){return m.size},key:i=>[...m.keys()][i]};
const w={};let serial=0;new Function('window','localStorage','crypto','queueMicrotask',source)(w,storage,{randomUUID:()=> 'test-'+(++serial)},fn=>Promise.resolve().then(fn));
const db=w.stagingDB,S=w.TTRStaging;
let n=0;const eq=(a,b,msg)=>{assert.equal(a,b,msg);n++};
const login=async email=>eq((await db.auth.signInWithPassword({email,password:'demo'})).error,null,'sign in');
const all=async()=> (await db.from('ttr_reviews').select()).data;
const denied=async(q)=>eq((await q).error?.code,'42501','denied');
const zero=async q=>{const r=await q;eq(r.error,null,'RLS zero row error');eq(r.data.length,0,'RLS zero rows');};
(async()=>{
await denied(db.from('ttr_reviews').select());await denied(db.rpc('ttr_can_view_login_log'));eq((await db.auth.signInWithPassword({email:'invalid@example.test'})).error.code,'invalid_credentials','invalid email');
await login('match-official@example.test');let data=await all();eq(data.length,32,'seed count');eq(new Set(data.map(r=>r.created_by)).size,5,'five authors');const own=data.find(r=>r.created_by==='demo-match-official'),foreign=data.find(r=>r.created_by==='demo-match-official2');
eq((await db.rpc('ttr_can_write_reviews')).data,true,'writer');eq((await db.rpc('ttr_can_view_login_log')).data,false,'not owner');
const r={...own,id:'new-review',created_by:'demo-admin',created_at:'2000-01-01',updated_by:'demo-admin'};let ins=await db.from('ttr_reviews').insert(r).select();eq(ins.error,null,'insert');eq(ins.data[0].created_by,'demo-match-official','author');eq(ins.data[0].updated_by,'demo-match-official','updated by');eq(ins.data[0].created_at==='2000-01-01',false,'created at');eq((await db.from('ttr_reviews').insert(r)).error.code,'23505','duplicate');
eq((await db.from('ttr_reviews').update({notes:'own'}).eq('id',own.id).select()).data.length,1,'own edit');await zero(db.from('ttr_reviews').update({notes:'bad'}).eq('id',foreign.id).select());await zero(db.from('ttr_reviews').delete().eq('id',own.id).select());await zero(db.from('ttr_reviews').delete().eq('id',foreign.id).select());
for(const patch of [{id:'new-id'},{created_by:'demo-admin'},{created_at:'2000-01-01'}])await denied(db.from('ttr_reviews').update(patch).eq('id',own.id).select());
await zero(db.from('team_matches').update({stage:'bad'}).eq('id',1).select());await denied(db.from('team_matches').insert({}));await denied(db.from('profiles').update({role:'admin'}));await denied(db.from('login_log').insert({}));eq((await db.from('login_log').select()).data.length,0,'audit read hidden');
await db.rpc('ttr_log_login');await db.rpc('ttr_log_login');
S.setRole('demo-match-official','observer');eq((await db.rpc('ttr_can_write_reviews')).data,false,'downgrade');await denied(db.from('ttr_reviews').insert({...r,id:'new2'}));await zero(db.from('ttr_reviews').update({notes:'bad'}).eq('id',own.id).select());S.setRole('demo-match-official','match_official');
await login('observer@example.test');data=await all();const historical=data.find(r=>r.created_by==='demo-observer');eq(data.length,33,'observer read');eq((await db.from('ttr_analytics_observations').select()).data.length,33,'analytics');await denied(db.from('ttr_reviews').insert({...r,id:'new3'}));await zero(db.from('ttr_reviews').update({notes:'bad'}).eq('id',historical.id).select());await zero(db.from('ttr_reviews').delete().eq('id',historical.id).select());
await login('admin2@example.test');eq((await db.rpc('ttr_can_view_login_log')).data,false,'nonowner admin');eq((await db.from('ttr_reviews').update({notes:'admin'}).eq('id',foreign.id).select()).data.length,1,'admin foreign');await denied(db.from('ttr_reviews').update({created_by:'demo-admin2'}).eq('id',foreign.id).select());eq((await db.from('ttr_reviews').delete().eq('id','new-review').select()).data.length,1,'admin delete');eq((await db.from('team_matches').update({stage:'admin'}).eq('id',1).select()).data.length,1,'admin schedule');
await login('admin@example.test');eq((await db.rpc('ttr_can_view_login_log')).data,true,'owner');eq((await db.from('login_log').select()).data.length,1,'dedup audit');
for(const role of ['match_official','observer']){S.setRole('demo-admin',role);eq((await db.rpc('ttr_can_view_login_log')).data,true,'owner independent');}
S.removeProfile('demo-admin');eq((await db.rpc('ttr_can_view_login_log')).data,false,'owner no profile');eq((await db.from('ttr_reviews').select()).data.length,0,'missing profile read');eq((await db.from('profiles').select().single()).error.code,'PGRST116','missing profile single');await denied(db.from('ttr_reviews').insert(r));
S.reset();await login('admin@example.test');eq((await all()).length,32,'reset');eq((await db.rpc('unknown')).error.code,'PGRST202','unknown RPC');await db.auth.signOut();await denied(db.from('ttr_reviews').select());
console.log(n+' mock assertions passed');
})().catch(e=>{throw e});
