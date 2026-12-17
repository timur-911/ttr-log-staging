import assert from 'node:assert/strict';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import {createClient} from '@supabase/supabase-js';
const cfg=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
const url=cfg.API_URL, anon=cfg.ANON_KEY||cfg.PUBLISHABLE_KEY, admin=cfg.SERVICE_ROLE_KEY||cfg.SECRET_KEY;
assert.equal(url,'http://127.0.0.1:54321','local gateway only');
assert.ok(anon&&admin,'local keys present');
assert.equal(cfg.DB_URL,'postgresql://postgres:postgres@127.0.0.1:54322/postgres','local db only');
const names=execFileSync('docker',['ps','--format','{{.Names}}'],{encoding:'utf8'}).trim().split('\n');
const db=names.filter(n=>n.startsWith('supabase_db_'));
assert.equal(db.length,1,'exactly one disposable DB');
const sql=q=>execFileSync('docker',['exec',db[0],'psql','-X','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-Atc',q],{encoding:'utf8'}).trim();
assert.equal(sql("select current_setting('server_version_num')::int/10000"),'17');
console.log('PASS F01 PostgreSQL 17');
sql(`create table public.rbac_smoke(id integer primary key, owner_id uuid not null, value text not null);
alter table public.rbac_smoke enable row level security;
grant select,insert,update on public.rbac_smoke to authenticated;
create policy smoke_read on public.rbac_smoke for select to authenticated using (owner_id=auth.uid());
create policy smoke_insert on public.rbac_smoke for insert to authenticated with check (owner_id=auth.uid());
create policy smoke_update on public.rbac_smoke for update to authenticated using (owner_id=auth.uid()) with check (owner_id=auth.uid());
alter publication supabase_realtime add table public.rbac_smoke;
notify pgrst,'reload schema';`);
const options={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const a=createClient(url,admin,options);
const make=async email=>{
 const password='Local-smoke-Only-123!';
 const {data,error}=await a.auth.admin.createUser({email,password,email_confirm:true});
 assert.ok(!error,'synthetic Auth admin create');assert.ok(data.user.id);
 const c=createClient(url,anon,options);
 const r=await c.auth.signInWithPassword({email,password});assert.ok(!r.error,'real password login');assert.ok(r.data.session.access_token);
 return {c,id:data.user.id};
};
const x=await make('smoke-one@example.test'),y=await make('smoke-two@example.test');
console.log('PASS F02 Auth admin create + actual JWT password login');
try{
 let r;
 for(let i=0;i<20;i++){r=await x.c.from('rbac_smoke').insert({id:1,owner_id:x.id,value:'initial'}).select();if(!r.error)break;if(r.error.code!=='PGRST205')break;await new Promise(r=>setTimeout(r,500));}
 assert.ok(!r.error,'REST own insert');assert.equal(r.data.length,1);
 const own=await x.c.from('rbac_smoke').select();assert.ok(!own.error);assert.equal(own.data.length,1);
 const foreign=await y.c.from('rbac_smoke').select();assert.ok(!foreign.error);assert.equal(foreign.data.length,0);
 const deny=await y.c.from('rbac_smoke').update({value:'forbidden'}).eq('id',1).select();assert.ok(!deny.error);assert.equal(deny.data.length,0);
 assert.equal(sql('select value from public.rbac_smoke where id=1'),'initial');
 const spoof=await y.c.from('rbac_smoke').insert({id:2,owner_id:x.id,value:'forbidden'});assert.equal(spoof.error?.code,'42501');
 const unauth=await createClient(url,anon,options).from('rbac_smoke').select();assert.ok(unauth.error||unauth.data?.length===0);
 console.log('PASS F03 PostgREST and JWT-based RLS (own/foreign/anon, unchanged denied data)');
 let eventResolve;const received=new Promise(r=>eventResolve=r);
 const ch=x.c.channel('rbac-smoke').on('postgres_changes',{event:'UPDATE',schema:'public',table:'rbac_smoke',filter:'id=eq.1'},p=>eventResolve(p.new));
 await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('Realtime subscription timeout')),20000);ch.subscribe(s=>{if(s==='SUBSCRIBED'){clearTimeout(timer);resolve();}else if(s==='CHANNEL_ERROR'||s==='TIMED_OUT'){clearTimeout(timer);reject(Error('Realtime subscription '+s));}});});
 const update=await x.c.from('rbac_smoke').update({value:'realtime-ok'}).eq('id',1).select();assert.ok(!update.error);assert.equal(update.data.length,1);
 let timer;try{const event=await Promise.race([received,new Promise((_,reject)=>timer=setTimeout(()=>reject(Error('Realtime delivery timeout')),20000))]);assert.equal(event.value,'realtime-ok');}finally{clearTimeout(timer);}
 console.log('PASS F04 Realtime actual postgres_changes delivery');
 await x.c.removeChannel(ch);
 console.log('SUPABASE FEASIBILITY 4 PASS / 0 FAIL');
}finally{await x.c.removeAllChannels();await y.c.removeAllChannels();await x.c.auth.signOut();await y.c.auth.signOut();}
