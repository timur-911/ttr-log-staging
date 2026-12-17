import assert from 'node:assert/strict';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {createClient} from '@supabase/supabase-js';
const cfg=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
assert.equal(cfg.API_URL,'http://127.0.0.1:54321');
assert.equal(cfg.DB_URL,'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const names=execFileSync('docker',['ps','--format','{{.Names}}'],{encoding:'utf8'}).trim().split('\n').filter(n=>n.startsWith('supabase_db_'));
assert.deepEqual(names,['supabase_db_ttr-isolated-supabase']);
const psql=['exec','-i',names[0],'psql','-X','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-At'];
const sql=q=>execFileSync('docker',psql,{input:q,encoding:'utf8'}).trim();
const count=(q,n)=>assert.equal(Number(sql(q)),n,q);
count('select count(*) from public.profiles;',0);
count('select count(*) from auth.users;',0);
const options={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const url=cfg.API_URL,anon=cfg.ANON_KEY||cfg.PUBLISHABLE_KEY,service=cfg.SERVICE_ROLE_KEY||cfg.SECRET_KEY;
assert.ok(anon&&service);
const root=createClient(url,service,options),clients=[];
const accounts=[['admin@example.test','admin'],['match-official@example.test','observer'],['match-official2@example.test','observer'],['observer@example.test','observer']];
try{
 for(const [email,role] of accounts){
  const password=randomBytes(24).toString('hex')+'Aa1!';
  const r=await root.auth.admin.createUser({email,password,email_confirm:true});assert.ok(!r.error,'Auth provisioning');const id=r.data.user.id;assert.match(id,/^[0-9a-f-]{36}$/i);
  sql("insert into public.profiles(user_id,role) values ('"+id+"','"+role+"');");
  const c=createClient(url,anon,options);clients.push({c,id,email,role});
  const login=await c.auth.signInWithPassword({email,password});assert.ok(!login.error,'Auth login');assert.ok(login.data.session.access_token);
  const profile=await c.from('profiles').select('role').eq('user_id',id).single();assert.ok(!profile.error);assert.equal(profile.data.role,role);
  const log=await c.rpc('ttr_log_login');assert.ok(!log.error,'login RPC');const repeat=await c.rpc('ttr_log_login');assert.ok(!repeat.error,'idempotent login RPC');
 }
 count("select count(*) from public.profiles where role='admin';",1);count("select count(*) from public.profiles where role='observer';",3);count('select count(*) from auth.users;',4);count('select count(*) from public.login_log;',4);
 console.log('PASS S01 real Auth 4 accounts, initial 1 admin + 3 observer; login audit idempotency');
 sql(fs.readFileSync(process.argv[3],'utf8'));
 const base={competition_id:'synthetic-cup',match_id:1,umpire_id:1,assistant_umpire_id:2,challenger_id:1,subject_player_id:2,challenge_target:'official',calling_official:'U',discipline:'MS',game_number:1,score_a:3,score_b:4};
 const rows=[
 {challenge_type_id:4,decision_id:41,outcome:'successful',measured_angle:37},
 {challenge_type_id:4,decision_id:42,outcome:'unsuccessful',measured_angle:20},
 {challenge_type_id:4,decision_id:43,outcome:'inconclusive',measured_angle:31},
 {challenge_type_id:3,decision_id:31,outcome:'successful',measured_height:10},
 {challenge_type_id:5,decision_id:52,outcome:'unsuccessful',minimum_ball_visibility:70,visibility_aspect:'minimum'},
 {challenge_type_id:5,decision_id:51,outcome:'successful',ball_strike_visibility:40,visibility_aspect:'strike'},
 {challenge_type_id:4,decision_id:41,outcome:'successful',measured_angle:33,challenge_target:'opponent',calling_official:null},
 {challenge_type_id:1,decision_id:12,outcome:'unsuccessful'}
 ];
 for(let i=0;i<rows.length;i++){const a=clients[i%4];const r=await a.c.from('ttr_reviews').insert({...base,...rows[i],notes:'Synthetic case '+(i+1)}).select().single();assert.ok(!r.error,'native review '+(i+1)+': '+(r.error?.code||''));assert.equal(r.data.created_by,a.id);assert.equal(r.data.updated_by,a.id);assert.ok(r.data.report_category);}
 count('select count(*) from public.ttr_reviews;',8);count('select count(distinct created_by) from public.ttr_reviews;',4);
 count('select count(*) from (select created_by from public.ttr_reviews group by created_by having count(*)=2) s;',4);
 const invalid=await clients[0].c.from('ttr_reviews').insert({...base,...rows[0],subject_player_id:5});assert.ok(invalid.error,'reject player outside match');
 const badDecision=await clients[0].c.from('ttr_reviews').insert({...base,...rows[0],decision_id:43});assert.ok(badDecision.error,'reject decision mismatch');
 const pending=await clients[0].c.from('ttr_reviews').insert({...base,...rows[0],match_id:3});assert.ok(pending.error,'reject unconfirmed match');
 count('select count(*) from public.ttr_reviews;',8);console.log('PASS S02 native reviews, audit ownership, integrity rejection');
 count('select count(*) from public.ttr_supplemental_angles_available;',2);
 assert.equal(sql("select string_agg(source_cell,',' order by source_cell) from public.ttr_supplemental_angles_available;"),'A3,A6');
 count('select count(*) from public.ttr_analytics_angle_observations;',6);
 count('select count(*) from public.ttr_analytics_observations;',10);
 count("select count(*) from public.ttr_analytics_observations where data_source='Google Sheets';",2);
 count("select count(*) from public.ttr_analytics_angle_observations where measured_legal;",3);
 count("select count(*) from public.ttr_analytics_observations where report_category='Inconclusive';",1);
 for(const a of clients){for(const [table,n] of [['ttr_reviews',8],['ttr_analytics_angle_observations',6],['ttr_analytics_observations',10]]){const r=await a.c.from(table).select('*');assert.ok(!r.error,table);assert.equal(r.data.length,n);}}
 const o=await clients[0].c.from('login_log').select('id');assert.ok(!o.error);assert.equal(o.data.length,4);
 const non=await clients[1].c.from('login_log').select('id');assert.ok(!non.error);assert.equal(non.data.length,0);
 const unauth=await createClient(url,anon,options).from('ttr_analytics_observations').select('*');assert.ok(unauth.error||unauth.data?.length===0);
 console.log('PASS S03 analytics dedup, latest snapshot, pending and inconclusive treatment, legal angle and member reads');
 console.log('PASS S04 owner audit / nonowner and anon denial');
 console.log('SYNTHETIC DATASET PASS 4/4');
}finally{for(const a of clients){await a.c.removeAllChannels();await a.c.auth.signOut();}}
