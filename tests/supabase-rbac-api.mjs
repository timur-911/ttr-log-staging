import assert from 'node:assert/strict';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import {randomBytes,randomUUID} from 'node:crypto';
import {createClient} from '@supabase/supabase-js';
const cfg=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
assert.equal(cfg.API_URL,'http://127.0.0.1:54321');
assert.equal(cfg.DB_URL,'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const containers=execFileSync('docker',['ps','--format','{{.Names}}'],{encoding:'utf8'}).trim().split('\n').filter(n=>n.startsWith('supabase_db_'));
assert.deepEqual(containers,['supabase_db_ttr-isolated-supabase']);
const sql=q=>execFileSync('docker',['exec','-i',containers[0],'psql','-X','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-At'],{input:q,encoding:'utf8'}).trim();
const lit=s=>"'"+String(s).replaceAll("'","''")+"'";
const json=q=>JSON.parse(sql(q));
const opts={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const url=cfg.API_URL,key=cfg.ANON_KEY||cfg.PUBLISHABLE_KEY,service=cfg.SERVICE_ROLE_KEY||cfg.SECRET_KEY;
assert.ok(key&&service);
const root=createClient(url,service,opts),actors={};
let passed=0;
const ok=async(name,fn)=>{await fn();passed++;console.log('PASS '+name);};
const good=(r,n)=>{assert.ok(!r.error,'unexpected API error '+(r.error?.code||''));if(n!==undefined)assert.equal(r.data.length,n);return r.data;};
const denied=r=>{assert.ok((r.error&&['42501','PGRST301','PGRST302','PGRST303'].includes(r.error.code))||(!r.error&&Array.isArray(r.data)&&r.data.length===0),'expected authorization denial, got '+(r.error?.code||'rows'));};
const scalar=(r,v)=>{assert.ok(!r.error,r.error?.code);assert.equal(r.data,v);};
const snapshot=table=>sql("select md5(coalesce(string_agg(to_jsonb(t)::text,E'\\n' order by to_jsonb(t)::text collate \"C\"),'')) from public."+table+" t;");
const unchanged=async(table,fn,check=denied)=>{const before=snapshot(table);const r=await fn();assert.equal(snapshot(table),before,'denied write changed '+table);check(r);};
const noMemberInsertDenied=r=>{if(r.error?.code==='P0001'){assert.equal(r.error.message,'Select confirmed match teams and players from those teams');console.log('Nonmember INSERT rejected by invoker validation trigger before RLS WITH CHECK');}else denied(r);};
const qid=id=>lit(id)+'::uuid';
const readRow=id=>json("select to_jsonb(t) from public.ttr_reviews t where id="+qid(id)+";");
const role=(a,r)=>sql("update public.profiles set role="+lit(r)+" where user_id="+qid(a.id)+";");
const payload={competition_id:'synthetic-cup',match_id:1,umpire_id:1,assistant_umpire_id:2,challenger_id:1,subject_player_id:2,challenge_target:'official',calling_official:'U',discipline:'MS',challenge_type_id:4,decision_id:41,outcome:'successful',measured_angle:38,notes:'RBAC API fixture'};
const clients=[];
async function provision(name,email,profile,existing){
 const password=randomBytes(24).toString('hex')+'Aa1!';
 let id;
 if(existing){id=sql("select id from auth.users where email="+lit(email)+";");assert.match(id,/^[0-9a-f-]{36}$/i);const r=await root.auth.admin.updateUserById(id,{password});assert.ok(!r.error,'reset local synthetic password');}
 else{const r=await root.auth.admin.createUser({email,password,email_confirm:true});assert.ok(!r.error,'create local synthetic account');id=r.data.user.id;assert.match(id,/^[0-9a-f-]{36}$/i);}
 if(profile){if(existing)role({id},profile);else sql("insert into public.profiles(user_id,role) values ("+qid(id)+","+lit(profile)+");");}
 const c=createClient(url,key,opts);clients.push(c);const r=await c.auth.signInWithPassword({email,password});assert.ok(!r.error,'actual JWT login');assert.ok(r.data.session.access_token);
 const a={name,c,id,profile,email};actors[name]=a;return a;
}
try{
 assert.equal(sql("select count(*) from public.profiles where role='match_official';"),'3');
 const owner=await provision('owner','admin@example.test','admin',true);
 const m1=await provision('mo1','match-official@example.test','match_official',true);
 const m2=await provision('mo2','match-official2@example.test','match_official',true);
 const obs=await provision('observer','observer@example.test','observer',true);
 const adm=await provision('admin2','admin2@example.test','admin',false);
 const none=await provision('no-profile','no-profile@example.test',null,false);
 const guest={name:'anon',c:createClient(url,key,opts)};clients.push(guest.c);
 const members=[owner,adm,m1,m2,obs],writers=[owner,adm,m1,m2],all=[...members,none,guest];
 assert.equal(sql('select count(*) from auth.users;'),'6');
 assert.equal(sql("select string_agg(role||':'||n,',' order by role) from (select role,count(*) n from public.profiles group by role) s;"),'admin:2,match_official:2,observer:1');
 await ok('D01 six real identities and five profiles',async()=>{for(const a of members){const r=good(await a.c.from('profiles').select('role').eq('user_id',a.id),1);assert.equal(r[0].role,a.profile);}good(await none.c.from('profiles').select('role'),0);});
 const tables=['challenge_types','competition_entries','competitions','officials','players','review_decisions','team_matches','teams','ttr_reviews','ttr_sheet_observations','ttr_sheet_snapshots','ttr_supplemental_reviews','ttr_analytics_observations','ttr_analytics_angle_observations','ttr_supplemental_angles_available'];
 for(const a of all)await ok('D02 read matrix '+a.name,async()=>{for(const t of tables){const r=await a.c.from(t).select('*');if(members.includes(a)){const n=Number(sql('select count(*) from public.'+t+';'));good(r,n);assert.ok(n>0);}else denied(r);}});
 const legacy={};for(const a of [owner,m1,m2,obs])legacy[a.name]=sql('select id from public.ttr_reviews where created_by='+qid(a.id)+' order by id limit 1;');
 const fresh={};
 for(const a of all)await ok('D03 create '+a.name,async()=>{const id=randomUUID();const body={...payload,id};if(writers.includes(a)){const r=good(await a.c.from('ttr_reviews').insert(body).select(),1)[0];assert.equal(r.id,id);assert.equal(r.created_by,a.id);assert.equal(r.updated_by,a.id);fresh[a.name]=id;}else {if(a===none){scalar(await a.c.rpc('ttr_can_write_reviews'),false);good(await a.c.from('team_matches').select('id').eq('id',1),0);}await unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').insert(body).select(),a===none?noMemberInsertDenied:denied);}});
 for(const a of all)for(const target of [owner,adm,m1,m2,obs])await ok('D04 update '+a.name+' -> '+target.name,async()=>{
  const id=target===obs?legacy.observer:fresh[target.name];const allowed=a===owner||a===adm||((a===m1||a===m2)&&a===target);
  const body={notes:'edit '+a.name+' '+target.name};if(allowed){const before=readRow(id);const r=good(await a.c.from('ttr_reviews').update(body).eq('id',id).select(),1)[0];assert.equal(r.notes,body.notes);assert.equal(r.created_by,before.created_by);assert.equal(r.created_at,before.created_at);assert.equal(r.updated_by,a.id);}else await unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').update(body).eq('id',id).select());
 });
 for(const a of writers)for(const field of ['id','created_by','created_at'])await ok('D05 immutable '+a.name+' '+field,async()=>{
  const id=fresh[a.name];const value=field==='id'?randomUUID():field==='created_by'?(a===owner?m1.id:owner.id):'2000-01-01T00:00:00Z';
  await unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').update({[field]:value}).eq('id',id).select());
 });
 for(const a of [owner,adm,m1,m2])await ok('D06 insert audit overwrite '+a.name,async()=>{
  const id=randomUUID();const r=good(await a.c.from('ttr_reviews').insert({...payload,id,created_by:obs.id,created_at:'2000-01-01T00:00:00Z',updated_by:obs.id,updated_at:'2000-01-01T00:00:00Z'}).select(),1)[0];
  assert.equal(r.created_by,a.id);assert.equal(r.updated_by,a.id);assert.notEqual(r.created_at.slice(0,4),'2000');assert.notEqual(r.updated_at.slice(0,4),'2000');
 });
 for(const a of all)await ok('D07 delete '+a.name,async()=>{
  const id=randomUUID();good(await m1.c.from('ttr_reviews').insert({...payload,id}).select(),1);
  if(a===owner||a===adm){good(await a.c.from('ttr_reviews').delete().eq('id',id).select(),1);assert.equal(sql('select count(*) from public.ttr_reviews where id='+qid(id)+';'),'0');}
  else {await unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').delete().eq('id',id).select());good(await owner.c.from('ttr_reviews').delete().eq('id',id).select(),1);}
 });
 for(const a of [owner,adm,m1,m2,obs])await ok('D07 own delete '+a.name,async()=>{const id=a===obs?legacy.observer:fresh[a.name];if(a===owner||a===adm){const temp=randomUUID();good(await a.c.from('ttr_reviews').insert({...payload,id:temp}).select(),1);good(await a.c.from('ttr_reviews').delete().eq('id',temp).select(),1);assert.equal(sql('select count(*) from public.ttr_reviews where id='+qid(temp)+';'),'0');}else await unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').delete().eq('id',id).select());});
 for(const a of [m1,m2,obs,none,guest])await ok('D08 foreign delete '+a.name,async()=>unchanged('ttr_reviews',()=>a.c.from('ttr_reviews').delete().eq('id',fresh.owner).select()));
 for(const a of all)await ok('D09 role escalation '+a.name,async()=>{
  const target=a.id||obs.id;
  await unchanged('profiles',()=>a.c.from('profiles').update({role:'admin'}).eq('user_id',target).select());
  await unchanged('profiles',()=>a.c.from('profiles').update({role:'admin'}).eq('user_id',m1.id).select());
  await unchanged('profiles',()=>a.c.from('profiles').upsert({user_id:target,role:'admin'}).select());
  await unchanged('profiles',()=>a.c.from('profiles').delete().eq('user_id',m1.id).select());
 });
 for(const a of all)await ok('D10 reference and schedule writes '+a.name,async()=>{
  const admin=a===owner||a===adm;const marker='test-'+a.name;
  const schedule=()=>a.c.from('team_matches').update({time_qualifier:marker}).eq('id',1).select();
  const ref=()=>a.c.from('teams').update({name:marker}).eq('code','AAA').select();
  if(admin){good(await schedule(),1);good(await ref(),1);}else{await unchanged('team_matches',schedule);await unchanged('teams',ref);}
 });
 for(const a of all)await ok('D11 protected snapshots and audit writes '+a.name,async()=>{
  await unchanged('ttr_sheet_snapshots',()=>a.c.from('ttr_sheet_snapshots').update({source_scope:'forbidden'}).eq('id',1).select());
  await unchanged('ttr_sheet_observations',()=>a.c.from('ttr_sheet_observations').delete().eq('snapshot_id',1).select());
  await unchanged('ttr_supplemental_reviews',()=>a.c.from('ttr_supplemental_reviews').delete().eq('snapshot_id',1).select());
  await unchanged('login_log',()=>a.c.from('login_log').delete().neq('id',0).select());
 });
 for(const a of all)await ok('D12 owner RPC and audit read '+a.name,async()=>{
  const rpc=await a.c.rpc('ttr_can_view_login_log');const log=await a.c.from('login_log').select('id');
  if(a===guest){assert.ok(rpc.error);denied(log);}
  else{scalar(rpc,a===owner);if(a===owner)assert.ok(good(log).length>=4);else good(log,0);}
 });
 await ok('D13 owner entitlement independent of role, membership mandatory',async()=>{
  role(owner,'observer');scalar(await owner.c.rpc('ttr_can_view_login_log'),true);assert.ok(good(await owner.c.from('login_log').select('id')).length>=4);
  await unchanged('ttr_reviews',()=>owner.c.from('ttr_reviews').insert({...payload,id:randomUUID()}).select());
  sql('delete from public.profiles where user_id='+qid(owner.id)+';');scalar(await owner.c.rpc('ttr_can_view_login_log'),false);good(await owner.c.from('login_log').select('id'),0);
  sql("insert into public.profiles values ("+qid(owner.id)+",'admin');");
 });
 await ok('D14 live downgrade and promotion with unchanged JWT',async()=>{
  const before=(await m1.c.auth.getSession()).data.session.access_token;
  role(m1,'observer');scalar(await m1.c.rpc('ttr_can_write_reviews'),false);
  await unchanged('ttr_reviews',()=>m1.c.from('ttr_reviews').update({notes:'downgraded'}).eq('id',fresh.mo1).select());
  await unchanged('ttr_reviews',()=>m1.c.from('ttr_reviews').insert({...payload,id:randomUUID()}).select());
  role(m1,'match_official');scalar(await m1.c.rpc('ttr_can_write_reviews'),true);
  good(await m1.c.from('ttr_reviews').update({notes:'restored role'}).eq('id',fresh.mo1).select(),1);
  assert.equal((await m1.c.auth.getSession()).data.session.access_token,before);
 });
 await ok('D15 mixed own/foreign bulk update',async()=>{
  const foreign=readRow(fresh.owner);
  const r=good(await m1.c.from('ttr_reviews').update({notes:'mixed own only'}).in('id',[fresh.mo1,fresh.owner]).select(),1);
  assert.equal(r[0].id,fresh.mo1);assert.deepEqual(readRow(fresh.owner),foreign);
 });
 await ok('D16 raw HTTP authenticated bypass and invalid JWT',async()=>{
  const token=(await obs.c.auth.getSession()).data.session.access_token;
  const before=snapshot('ttr_reviews');
  for(const jwt of [token,'not-a-valid-jwt']){
   const r=await fetch(url+'/rest/v1/ttr_reviews?id=eq.'+fresh.owner,{method:'PATCH',headers:{apikey:key,Authorization:'Bearer '+jwt,'Content-Type':'application/json',Prefer:'return=representation'},body:JSON.stringify({notes:'raw forbidden'})});
   if(r.ok)assert.deepEqual(await r.json(),[]);else assert.ok([401,403].includes(r.status));
  }assert.equal(snapshot('ttr_reviews'),before);
 });
 await ok('D17 upsert cannot bypass ownership or observer restriction',async()=>{
  const before=readRow(fresh.owner);
  await unchanged('ttr_reviews',()=>m1.c.from('ttr_reviews').upsert({...payload,id:fresh.owner}).select());
  await unchanged('ttr_reviews',()=>obs.c.from('ttr_reviews').upsert({...payload,id:legacy.observer}).select());
  assert.deepEqual(readRow(fresh.owner),before);
 });
 await ok('D18 audit logging actual sessions and role snapshot',async()=>{
  for(const a of members){assert.ok(!(await a.c.rpc('ttr_log_login')).error);const n=sql('select count(*) from public.login_log;');assert.ok(!(await a.c.rpc('ttr_log_login')).error);assert.equal(sql('select count(*) from public.login_log;'),n);}
  const before=snapshot('login_log');assert.ok((await none.c.rpc('ttr_log_login')).error);assert.equal(snapshot('login_log'),before);
 });
 assert.equal(passed,117,'complete planned matrix');
 console.log('REAL API RBAC PASS '+passed+' cases');
}finally{for(const c of clients){await c.removeAllChannels();await c.auth.signOut();}}
