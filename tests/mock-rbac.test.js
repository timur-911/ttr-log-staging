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

// RBAC-08: verify persisted state, not only response codes.
S.reset();await login('match-official@example.test');let baseline=await all();
const snapshot=()=>all().then(a=>JSON.stringify(a));
const aOwn=baseline.find(r=>r.created_by==='demo-match-official'),aOther=baseline.find(r=>r.created_by==='demo-match-official2');
let before=await snapshot();
await zero(db.from('ttr_reviews').update({notes:'forbidden'}).eq('id',aOther.id).select());eq(await snapshot(),before,'foreign edit leaves state unchanged');
await zero(db.from('ttr_reviews').delete().eq('id',aOwn.id).select());eq(await snapshot(),before,'denied delete leaves state unchanged');
await denied(db.from('ttr_reviews').update({id:'tampered'}).eq('id',aOwn.id).select());eq(await snapshot(),before,'identity mutation leaves state unchanged');
let mixed=await db.from('ttr_reviews').update({notes:'mixed-own'}).in('id',[aOwn.id,aOther.id]).select();eq(mixed.error,null,'mixed update');eq(mixed.data.length,1,'mixed ownership only one row');eq(mixed.data[0].id,aOwn.id,'mixed ownership own row');eq(JSON.stringify((await all()).find(r=>r.id===aOther.id)),JSON.stringify(aOther),'mixed update foreign row unchanged');
before=await snapshot();S.setRole('demo-match-official','observer');
await denied(db.from('ttr_reviews').insert({...aOwn,id:'forbidden'}));await zero(db.from('ttr_reviews').update({notes:'denied'}).eq('id',aOwn.id).select());eq(await snapshot(),before,'downgrade denies writes without mutation');
S.setRole('demo-match-official','match_official');eq((await db.from('ttr_reviews').update({notes:'promoted'}).eq('id',aOwn.id).select()).data.length,1,'promotion restores writer');
await zero(db.from('teams').update({name:'forbidden'}).eq('code','AAA').select());eq((await db.from('teams').select().eq('code','AAA').single()).data.name,'Demo Team Alpha','reference unchanged');
await denied(db.from('profiles').update({role:'admin'}).eq('user_id','demo-match-official2'));eq((await db.from('profiles').select().eq('user_id','demo-match-official2')).data.length,0,'foreign profile hidden');
const events=[];const sub=db.auth.onAuthStateChange((event,s)=>events.push([event,s?.user?.id]));
await login('match-official2@example.test');eq(events.at(-1)[0],'SIGNED_IN','switch event');eq(events.at(-1)[1],'demo-match-official2','switch identity');
await zero(db.from('ttr_reviews').update({notes:'old account'}).eq('id',aOwn.id).select());
await db.auth.signOut();eq(events.at(-1)[0],'SIGNED_OUT','signout event');eq(events.at(-1)[1],undefined,'signout identity cleared');sub.data.subscription.unsubscribe();
await denied(db.from('ttr_reviews').select());
await login('admin2@example.test');eq((await db.from('teams').update({name:'Admin renamed'}).eq('code','AAA').select()).data.length,1,'admin reference edit');eq((await db.from('teams').select().eq('code','AAA').single()).data.name,'Admin renamed','reference persisted');
await denied(db.from('profiles').update({role:'admin'}).eq('user_id','demo-observer'));
await login('observer@example.test');eq((await db.from('teams').select().eq('code','AAA').single()).data.name,'Admin renamed','observer reference read');
before=await snapshot();await denied(db.from('ttr_reviews').insert({...aOwn,id:'observer-forbidden'}));eq(await snapshot(),before,'observer denied insert unchanged');
S.reset();

console.log(n+' mock assertions passed');
})().catch(e=>{throw e});
