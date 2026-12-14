'use strict';
// TTR Analytics Observatory — shared operational metric definitions (v0.1).
(function(root){
 const key=x=>String(x??'');
 const serviceIds=new Set([3,4,5,6,7,10]);
 const pct=(n,d)=>d?100*n/d:null;
 const ratio=(n,d)=>d?{n,d,pct:pct(n,d)}:{n,d,pct:null};
 const DEI_Z=1.96;
 function decisionIndexStats(correct,wrong){
  if(!Number.isSafeInteger(correct)||!Number.isSafeInteger(wrong)||correct<0||wrong<0||!Number.isSafeInteger(correct+wrong))return null;
  const n=correct+wrong;if(!n)return null;
  const p=correct/n,z=DEI_Z,z2=z*z,den=1+z2/n;
  const center=(p+z2/(2*n))/den,margin=z*Math.sqrt(p*(1-p)/n+z2/(4*n*n))/den;
  return {n,accuracy:100*p,lower:correct===0?0:100*Math.max(0,center-margin),upper:wrong===0?100:100*Math.min(1,center+margin)};
 }
 function decisionEfficiency(group){
  if(!group.label||group.label==='Unknown calling official')return null;
  const result=decisionIndexStats(group.officialRetained,group.officialOverturned);
  return result?result.lower:null;
 }
 function normalizeReviews(reviews,matches,officials,players,types,entries=[]){
  const index=items=>new Map(items.map(x=>[key(x.id),x]));
  const m=index(matches),o=index(officials),p=index(players),t=index(types),e=new Map(entries.map(x=>[key(x.player_id),x.team_code]));
  return reviews.map(r=>{
   const match=m.get(key(r.match_id)),type=t.get(key(r.challenge_type_id)),target=r.challenge_target, outcome=r.outcome;
   const caller=target==='official'&&r.calling_official==='U'?o.get(key(r.umpire_id)):target==='official'&&r.calling_official==='AU'?o.get(key(r.assistant_umpire_id)):null;
   const knownTarget=['official','opponent'].includes(target),conclusive=['successful','unsuccessful'].includes(outcome);
   const measured=(v,min,max)=>v!==null&&v!==undefined&&v!==''&&Number.isFinite(Number(v))&&Number(v)>=min&&Number(v)<=max?Number(v):null;
   return {...r,day:match?.match_date||'',table:match?.table_number??null,scheduledTime:match?.scheduled_time||'',teamA:match?.team_a||'',teamB:match?.team_b||'',aspect:type?.label||'Unknown challenge type',service:type?.service_related??serviceIds.has(Number(r.challenge_type_id)),callerName:caller?.name||'',callerId:caller?.id??null,challengerName:p.get(key(r.challenger_id))?.name||'Unknown player',challengerTeam:e.get(key(r.challenger_id))||'',subjectTeam:e.get(key(r.subject_player_id))||'',subjectName:p.get(key(r.subject_player_id))?.name||'Unknown player',trajectory:measured(r.minimum_ball_visibility,0,100),strike:measured(r.ball_strike_visibility,0,100),knownTarget,conclusive,expectedCategory:outcome==='inconclusive'?'Inconclusive':knownTarget&&conclusive?(target==='official'?(outcome==='successful'?'U/AU call NOT correct':'U/AU call correct'):(outcome==='successful'?'Challenging opponent correct':'Challenging opponent NOT correct')):null,angle:measured(r.measured_angle,0,180),height:measured(r.measured_height,0,Infinity)};
  });
 }
 function normalizeObservations(rows,types){
 const t=new Map(types.map(x=>[String(x.id),x]));
 const measured=(v,min,max)=>v!==null&&v!==undefined&&v!==''&&Number.isFinite(Number(v))&&Number(v)>=min&&Number(v)<=max?Number(v):null;
 return rows.map(r=>{const type=t.get(String(r.challenge_type_id)),target=r.challenge_target,outcome=r.challenge_outcome,conclusive=['successful','unsuccessful'].includes(outcome),knownTarget=['official','opponent'].includes(target);
 return {...r,id:r.observation_key,outcome,conclusive,knownTarget,day:r.match_date||'',table:r.table_number??null,teamA:r.team_a||'',teamB:r.team_b||'',aspect:type?.label||'Unknown challenge type',service:type?.service_related??serviceIds.has(Number(r.challenge_type_id)),callerName:target==='official'?r.calling_official||'':'',callerId:r.caller_id??null,calling_official:r.calling_role,challengerName:r.challenger_name||'Unknown player',challengerTeam:r.challenger_team||'',subjectName:r.subject_name||'Unknown player',subjectTeam:r.subject_team||'',angle:measured(r.measured_angle,0,180),height:measured(r.measured_height,0,Infinity),trajectory:measured(r.minimum_ball_visibility,0,100),strike:measured(r.ball_strike_visibility,0,100),measurementConfirmed:r.data_source==='Google Sheets'&&Number(r.challenge_type_id)===4,created_at:r.recorded_at,source:r.data_source,playerLink:r.player_link_status,expectedCategory:outcome==='inconclusive'?'Inconclusive':knownTarget&&conclusive?(target==='official'?(outcome==='successful'?'U/AU call NOT correct':'U/AU call correct'):(outcome==='successful'?'Challenging opponent correct':'Challenging opponent NOT correct')):null};});
 }
 function filterRows(rows,filters={}){
  return rows.filter(r=>(!filters.day||r.day===filters.day)&&(!filters.table||key(r.table)===key(filters.table))&&(!filters.target||r.challenge_target===filters.target));
 }
 function metrics(rows){
  const n=rows.length,official=rows.filter(r=>r.challenge_target==='official'),p2p=rows.filter(r=>r.challenge_target==='opponent');
  const of=official.filter(r=>r.conclusive),op=p2p.filter(r=>r.conclusive);
  return {total:n,official:official.length,p2p:p2p.length,unknownTarget:n-official.length-p2p.length,service:rows.filter(r=>r.service).length,successful:rows.filter(r=>r.outcome==='successful').length,unsuccessful:rows.filter(r=>r.outcome==='unsuccessful').length,inconclusive:rows.filter(r=>r.outcome==='inconclusive').length,unknownOutcome:rows.filter(r=>!r.conclusive&&r.outcome!=='inconclusive').length,officialConfirmed:of.filter(r=>r.outcome==='unsuccessful').length,officialRetained:official.filter(r=>r.outcome==='unsuccessful'||r.outcome==='inconclusive').length,officialInconclusive:official.filter(r=>r.outcome==='inconclusive').length,playerUnfavorable:rows.filter(r=>r.outcome==='unsuccessful'||r.outcome==='inconclusive').length,officialOverturned:of.filter(r=>r.outcome==='successful').length,p2pCorrect:op.filter(r=>r.outcome==='successful').length,p2pIncorrect:op.filter(r=>r.outcome==='unsuccessful').length,officialRate:ratio(of.filter(r=>r.outcome==='unsuccessful').length,of.length),officialRetentionRate:ratio(official.filter(r=>r.outcome==='unsuccessful'||r.outcome==='inconclusive').length,official.filter(r=>['successful','unsuccessful','inconclusive'].includes(r.outcome)).length),p2pRate:ratio(op.filter(r=>r.outcome==='successful').length,op.length),serviceRate:ratio(rows.filter(r=>r.service).length,n)};
 }
 function group(rows,field){
  const buckets=new Map();for(const r of rows){const k=typeof field==='function'?field(r):r[field];if(!buckets.has(k))buckets.set(k,[]);buckets.get(k).push(r);}
  return [...buckets].map(([label,rows])=>({label,rows,...metrics(rows)}));
 }
 function quality(rows){
  return [{name:'Missing match context',count:rows.filter(r=>!r.day||r.table===null).length},{name:'Unknown challenge target',count:rows.filter(r=>!r.knownTarget).length},{name:'Unknown outcome',count:rows.filter(r=>!r.conclusive&&r.outcome!=='inconclusive').length},{name:'Missing calling official (U/AU)',count:rows.filter(r=>r.challenge_target==='official'&&!r.callerId).length},{name:'Report category mismatch',count:rows.filter(r=>r.expectedCategory!==null&&r.expectedCategory!==r.report_category).length},{name:'Conclusive angle review without valid measurement',count:rows.filter(r=>Number(r.challenge_type_id)===4&&r.conclusive&&r.angle===null).length},{name:'Conclusive height review without valid measurement',count:rows.filter(r=>Number(r.challenge_type_id)===3&&r.conclusive&&r.height===null).length}];
 }

 // AS-01–08: cross-tabulation of categorical review data.
 const dimensions={
  none:r=>'All observations',source:r=>r.source||'TTR Log',day:r=>r.day||'Unknown date',table:r=>r.table==null?'Unknown table':'Table '+r.table,
  external:r=>({successful:'Successful',unsuccessful:'Unsuccessful',inconclusive:'Inconclusive'}[r.outcome]||'Unknown'),playerOutcome:r=>({successful:'Successful',unsuccessful:'Unfavorable',inconclusive:'Unfavorable'}[r.outcome]||'Unknown'),
  internal:r=>r.challenge_target!=='official'?'Not applicable':r.outcome==='successful'?'Wrong':r.outcome==='unsuccessful'?'Correct':r.outcome==='inconclusive'?'Correct':'Unknown',
  target:r=>r.challenge_target==='official'?'P2U':r.challenge_target==='opponent'?'P2P':'Unknown',
  challenger:r=>r.challengerName,subject:r=>r.subjectName,team:r=>r.challengerTeam||'Unknown team',subjectTeam:r=>r.subjectTeam||'Unknown team',
  official:r=>r.challenge_target==='opponent'?'Not applicable (P2P)':r.callerName||'Unknown calling official',
  discipline:r=>r.discipline||'Not recorded',aspect:r=>r.aspect
 };
 function crossTab(rows,rowDim,colDim,aspect=''){
  const scoped=rows.filter(r=>(!aspect||r.aspect===aspect)&&(![rowDim,colDim].includes('internal')||r.challenge_target==='official')&&(![rowDim,colDim].includes('official')||r.challenge_target==='official'));
  const rowKey=dimensions[rowDim],colKey=dimensions[colDim];
  const buckets=new Map(),cols=new Map();
  for(const r of scoped){const x=rowKey(r),y=colKey(r);if(!buckets.has(x))buckets.set(x,new Map());const b=buckets.get(x);b.set(y,(b.get(y)||0)+1);cols.set(y,(cols.get(y)||0)+1);}
  const columns=[...cols.keys()].sort((a,b)=>a.localeCompare(b));
  return {columns,rows:[...buckets].map(([label,b])=>({label,values:columns.map(c=>b.get(c)||0),total:[...b.values()].reduce((s,n)=>s+n,0)})).sort((a,b)=>rowDim==='day'||rowDim==='table'?a.label.localeCompare(b.label):b.total-a.total||a.label.localeCompare(b.label)),totals:columns.map(c=>cols.get(c)),total:scoped.length};
 }
 // AS-09–12: independently measured service parameters; never pool visibility aspects.
 const measures={
  angle:{label:'Service Toss Angle',unit:'°',type:4,threshold:30,legal:v=>v<=30,margin:v=>30-v,bands:[0,20,25,30,32,35,40,45,60,90,180]},
  height:{label:'Service Toss Height',unit:'cm',type:3,threshold:16,legal:v=>v>=16,margin:v=>v-16,bands:[0,10,12,14,15,16,17,18,20,25,30,40,60,100]},
  trajectory:{label:'Ball Trajectory Visibility',unit:'%',type:5,aspect:'minimum',threshold:0,legal:v=>v>0,margin:v=>v,bands:[0,10,25,50,75,90,100]},
  strike:{label:'Ball Strike Visibility',unit:'%',type:5,aspect:'strike',threshold:100,legal:v=>v===100,margin:v=>v-100,bands:[0,10,25,50,75,90,100]}
 };
 function measureRows(rows,id){
  const d=measures[id];
  return rows.filter(r=>Number(r.challenge_type_id)===d.type&&(!d.aspect||r.visibility_aspect===d.aspect));
 }
 function observations(rows,id){return measureRows(rows,id).filter(r=>(r.conclusive||(id==='angle'&&r.measurementConfirmed))&&r.outcome!=='inconclusive'&&Number.isFinite(r[id])).map(r=>({...r,value:r[id]}));}
 function normalizeCombinedAngles(rows,native,angleLabel){const byId=new Map(native.map(r=>[String(r.id),r]));return rows.filter(r=>r.measured_angle!=null&&Number.isFinite(Number(r.measured_angle))&&Number(r.measured_angle)>=0&&Number(r.measured_angle)<=180&&r.challenge_outcome!=='inconclusive').map(r=>{const n=byId.get(String(r.review_id));const outcome=r.challenge_outcome||null;return {...n,id:r.observation_key,challenge_type_id:4,aspect:angleLabel,service:true,angle:Number(r.measured_angle),measurementConfirmed:true,conclusive:['successful','unsuccessful'].includes(outcome),outcome,day:r.match_date||'',table:r.table_number??null,challenge_target:r.challenge_target,callerName:r.calling_official||'',calling_official:r.calling_role,challengerName:r.challenger_name||'Unknown player',challengerTeam:n?.challengerTeam||'',subjectName:r.server_player_name||'Unknown player',subjectTeam:r.server_team_code||'',discipline:r.discipline,source:r.data_source,playerLink:r.player_link_status,sourceCell:r.source_cell};});}
 function quantile(sorted,p){if(!sorted.length)return null;const i=(sorted.length-1)*p,l=Math.floor(i),h=Math.ceil(i);return sorted[l]+(sorted[h]-sorted[l])*(i-l);}
 function describe(obs,id){
  const d=measures[id],v=obs.map(r=>r.value).sort((a,b)=>a-b),n=v.length;
  const mean=n?v.reduce((s,x)=>s+x,0)/n:null;
  const legal=v.filter(d.legal).length;
  return {n,min:n?v[0]:null,max:n?v[n-1]:null,mean,median:quantile(v,.5),q1:quantile(v,.25),q3:quantile(v,.75),sd:n>1?Math.sqrt(v.reduce((s,x)=>s+(x-mean)**2,0)/(n-1)):null,legal,fault:n-legal,faultRate:ratio(n-legal,n),meanMargin:n?v.reduce((s,x)=>s+d.margin(x),0)/n:null,successful:obs.filter(r=>r.outcome==='successful').length,unsuccessful:obs.filter(r=>r.outcome==='unsuccessful').length};
 }
 function distribution(obs,id){
  const d=measures[id],edges=d.bands,rows=[];
  // Explicit singleton boundary for legal thresholds; all other intervals open-left, closed-right.
  // Height 16 is legal, trajectory 0 is fault, strike 100 is legal, angle 30 is legal.
  const singleton=new Set([0,d.threshold]);
  const add=(label,values)=>rows.push({label,n:values.length,legal:values.filter(r=>d.legal(r.value)).length,fault:values.filter(r=>!d.legal(r.value)).length,successful:values.filter(r=>r.outcome==='successful').length,unsuccessful:values.filter(r=>r.outcome==='unsuccessful').length});
  for(let i=0;i<edges.length;i++){
   const lo=edges[i];if(singleton.has(lo))add('= '+lo,obs.filter(r=>r.value===lo));
   if(i+1<edges.length){const hi=edges[i+1],closed=!singleton.has(hi);add('('+lo+', '+hi+(closed?']':')'),obs.filter(r=>r.value>lo&&(closed?r.value<=hi:r.value<hi)));}
  }
  const last=edges[edges.length-1];add('> '+last,obs.filter(r=>r.value>last));
  return rows;
 }
 function measureGroups(obs,id,dim){
  const buckets=new Map();for(const r of obs){const k=dimensions[dim](r);if(!buckets.has(k))buckets.set(k,[]);buckets.get(k).push(r);}
  return [...buckets].map(([label,rows])=>({label,...describe(rows,id)})).sort((a,b)=>dim==='day'||dim==='table'?a.label.localeCompare(b.label):b.n-a.n||a.label.localeCompare(b.label));
 }

 function sliceChartData(rows,config){
  const {row='aspect',series='none',aspect='',measure='',metric='count',share=false}=config;
  if(row===series&&series!=='none')return {error:'Choose different grouping and series dimensions.'};
  const dims=[row,series];
  const scoped=rows.filter(r=>(!aspect||r.aspect===aspect)&&(!dims.some(x=>x==='internal'||x==='official')||r.challenge_target==='official'));
  const selected=measure?observations(scoped,measure):scoped;
  const cells=new Map(),columns=new Set();
  for(const r of selected){const a=dimensions[row](r),b=dimensions[series](r);if(!cells.has(a))cells.set(a,new Map());const c=cells.get(a);if(!c.has(b))c.set(b,[]);c.get(b).push(r);columns.add(b);}
  const keys=[...columns].sort((a,b)=>a.localeCompare(b));
  const value=rs=>{
   if(!measure)return metric==='count'?rs.length:null;
   const s=describe(rs,measure);
   return metric==='count'?s.n:metric==='legal'?s.legal:metric==='fault'?s.fault:metric==='faultRate'?s.faultRate.pct:metric==='mean'?s.mean:metric==='median'?s.median:metric==='margin'?s.meanMargin:null;
  };
  const data=[...cells].map(([label,c])=>{
   const values=keys.map(k=>{const rs=c.get(k)||[];return {value:value(rs),n:rs.length};});
   const total=values.reduce((s,x)=>s+x.n,0),sum=values.reduce((s,x)=>s+(x.value??0),0);
   if(share&&metric==='count')for(const x of values)x.value=total?100*x.n/total:0;
   return {label,values,total,sum};
  }).sort((a,b)=>row==='day'||row==='table'?a.label.localeCompare(b.label):b.total-a.total||a.label.localeCompare(b.label));
  return {columns:keys,rows:data,total:selected.length,scoped:scoped.length,unit:share||metric==='faultRate'?'%':measure&&['mean','median','margin'].includes(metric)?measures[measure].unit:'',p2uOnly:dims.some(x=>x==='internal'||x==='official')};
 }

 function thematicRows(rows,tab,entity='',subjectMode=false){
  const dim=tab==='umpire'?'official':tab==='team'?(subjectMode?'subjectTeam':'team'):tab==='player'?(subjectMode?'subject':'challenger'):'aspect';
  const eligible=tab==='umpire'?rows.filter(r=>r.challenge_target==='official'):rows;
  return {dim,rows:eligible.filter(r=>!entity||dimensions[dim](r)===entity)};
 }
 function thematicGroups(rows,tab,subjectMode=false){
  const scoped=thematicRows(rows,tab,'',subjectMode);
  return group(scoped.rows,dimensions[scoped.dim]).sort((a,b)=>b.total-a.total||a.label.localeCompare(b.label));
 }
 root.TTRAnalytics={decisionIndexStats,decisionEfficiency,normalizeObservations,normalizeCombinedAngles,normalizeReviews,filterRows,metrics,group,quality,dimensions,crossTab,measures,measureRows,observations,describe,distribution,measureGroups,sliceChartData,thematicRows,thematicGroups};
})(typeof window!=='undefined'?window:globalThis);
