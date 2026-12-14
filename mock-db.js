'use strict';
(function(){
const prefix='ttr-staging-v1:', competition_id='chengdu-2026';
const get=(k,f)=>{try{return JSON.parse(localStorage.getItem(prefix+k))??f}catch{return f}};
const set=(k,v)=>localStorage.setItem(prefix+k,JSON.stringify(v));
const teams=[{code:'AAA',name:'Demo Team Alpha'},{code:'BBB',name:'Demo Team Beta'},{code:'CCC',name:'Demo Team Gamma'},{code:'DDD',name:'Demo Team Delta'}];
const players=teams.flatMap((t,i)=>[0,1,2,3].map((j)=>({id:i*4+j+1,name:'Demo '+t.code+' Player '+(j+1),sex:j<2?'M':'F'})));
const entries=players.map(p=>({competition_id,player_id:p.id,team_code:teams[Math.floor((p.id-1)/4)].code}));
const officials=Array.from({length:6},(_,i)=>({id:i+1,name:'Demo Official '+(i+1),association_code:'ZZZ'}));
const matches=Array.from({length:8},(_,i)=>({id:i+1,competition_id,match_date:'2026-12-0'+(1+Math.floor(i/2)),scheduled_time:'14:00:00',table_number:i%2+1,team_a:teams[i%2*2].code,team_b:teams[i%2*2+1].code,umpire_id:i%6+1,assistant_umpire_id:(i+1)%6+1,stage:'Demo stage',session_number:1}));
const labels={1:'Edge Ball',2:'Net Service',3:'Service Toss Height',4:'Service Toss Angle',5:'Service Hidden',6:'Service Toss',7:'Service Position',8:'Obstruction',9:'Other',10:'Service Free Arm'};
const types=Object.entries(labels).map(([id,label])=>({id:+id,label,service_related:[3,4,5,6,7,10].includes(+id)}));
const decisions=types.flatMap(t=>[{id:t.id*10+1,challenge_type_id:t.id,label:t.id===5?'Service fault, ball hidden':t.id===3||t.id===4?'Service fault':'Fault'},{id:t.id*10+2,challenge_type_id:t.id,label:t.id===5?'Service legal, ball not hidden':t.id===3||t.id===4?'Service legal':'Legal'},{id:t.id*10+3,challenge_type_id:t.id,label:'Inconclusive',inconclusive:true}]);
function category(r){return r.outcome==='inconclusive'?'Inconclusive':r.challenge_target==='opponent'?(r.outcome==='successful'?'Challenging opponent correct':'Challenging opponent NOT correct'):(r.outcome==='successful'?'U/AU call NOT correct':'U/AU call correct')}
const seed=Array.from({length:32},(_,i)=>{const m=matches[i%8],t=[4,3,5,1][Math.floor(i/8)],fault=i%3===0,outcome=fault?'unsuccessful':'successful',p=entries.find(e=>e.team_code===m.team_a).player_id;const r={id:'00000000-0000-4000-8000-'+String(i+1).padStart(12,'0'),competition_id,match_id:m.id,umpire_id:m.umpire_id,assistant_umpire_id:m.assistant_umpire_id,individual_match_number:1,discipline:'MS',challenger_id:p,subject_player_id:p,challenge_type_id:t,decision_id:t*10+(fault?1:2),challenge_target:'official',calling_official:i%2?'AU':'U',outcome,measured_angle:t===4?(fault?34+i/10:22+i/10):null,measured_height:t===3?(fault?13:19):null,visibility_aspect:t===5?'minimum':null,minimum_ball_visibility:t===5?(fault?0:65):null,ball_strike_visibility:null,created_by:'demo-admin',created_at:m.match_date+'T06:00:00Z',updated_at:m.match_date+'T06:00:00Z'};r.report_category=category(r);return r});
const session=()=>get('session',null);
const reviews=()=>get('reviews',seed);
const observations=()=>reviews().map(r=>{const m=get('matches',matches).find(x=>x.id===r.match_id)||{}, p=players.find(x=>x.id===r.challenger_id),s=players.find(x=>x.id===r.subject_player_id),o=officials.find(x=>x.id===(r.calling_official==='AU'?r.assistant_umpire_id:r.umpire_id));return {...r,observation_key:r.id,challenge_outcome:r.outcome,match_date:m.match_date,table_number:m.table_number,team_a:m.team_a,team_b:m.team_b,calling_official:o?.name,calling_role:r.calling_official,caller_id:o?.id,challenger_name:p?.name,subject_name:s?.name,challenger_team:entries.find(e=>e.player_id===p?.id)?.team_code,subject_team:entries.find(e=>e.player_id===s?.id)?.team_code,server_player_name:s?.name,server_team_code:entries.find(e=>e.player_id===s?.id)?.team_code,reported_call_result:r.report_category,recorded_at:r.created_at,data_source:'Synthetic demo',player_link_status:'linked'}});
const read=t=>({teams,players,competition_entries:entries,officials,team_matches:get('matches',matches),challenge_types:types,review_decisions:decisions,ttr_reviews:reviews(),ttr_analytics_observations:observations(),ttr_analytics_angle_observations:observations().filter(x=>x.challenge_type_id===4),profiles:session()?[{user_id:session().user.id,role:session().user.id==='demo-admin'?'admin':'observer'}]:[],login_log:get('log',[])})[t]||[];
class Query{
 constructor(t){this.t=t;this.filters=[];this.sorts=[];this.start=0;this.end=Infinity;this.mode='select'}
 select(){return this} eq(k,v){this.filters.push(r=>r[k]===v);return this} in(k,v){this.filters.push(r=>v.includes(r[k]));return this} is(k,v){this.filters.push(r=>r[k]==null&&v==null||r[k]===v);return this}
 order(k,o={}){this.sorts.push([k,o.ascending!==false]);return this} range(a,b){this.start=a;this.end=b+1;return this} limit(n){this.end=n;return this}
 single(){this.one=true;return this} maybeSingle(){this.one=true;return this}
 insert(r){this.mode='insert';this.patch=r;return this} update(r){this.mode='update';this.patch=r;return this} delete(){this.mode='delete';return this}
 then(resolve,reject){return Promise.resolve().then(()=>this.run()).then(resolve,reject)}
 run(){let a=read(this.t),f=r=>this.filters.every(fn=>fn(r));let result=a.filter(f);if(this.mode!=='select'){
 if(!session()||!['ttr_reviews','team_matches'].includes(this.t))return {data:null,error:{message:'Demo write denied'}};
 const key=this.t==='ttr_reviews'?'reviews':'matches',admin=session().user.id==='demo-admin';
 if(this.t==='team_matches'&&!admin||this.mode==='delete'&&!admin||this.mode==='update'&&!admin&&result.some(r=>r.created_by!==session().user.id))return {data:null,error:{message:'Demo permission denied'}};
 if(this.mode==='insert'){let r={...this.patch};if(this.t==='ttr_reviews'){r.id=r.id||crypto.randomUUID();if(a.some(x=>x.id===r.id))return {error:{code:'23505',message:'Duplicate'}};r.created_by=session().user.id;r.created_at=new Date().toISOString();r.updated_at=r.created_at;r.report_category=category(r)}else r.id=Math.max(0,...a.map(x=>x.id))+1;a.push(r);result=[r]}
 if(this.mode==='update'){result=result.map(r=>{Object.assign(r,this.patch);if(this.t==='ttr_reviews'){r.updated_at=new Date().toISOString();r.report_category=category(r)}return r})}
 if(this.mode==='delete')a=a.filter(r=>!f(r));set(key,a);
 }
 result.sort((a,b)=>{for(const [k,asc] of this.sorts){const n=String(a[k]??'').localeCompare(String(b[k]??''),undefined,{numeric:true});if(n)return asc?n:-n}return 0});result=result.slice(this.start,this.end);return {data:this.one?result[0]||null:result,error:null}
 }
}
window.stagingDB={from:t=>new Query(t),auth:{getSession:async()=>({data:{session:session()},error:null}),signInWithPassword:async({email})=>{if(!['admin@example.test','observer@example.test'].includes(email))return {error:{message:'Use a demo email shown above; never enter a real password.'}};const s={user:{id:email.startsWith('admin')?'demo-admin':'demo-observer',email},demoSession:crypto.randomUUID()};set('session',s);return {data:{session:s},error:null}},signOut:async()=>{localStorage.removeItem(prefix+'session');return {error:null}}},rpc:async(name)=>{const s=session();if(name==='ttr_can_view_login_log')return {data:s?.user.id==='demo-admin',error:null};if(name==='ttr_log_login'&&s){let a=get('log',[]);if(!a.some(r=>r.id===s.demoSession)){a.push({id:s.demoSession,email:s.user.email,role:s.user.id==='demo-admin'?'admin':'observer',logged_at:new Date().toISOString()});set('log',a)}}return {data:true,error:null}},channel:()=>({on(){return this},subscribe(fn){fn('SUBSCRIBED');return this}}),removeChannel:async()=>{}};
})();
