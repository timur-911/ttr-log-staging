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
 // A channel join is not proof that logical replication is already consuming changes.
 assert.equal(sql("select count(*) from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='rbac_smoke'"),'1');
 const session=await x.c.auth.getSession();assert.ok(session.data.session?.access_token);
 await x.c.realtime.setAuth(session.data.session.access_token);
 const seen=new Set();
 const ch=x.c.channel('rbac-smoke').on('postgres_changes',{event:'UPDATE',schema:'public',table:'rbac_smoke',filter:'id=eq.1'},p=>{if(p.new.id===1&&p.new.owner_id===x.id)seen.add(p.new.value);});
 await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('Realtime subscription timeout')),20000);ch.subscribe(s=>{console.log('Realtime channel status: '+s);if(s==='SUBSCRIBED'){clearTimeout(timer);resolve();}else if(s==='CHANNEL_ERROR'||s==='TIMED_OUT'){clearTimeout(timer);reject(Error('Realtime subscription '+s));}});});
 const sleep=ms=>new Promise(r=>setTimeout(r,ms));
 async function write(value){const u=await x.c.from('rbac_smoke').update({value}).eq('id',1).select();assert.ok(!u.error,'REST update');assert.equal(u.data.length,1);assert.equal(u.data[0].value,value);}
 async function observed(value,ms){const until=Date.now()+ms;while(Date.now()<until){if(seen.has(value))return true;await sleep(100);}return seen.has(value);}
 try{
  let warmed=false;
  for(let i=1;i<=10;i++){const value='warmup-'+i;await write(value);if(await observed(value,3000)){console.log('Realtime replication ready after '+i+' probe(s)');warmed=true;break;}console.log('Realtime warmup missed probe '+i);}
  assert.ok(warmed,'Realtime replication did not deliver any warmup probe');
  // Independent, single write after readiness: no retries on the actual acceptance event.
  await write('realtime-ok');assert.ok(await observed('realtime-ok',20000),'Realtime delivery timeout after warmup');
  console.log('PASS F04 Realtime actual postgres_changes delivery');
 }catch(e){
  console.log('Realtime diagnostics (no credentials): '+sql("select coalesce(json_agg(json_build_object('slot',slot_name,'plugin',plugin,'active',active,'lag_bytes',pg_wal_lsn_diff(pg_current_wal_lsn(),confirmed_flush_lsn))), '[]'::json) from pg_replication_slots"));
  console.log('WAL level: '+sql("show wal_level"));
  // Only count messages by severity: raw container logs may include authentication material.
  const rt=names.find(n=>n.startsWith('supabase_realtime_'));if(rt){try{const log=execFileSync('docker',['logs','--tail','200',rt],{encoding:'utf8',stdio:['ignore','pipe','pipe']});console.log('Realtime diagnostic log counts: error='+((log.match(/\\berror\\b/gi)||[]).length)+' warning='+((log.match(/\\bwarn(?:ing)?\\b/gi)||[]).length));}catch{console.log('Realtime diagnostic log unavailable');}}
  throw e;
 }finally{await x.c.removeChannel(ch);}
 console.log('SUPABASE FEASIBILITY 4 PASS / 0 FAIL');
}finally{await x.c.removeAllChannels();await y.c.removeAllChannels();await x.c.auth.signOut();await y.c.auth.signOut();}
