'use strict';
(function(){
const prefix='ttr-staging-v2:', competition_id='chengdu-2026';
const get=(k,f)=>{try{return JSON.parse(localStorage.getItem(prefix+k))??f}catch{return f}};
const set=(k,v)=>localStorage.setItem(prefix+k,JSON.stringify(v));
const teams=[{code:'AAA',name:'Demo Team Alpha'},{code:'BBB',name:'Demo Team Beta'},{code:'CCC',name:'Demo Team Gamma'},{code:'DDD',name:'Demo Team Delta'}];
const players=teams.flatMap((t,i)=>[0,1,2,3].map((j)=>({id:i*4+j+1,name:'Demo '+t.code+' Player '+(j+1),sex:j<2?'M':'F'})));
const entries=players.map(p=>({competition_id,player_id:p.id,team_code:teams[Math.floor((p.id-1)/4)].code}));
const officials=Array.from({length:6},(_,i)=>({id:i+1,name:'Demo Official '+(i+1),association_code:'ZZZ'}));
const matches=Array.from({length:8},(_,i)=>({id:i+1,competition_id,match_date:'2026-12-0'+(1+Math.floor(i/2)),scheduled_time:'14:00:00',table_number:i%2+1,team_a:teams[i%2*2].code,team_b:teams[i%2*2+1].code,umpire_id:i%6+1,assistant_umpire_id:(i+1)%6+1,stage:'Demo stage',session_number:1}));
const labels={1:'Edge Ball',2:'Touching the Net',3:'Service Toss Height',4:'Service Toss Angle',5:'Service Hidden',6:'Service Toss Below the Playing Surface',7:'Service Toss Inside the End Line',8:'Obstruction',9:'Double Bounce',10:'Service Centre Line'};
const types=Object.entries(labels).map(([id,label])=>({id:+id,label,service_related:[3,4,5,6,7,10].includes(+id)}));
const decisions=types.flatMap(t=>[{id:t.id*10+1,challenge_type_id:t.id,label:t.id===5?'Service fault, ball hidden':t.id===3||t.id===4?'Service fault':'Fault'},{id:t.id*10+2,challenge_type_id:t.id,label:t.id===5?'Service legal, ball not hidden':t.id===3||t.id===4?'Service legal':'Legal'},{id:t.id*10+3,challenge_type_id:t.id,label:'Inconclusive',inconclusive:true}]);
function category(r){return r.outcome==='inconclusive'?'Inconclusive':r.challenge_target==='opponent'?(r.outcome==='successful'?'Challenging opponent correct':'Challenging opponent NOT correct'):(r.outcome==='successful'?'U/AU call NOT correct':'U/AU call correct')}
const seed=Array.from({length:32},(_,i)=>{const m=matches[i%8],t=[4,3,5,1][Math.floor(i/8)],fault=i%3===0,outcome=fault?'unsuccessful':'successful',p=entries.find(e=>e.team_code===m.team_a).player_id;const r={id:'00000000-0000-4000-8000-'+String(i+1).padStart(12,'0'),competition_id,match_id:m.id,umpire_id:m.umpire_id,assistant_umpire_id:m.assistant_umpire_id,individual_match_number:1,discipline:'MS',challenger_id:p,subject_player_id:p,challenge_type_id:t,decision_id:t*10+(fault?1:2),challenge_target:'official',calling_official:i%2?'AU':'U',outcome,measured_angle:t===4?(fault?34+i/10:22+i/10):null,measured_height:t===3?(fault?13:19):null,visibility_aspect:t===5?'minimum':null,minimum_ball_visibility:t===5?(fault?0:65):null,ball_strike_visibility:null,created_by:['demo-admin','demo-admin2','demo-match-official','demo-match-official2','demo-observer'][i%5],updated_by:['demo-admin','demo-admin2','demo-match-official','demo-match-official2','demo-observer'][i%5],created_at:m.match_date+'T06:00:00Z',updated_at:m.match_date+'T06:00:00Z'};r.report_category=category(r);return r});

// Independent synthetic backend; not a security boundary.
const accounts=Object.freeze([
 {id:'demo-admin',email:'admin@example.test',role:'admin',owner:true},
 {id:'demo-admin2',email:'admin2@example.test',role:'admin',owner:false},
 {id:'demo-match-official',email:'match-official@example.test',role:'match_official',owner:false},
 {id:'demo-match-official2',email:'match-official2@example.test',role:'match_official',owner:false},
 {id:'demo-observer',email:'observer@example.test',role:'observer',owner:false}
].map(Object.freeze));
const validRoles=['admin','match_official','observer'];
const session=()=>{const s=get('session',null);return s&&accounts.some(a=>a.id===s.user?.id&&a.email===s.user?.email)?s:null;};
const profiles=()=>get('profiles',accounts.map(a=>({user_id:a.id,role:a.role})));
const actor=()=>{const s=session();return s?profiles().find(p=>p.user_id===s.user.id&&validRoles.includes(p.role)):null;};
const admin=()=>actor()?.role==='admin';
const writer=()=>['admin','match_official'].includes(actor()?.role);
const owner=()=>!!actor()&&accounts.some(a=>a.id===actor().user_id&&a.owner);
const reviews=()=>get('reviews',seed.map(r=>({...r})));
const schedule=()=>get('matches',matches.map(r=>({...r})));
const refs={teams,players,competition_entries:entries,officials,challenge_types:types,review_decisions:decisions,competitions:[{id:competition_id,name:'Synthetic Chengdu'}]};
const keyFor=t=>t==='ttr_reviews'?'reviews':t==='team_matches'?'matches':'ref:'+t;
const reference=t=>get(keyFor(t),refs[t]||[]);
const observations=()=>reviews().map(r=>{const m=schedule().find(x=>x.id===r.match_id)||{},p=reference('players').find(x=>x.id===r.challenger_id),s=reference('players').find(x=>x.id===r.subject_player_id),o=reference('officials').find(x=>x.id===(r.calling_official==='AU'?r.assistant_umpire_id:r.umpire_id));return {...r,observation_key:r.id,challenge_outcome:r.outcome,match_date:m.match_date,table_number:m.table_number,team_a:m.team_a,team_b:m.team_b,calling_official:o?.name,calling_role:r.calling_official,caller_id:o?.id,challenger_name:p?.name,subject_name:s?.name,challenger_team:reference('competition_entries').find(e=>e.player_id===p?.id)?.team_code,subject_team:reference('competition_entries').find(e=>e.player_id===s?.id)?.team_code,server_player_name:s?.name,server_team_code:reference('competition_entries').find(e=>e.player_id===s?.id)?.team_code,reported_call_result:r.report_category,recorded_at:r.created_at,data_source:'Synthetic demo',player_link_status:'linked'};});
const writableRefs=new Set([...Object.keys(refs),'team_matches']);
const tables=new Set([...writableRefs,'profiles','login_log','ttr_reviews','ttr_sheet_observations','ttr_sheet_snapshots','ttr_supplemental_reviews','ttr_analytics_observations','ttr_analytics_angle_observations','ttr_supplemental_angles_available']);
const clone=x=>JSON.parse(JSON.stringify(x));
function read(t){
 if(t==='profiles')return admin()?profiles():profiles().filter(p=>p.user_id===session()?.user.id);
 if(t==='login_log')return owner()?get('log',[]):[];
 if(!actor())return [];
 if(t==='ttr_reviews')return reviews();
 if(t==='team_matches')return schedule();
 if(t==='ttr_analytics_observations')return observations();
 if(t==='ttr_analytics_angle_observations'||t==='ttr_supplemental_angles_available')return observations().filter(x=>x.challenge_type_id===4);
 return reference(t);
}
const fail=(message,code='42501')=>({data:null,error:{message,code}});
const ok=data=>({data,error:null});
const listeners=new Set();
function emit(event,s){for(const cb of listeners)try{cb(event,s);}catch{console.warn('Demo auth listener failed');}}
const changeListeners=new Set();
function changed(t){for(const c of changeListeners)if(c.table===t)queueMicrotask(()=>{if(changeListeners.has(c)&&actor())c.cb({table:t});});}
function validateReview(r){
 const m=schedule().find(m=>m.id===r.match_id&&m.competition_id===r.competition_id),c=reference('competition_entries').find(e=>e.competition_id===r.competition_id&&e.player_id===r.challenger_id),s=reference('competition_entries').find(e=>e.competition_id===r.competition_id&&e.player_id===r.subject_player_id);
 if(!m?.team_a||!m?.team_b||!c||!s||![m.team_a,m.team_b].includes(c.team_code)||![m.team_a,m.team_b].includes(s.team_code))return 'Select confirmed match teams and players from those teams';
 if(r.challenge_target==='opponent'&&c.team_code===s.team_code)return 'Opponent must belong to opposing team';
 const d=reference('review_decisions').find(d=>d.id===r.decision_id&&d.challenge_type_id===r.challenge_type_id);
 if(!d||Boolean(d.inconclusive)!==(r.outcome==='inconclusive'))return 'Decision and outcome do not agree';
 return null;
}
// Imported schedules (csdm_api on the real site): synthetic crews, no real people.
const importedOfficials=['Demo Umpire Aldan','Demo Umpire Berik','Demo Umpire Chen','Demo Umpire Dita','Demo Umpire Emre','Demo Umpire Farah','Demo Umpire Goran','Demo Umpire Hana','Demo Umpire Ivo','Demo Umpire Jun','Demo Umpire Kemal','Demo Umpire Lina'].map((name,i)=>({name,association:['AAA','BBB','CCC','DDD','ZZZ'][i%5]}));
const importedDuties=(dates,times,tables)=>dates.flatMap((date,d)=>[...times.flatMap((time,t)=>Array.from({length:tables},(_,k)=>{const p=i=>importedOfficials[(d*5+t*tables*3+k*3+i)%importedOfficials.length],pair=[['AAA','BBB'],['CCC','DDD'],['AAA','CCC'],['BBB','DDD']][(d+t+k)%4].join('-');return {code:date+'-'+time+'-'+(k+1),date,time,kind:'table_crew',place:{kind:'table',label:'Table '+(k+1),table_number:k+1},match:d===dates.length-1&&t===times.length-1?null:{tie:pair,round:d===dates.length-1?'Semifinal':'Group '+(k%2+1)},crew:[{role:'U',...p(0)},{role:'AU',...p(1)},...(k%2?[]:[{role:'RESERVE',...p(2)}])]};})),{date,time:times[0],kind:'call_area',place:{kind:'area',label:'Call area',table_number:null},match:null,crew:[{role:'CALL_AREA',...importedOfficials[(d*5+11)%importedOfficials.length]}]}]);
const imported=[
 {id:'demo-cup',name:'Demo Team Cup 2026',starts_on:'2026-12-01',ends_on:'2026-12-03',timezone:'Asia/Shanghai',updated_at:'2026-11-30T08:00:00Z',published:true,duties:importedDuties(['2026-12-01','2026-12-02','2026-12-03'],['10:00','14:00','18:30'],4)},
 {id:'demo-open',name:'Demo Open 2025',starts_on:'2025-10-11',ends_on:'2025-10-12',timezone:'Asia/Kolkata',updated_at:'2025-10-10T08:00:00Z',published:false,duties:importedDuties(['2025-10-11','2025-10-12'],['11:00','17:00'],2)}
];
const importedPublished=()=>({...Object.fromEntries(imported.map(x=>[x.id,x.published])),...get('schedule-published',{})});
const demoPeople={'demo-admin':'a5f52d14c3fc8186621560096e5d59e6244a40efd78c497223a37d64a98103e3','demo-admin2':'02e5006e487986793488a3fa4cc44bb4a1eed16f5a573b1e371f82f7f1a3a81d','demo-match-official':'b6143acaa4607f993405c4eb666c0cb69b8638c101b13680e26ad819ef875725','demo-match-official2':'2a7f03a36735fb0724a05b358dc8182f9c22101c4e74d55bec083ecf1563e653'};
function importedRpc(name,args={}){
 const no=(code,message)=>ok({status:'ERROR',code,message});
 if(!session()||!actor())return no('V12_AUTH_DENIED','Sign in with a site role');
 const flags=importedPublished(),view=({duties,...x})=>({...x,published:flags[x.id]}),seen=x=>flags[x.id]||admin();
 if(name==='schedules')return ok(clone(imported.filter(seen).map(x=>{const {updated_at,...r}=view(x);return r;})));
 const x=imported.find(i=>i.id===args.competition);
 const entered=get('entered-matches',{}),slot=d=>{const e=d.code&&entered[x.id+'|'+d.code];return e?{...d,match:{...d.match,tie:e.tie},entered:{at:e.at,person:e.person,role:e.role}}:{...d,entered:null};};
 if(name==='schedule')return x&&seen(x)?ok(clone({...view(x),can_enter:writer(),duties:x.duties.map(slot)})):no('NOT_FOUND','No published schedule for this tournament');
 if(name==='enter_match'){
  if(!writer())return no('V12_AUTH_DENIED','Teams are entered by administrators and match officials');
  const d=x&&seen(x)&&x.duties.find(d=>d.code===args.duty);if(!d)return no('NOT_FOUND','This table and time is no longer in the schedule');
  const tie=args.tie?String(args.tie).replace(/\s/g,'').toUpperCase():null,now=slot(d).match?.tie||null;
  if(tie&&(!/^[A-Z]{3}\d?-[A-Z]{3}\d?$/.test(tie)||tie.split('-')[0]===tie.split('-')[1]))return no('V01_BAD_SCOPE','Enter two different team codes, such as JPN and KOR');
  if(now!==(args.seen||null))return no('V11_STALE_PLAN','The teams here have just been changed to '+(now||'not known')+'; check them and try again');
  const key=x.id+'|'+d.code;if(!tie)delete entered[key];else if(tie!==now)entered[key]={tie,at:new Date().toISOString(),role:actor().role,person:demoPeople[actor().user_id]||null};
  set('entered-matches',entered);return ok({duty:d.code,tie:slot(d).match?.tie||null});
 }
 if(name==='publish_schedule'){if(!admin())return no('V12_AUTH_DENIED','Administrators only');if(!x)return no('NOT_FOUND','No such schedule');set('schedule-published',{...get('schedule-published',{}),[x.id]:args.published===true});return ok({status:'OK',id:x.id,published:args.published===true});}
 return fail('Unknown demo RPC','PGRST202');
}
class Query{
 constructor(t){this.t=t;this.filters=[];this.sorts=[];this.start=0;this.end=Infinity;this.mode='select';this.returning=false;}
 select(){this.returning=true;return this;}
 eq(k,v){this.filters.push(r=>r[k]===v);return this;} in(k,v){this.filters.push(r=>v.includes(r[k]));return this;} is(k,v){this.filters.push(r=>r[k]==null&&v==null||r[k]===v);return this;}
 order(k,o={}){this.sorts.push([k,o.ascending!==false]);return this;} range(a,b){this.start=a;this.end=b+1;return this;} limit(n){this.end=n;return this;}
 single(){this.one='single';return this;} maybeSingle(){this.one='maybe';return this;}
 insert(r){this.mode='insert';this.patch=r;return this;} update(r){this.mode='update';this.patch=r;return this;} delete(){this.mode='delete';return this;}
 upsert(){this.mode='unsupported';return this;}
 then(resolve,reject){return Promise.resolve().then(()=>this.run()).then(resolve,reject);}
 run(){
  if(!tables.has(this.t))return fail('Unknown demo table','42P01');
  if(!session())return fail('Demo sign-in required');
  const t=this.t,review=t==='ttr_reviews',select=this.mode==='select',filter=r=>this.filters.every(fn=>fn(r));
  if(!select&&!review&&!writableRefs.has(t))return fail('Demo write denied');
  if(this.mode==='unsupported')return fail('Unsupported demo operation','0A000');
  let a=clone(read(t)),result=a.filter(filter);
  if(!select){
   if(!actor())return fail('Demo profile required');
   const now=new Date().toISOString(),uid=actor().user_id;
   if(this.mode==='insert'){
    if(review?!writer():!admin())return fail('Demo insert denied');
    const rows=Array.isArray(this.patch)?this.patch:[this.patch];result=[];
    for(const patch of rows){
     const r={...patch};
     if(review){r.id=r.id||crypto.randomUUID();r.created_by=uid;r.created_at=now;r.updated_by=uid;r.updated_at=now;const invalid=validateReview(r);if(invalid)return fail(invalid,'P0001');r.report_category=category(r);}
     else if(t==='team_matches'&&r.id==null)r.id=Math.max(0,...a.map(x=>x.id))+1;
     const keys=t==='teams'?['code']:t==='competition_entries'?['competition_id','player_id']:['id'];
     if(keys.some(k=>r[k]==null))return fail('Missing demo primary key','23502');
     if(a.some(x=>keys.every(k=>x[k]===r[k])))return fail('Duplicate','23505');
     a.push(r);result.push(r);
    }
   }else{
    const allowed=r=>review?(this.mode==='delete'?admin():admin()||writer()&&r.created_by===uid):admin();
    result=result.filter(allowed);
    if(this.mode==='update'){
     for(const r of result){
      if(review&&['id','created_by','created_at'].some(k=>Object.hasOwn(this.patch,k)&&this.patch[k]!==r[k]))return fail('Review identity fields are immutable');
      const next={...r,...this.patch};
      if(review){next.updated_at=now;next.updated_by=uid;const invalid=validateReview(next);if(invalid)return fail(invalid,'P0001');next.report_category=category(next);}
      Object.assign(r,next);
     }
    }else if(this.mode==='delete'){const remove=new Set(result);a=a.filter(r=>!remove.has(r));}
   }
   if(result.length){set(keyFor(t),a);changed(t);}
   if(!this.returning)return ok(null);
  }
  result.sort((a,b)=>{for(const [k,asc] of this.sorts){const n=String(a[k]??'').localeCompare(String(b[k]??''),undefined,{numeric:true});if(n)return asc?n:-n;}return 0;});
  result=result.slice(this.start,this.end);
  if(this.one&&(result.length>1||this.one==='single'&&result.length!==1))return fail('Expected exactly one row','PGRST116');
  return ok(this.one?result[0]||null:result);
 }
}
window.stagingDB={
 from:t=>new Query(t),
 schema:name=>({rpc:async(fn,args)=>name==='csdm_api'?importedRpc(fn,args):fail('Unknown demo schema','PGRST106')}),
 auth:{
  getSession:async()=>ok({session:session()}),
  signInWithPassword:async({email})=>{const a=accounts.find(a=>a.email===String(email).trim().toLowerCase());if(!a)return fail('Use a listed demo email; never enter a real password','invalid_credentials');const s={user:{id:a.id,email:a.email},demoSession:crypto.randomUUID()};set('session',s);emit('SIGNED_IN',s);return ok({session:s});},
  signOut:async()=>{localStorage.removeItem(prefix+'session');emit('SIGNED_OUT',null);return {error:null};},
  onAuthStateChange:cb=>{listeners.add(cb);return {data:{subscription:{unsubscribe:()=>listeners.delete(cb)}}};}
 },
 rpc:async(name)=>{
  if(!session())return fail('Demo sign-in required');
  if(name==='ttr_can_view_login_log')return ok(owner());
  if(name==='ttr_is_member')return ok(Boolean(actor()));
  if(name==='ttr_is_admin')return ok(admin());
  if(name==='ttr_can_write_reviews')return ok(writer());
  if(name==='ttr_log_login'){const s=session(),a=actor();if(!a)return ok(null);const log=get('log',[]);if(!log.some(r=>r.id===s.demoSession)){log.push({id:s.demoSession,email:s.user.email,role:a.role,logged_at:new Date().toISOString()});set('log',log);}return ok(null);}
  return fail('Unknown demo RPC','PGRST202');
 },
 channel:()=>({table:null,cb:null,on(event,filter,cb){this.table=filter.table;this.cb=cb;return this;},subscribe(cb){changeListeners.add(this);cb('SUBSCRIBED');return this;}}),
 removeChannel:async c=>{changeListeners.delete(c);}
};
// Local synthetic test controls, NOT an admin feature or a security boundary.
window.TTRStaging=Object.freeze({
 accounts:()=>accounts.map(a=>({...a})),
 setRole(id,role){if(!accounts.some(a=>a.id===id)||!validRoles.includes(role))throw Error('Invalid fixture account or role');set('profiles',[...profiles().filter(p=>p.user_id!==id),{user_id:id,role}]);},
 removeProfile(id){set('profiles',profiles().filter(p=>p.user_id!==id));},
 reset(){for(let i=localStorage.length-1;i>=0;i--){const k=localStorage.key(i);if(k?.startsWith(prefix))localStorage.removeItem(k);}emit('SIGNED_OUT',null);}
});
if(typeof window.addEventListener==='function')window.addEventListener('storage',e=>{if(e.key===prefix+'session')emit(session()?'SIGNED_IN':'SIGNED_OUT',session());});
})();
