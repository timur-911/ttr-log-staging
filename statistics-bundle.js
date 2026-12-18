window.angleReportSnapshot=Array.isArray(window.angleReportSnapshot)?window.angleReportSnapshot:[];
;
'use strict';
(function(){
const $=id=>document.getElementById(id);
const radians=a=>a*Math.PI/180;
function point(a,r,x=96,y=350){return [x+r*Math.sin(radians(a)),y-r*Math.cos(radians(a))];}
function normalize(rows){return rows.filter(d=>d.angle!==null&&d.angle!==undefined&&d.angle!==''&&Number.isFinite(Number(d.angle))&&Number(d.angle)>=0&&Number(d.angle)<=180&&d.outcome!=='inconclusive'&&!/inconclusive/i.test(d.decision||'')).map(d=>({...d,angle:Number(d.angle),official:d.target==='opponent'?'':d.official||'Unknown calling official'}));}
function filterRows(rows,official,range,target){return rows.filter(d=>(!official||d.official===official)&&(!target||d.target===target)&&(!range||(range==='legal'?d.angle<=30:d.angle>30)));}
const color=d=>d.angle<=30?'#80e2cc':'#ff9797';
const delta=a=>(a-30>0?'+':'')+(a-30).toFixed(2)+'°';
function angleCounts(rows){const faults=rows.filter(d=>d.angle>30),red=faults.length;return {total:rows.length,green:rows.length-red,red,meanFault:red?faults.reduce((sum,d)=>sum+d.angle,0)/red:null};}
function faultStats(rows){const faults=rows.filter(d=>d.angle>30);return {n:faults.length,min:faults.length?Math.min(...faults.map(d=>d.angle)):null,max:faults.length?Math.max(...faults.map(d=>d.angle)):null,mean:faults.length>=2?faults.reduce((sum,d)=>sum+d.angle,0)/faults.length:null};}
function insufficientFaults(n){return 'Insufficient number of serves: '+n+' service angle fault'+(n===1?'':'s')+' called';}
const FAULT_SHRINKAGE_K=5,MIN_ADJUSTED_FAULTS=3;
function overallFaultMean(rows){const values=rows.filter(d=>d.target==='official'&&d.official&&d.official!=='Unknown calling official'&&d.angle>30);return values.length?values.reduce((s,d)=>s+d.angle,0)/values.length:null;}
function adjustedFaultMean(mean,n,mu,k=FAULT_SHRINKAGE_K){return n>=MIN_ADJUSTED_FAULTS&&mean!==null&&mu!==null?(n*mean+k*mu)/(n+k):null;}
function officialStats(rows,metric,mu=overallFaultMean(rows)){const buckets=new Map();for(const d of rows){if(d.target!=='official'||!d.official||d.official==='Unknown calling official')continue;if(!buckets.has(d.official))buckets.set(d.official,[]);buckets.get(d.official).push(d);}
 return [...buckets].map(([name,values])=>{const c=angleCounts(values),f=faultStats(values);return {name,total:c.total,legal:c.green,fault:c.red,mean:f.mean,adjusted:adjustedFaultMean(f.mean,f.n,mu),n:f.n,min:f.min,max:f.max};}).sort((a,b)=>{const av=a[metric],bv=b[metric];return (av===null)-(bv===null)||(bv??0)-(av??0)||a.name.localeCompare(b.name);});}
function infoIcon(n,minimum=2){const wrap=document.createElement('span');wrap.className='angle-info';wrap.tabIndex=0;wrap.textContent='i';const message=insufficientFaults(n)+(minimum>2?' · Minimum required: '+minimum:'');wrap.setAttribute('aria-label',message);const tip=document.createElement('span');tip.className='angle-tip';tip.setAttribute('role','tooltip');tip.textContent=message;wrap.append(tip);return wrap;}
function rayStyle(row,highlight,activeId){const active=row.id===activeId,match=highlight!==null&&row.official===highlight,dim=highlight!==null&&!match;return {width:active?3.7:match?2.6:1.35,opacity:active?1:match?1:dim?.10:.43,dot:active?5:match?4:2.9,dotOpacity:active||match?1:dim?.18:.8,dim,raise:active||match};}
let combinedRows=[],combinedUpdated=null,combinedError='',combinedTable=0,combinedLoaded=false,combinedBusy=false;
let liveRows=[],importedRows=[],selected=null,highlightOfficial=null,importName='',importError='';
let reportRows=normalize(window.angleReportSnapshot||[]),reportUpdated=null,reportBusy=false,liveUpdated=null,importUpdated=null;
function angleRefreshLabel(mode,live,snapshot,upload){const stamp=mode==='combined'?combinedUpdated:mode==='live'?live:mode==='snapshot'?snapshot:upload;if(!stamp)return mode==='snapshot'?'Data snapshot: 04 Dec 2026 · exact time unavailable · live refresh not confirmed':'Last successful data refresh: not yet loaded';return 'Last successful data refresh: '+stamp.toLocaleString('en-GB',{timeZone:'Asia/Shanghai',day:'2-digit',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'})+' (UTC+8)';}
function parseReportRows(rows,allowEmpty=false){
 const header=rows.findIndex(r=>/service\s+toss\s+angle/i.test(r[1]||'')&&/umpire/i.test(r[2]||'')&&/decision/i.test(r[3]||''));
 if(header<0)throw Error('Expected the Report tab: angle in B, umpire in C, decision in D, P2P angle in F.');
 const parse=v=>{const s=String(v??'').trim().replace(/\s*°\s*$/,'').replace(',','.');return /^\d+(?:\.\d+)?$/.test(s)&&Number(s)>=0&&Number(s)<=180?Number(s):null;};
 const out=[];let invalid=0;
 for(let i=header+1;i<rows.length;i++){const r=rows[i];if(!/^\d+$/.test(String(r[0]||'').trim()))continue;
 for(const [col,target] of [[1,'official'],[5,'opponent']]){const raw=String(r[col]??'').trim();if(!raw)continue;const angle=parse(raw);if(angle===null){invalid++;continue;}out.push({id:'import-'+target+'-'+(i+1),angle,target,official:target==='official'?String(r[2]||'').trim():'',category:target==='official'?String(r[3]||'').trim():'',decision:target==='official'?String(r[3]||'').trim():'',source:'Imported Report row '+(i+1)});}
 }
 if(invalid)throw Error(invalid+' invalid angle value(s); check Report columns B and F.');
 if(!out.length&&!allowEmpty)throw Error('No measured angles found in Report.');
 return normalize(out);
}
function currentSource(){const mode=$('angleSource').value;return mode==='combined'?combinedRows:mode==='live'?liveRows:mode==='upload'?importedRows:reportRows;}
function faultBandRows(rows,band){
 if(!band)return rows;
 return rows.filter(d=>d.angle>30&&(band==='30-32'?d.angle<=32:band==='32-35'?d.angle>32&&d.angle<=35:band==='35-40'?d.angle>35&&d.angle<=40:band==='over40'?d.angle>40:false));
}
function rangeScale(stats,metric,mu){
 const lo=30,visible=metric==='adjusted'?stats.filter(s=>s.n>=MIN_ADJUSTED_FAULTS):stats,high=Math.max(40,...visible.map(s=>s.max??lo),...stats.map(s=>s[metric]??lo),mu??lo);
 const step=Math.max(2,Math.ceil((high-lo)/10)*2),hi=lo+step*Math.ceil((high-lo)/step);
 return {lo,hi,step,position:v=>(v-lo)/(hi-lo)*100};
}
function drawBars(host,rows,metric,mu,band=''){
 const stats=officialStats(rows,metric,mu),isMean=metric==='mean'||metric==='adjusted';
 const panel=document.createElement('div');panel.className='angle-bars';host.append(panel);
 const title=document.createElement('div');title.className='angle-bar-title';title.textContent=metric==='adjusted'?'Adjusted Mean Fault angle by calling official':metric==='mean'?'Mean Fault angle by calling official':metric==='fault'?'Fault challenges by calling official':'Total challenges by calling official';panel.append(title);
 const note=document.createElement('p');note.className='angle-bar-note';note.textContent=metric==='adjusted'?'Shrinkage estimate: (n × raw mean + 5 × overall Fault mean) / (n + 5). Observed min–max range; blue vertical tick = adjusted mean, which may lie outside the observed range. Minimum 3 Fault observations for adjusted mean and range; sorted descending, insufficient samples last.':metric==='mean'?'Measured Fault angle range (min–max); white vertical tick = official mean, gold dashed reference = pooled mean. Minimum 2 Fault observations for mean. Sorted descending; insufficient samples last.':metric==='fault'?'Measured angles >30° only. Sorted by count.':'Measured U/AU challenges; green = Legal, red = Fault. Sorted by total.';panel.append(note);
 const scope=document.createElement('p');scope.className='angle-bar-note';scope.textContent='P2P and unidentified officials excluded. Subject to Calling official and Challenge target filters.'+(band?' Only Fault observations in the selected angle band are included.':' All measured angles in the selected source are included.')+' The geometric Angle range filter does not apply in comparison views.';panel.append(scope);
 if(metric==='mean'){const baseline=document.createElement('p');baseline.className='angle-bar-note';baseline.textContent='Overall Fault mean: '+(mu===null?'—':mu.toFixed(2)+'°')+' · All corresponding named U/AU Fault observations, weighted equally, including single observations. Gold dashed reference = overall mean.';panel.append(baseline);}
 if(metric==='adjusted'){const baseline=document.createElement('p');baseline.className='angle-bar-note';baseline.textContent='Overall Fault mean: '+(mu===null?'—':mu.toFixed(2)+'°')+' · k = '+FAULT_SHRINKAGE_K+' · Reference includes all named U/AU Fault observations in the selected source, table scope and Fault angle band, including n = 1; independent of Calling official filter. Blue dashed reference = overall mean. This is not an umpire performance score.';panel.append(baseline);}
 if(!stats.length){panel.append(document.createTextNode('No named calling officials in the selected data.'));return;}
 const maxValue=Math.max(0,...stats.map(s=>s[metric]??0)),max=Math.max(4,Math.ceil(maxValue/4)*4);
 const range=isMean?rangeScale(stats,metric,mu):null;
 const pos=v=>range?range.position(v):v/max*100;
 const axis=document.createElement('div');axis.className='angle-bar-axis';const empty=document.createElement('span'),scale=document.createElement('div'),unit=document.createElement('span');scale.className='angle-bar-axis-scale';unit.className='angle-bar-value';unit.textContent=isMean?'Mean °':'Count';
 const ticks=range?Array.from({length:Math.round((range.hi-range.lo)/range.step)+1},(_,i)=>range.lo+i*range.step):Array.from({length:5},(_,i)=>max*i/4);
 for(const v of ticks){const tick=document.createElement('span');tick.style.left=pos(v)+'%';tick.textContent=Number(v.toFixed(1))+(isMean?'°':'');scale.append(tick);}axis.append(empty,scale,unit);panel.append(axis);
 const rowGroup=document.createElement('div');rowGroup.className='angle-range-rows';panel.append(rowGroup);
 if(metric==='mean'&&mu!==null){const header=document.createElement('div');header.className='angle-bar-axis angle-pooled-header';const blank=document.createElement('span'),labelTrack=document.createElement('div'),tail=document.createElement('span');labelTrack.className='angle-pooled-label-track';const label=document.createElement('span');label.className='angle-pooled-label';label.style.left=pos(mu)+'%';label.textContent='Overall mean '+mu.toFixed(2)+'°';labelTrack.append(label);header.append(blank,labelTrack,tail);panel.insertBefore(header,axis);
 const overlay=document.createElement('div');overlay.className='angle-bar-axis angle-pooled-overlay';const space=document.createElement('span'),track=document.createElement('div'),end=document.createElement('span');track.className='angle-pooled-track';const line=document.createElement('span');line.className='angle-pooled-line';line.style.left=pos(mu)+'%';track.append(line);overlay.append(space,track,end);rowGroup.append(overlay);}
 for(const s of stats){const row=document.createElement('div');row.className='angle-bar-row';const name=document.createElement('div'),track=document.createElement('div'),value=document.createElement('div');name.className='angle-bar-name';name.textContent=s.name;track.className='angle-bar-track';value.className='angle-bar-value';
 const fill=(v,c)=>{const f=document.createElement('div');f.className='angle-bar-fill';f.style.width=(v/max*100)+'%';f.style.background=c;track.append(f);};
 if(metric==='total'){fill(s.legal,'#80e2cc');fill(s.fault,'#ff9797');value.textContent=s.total;row.title=s.name+' · '+s.total+' challenges · '+s.legal+' Legal / '+s.fault+' Fault';}
 else if(metric==='fault'){fill(s.fault,'#ff9797');value.textContent=s.fault;value.classList.add('angle-red');row.title=s.name+' · '+s.fault+' Fault';}
 else{
 track.classList.add('angle-range-track');
 const marker=(cls,v)=>{const e=document.createElement('span');e.className=cls;e.style.left=pos(v)+'%';track.append(e);return e;};
 if(metric==='adjusted'&&mu!==null){const baseline=marker('angle-reference',mu);baseline.style.borderLeftColor='#89bfff';}
 const suppressed=metric==='adjusted'&&s.n<MIN_ADJUSTED_FAULTS;
 if(!suppressed&&s.min!==null){const line=marker('angle-observed-range',s.min);line.style.width=Math.max(0,pos(s.max)-pos(s.min))+'%';if(s.min===s.max){line.classList.add('angle-single-observation');}else{marker('angle-range-end',s.min);marker('angle-range-end',s.max);}}
 const v=s[metric];const rangeText=suppressed?'Range hidden (minimum 3 Fault observations)':s.min===null?'No Fault measurements':'Min: '+s.min.toFixed(2)+'° · Max: '+s.max.toFixed(2)+'°';
 if(v===null){value.textContent='—';value.append(infoIcon(s.n,metric==='adjusted'?MIN_ADJUSTED_FAULTS:2));row.title=s.name+' · '+rangeText+' · '+insufficientFaults(s.n);}
 else{const m=marker('angle-range-mean',v);if(metric==='adjusted')m.classList.add('adjusted');value.textContent=v.toFixed(2)+'°';value.style.color=metric==='adjusted'?'#89bfff':'#ff9797';row.title=s.name+' · '+rangeText+' · Raw mean: '+s.mean.toFixed(2)+'° · Fault n = '+s.n+(metric==='adjusted'?' · Adjusted mean: '+s.adjusted.toFixed(2)+'° · Overall mean: '+mu.toFixed(2)+'° · k = '+FAULT_SHRINKAGE_K:'');}
 row.tabIndex=0;row.setAttribute('aria-label',row.title);
 const tip=document.createElement('span');tip.className='angle-range-tooltip';tip.setAttribute('role','tooltip');tip.textContent=row.title;track.append(tip);
 }
 row.append(name,track,value);rowGroup.append(row);}
}
const angleStateIds=['angleSource','angleOfficial','angleRange','angleTarget','angleView','angleBarMetric','angleFaultBand'];
let pendingAngleState=null;
window.captureAngleState=()=>({values:Object.fromEntries(angleStateIds.map(id=>[id,$(id).value])),includeP2P:$('angleIncludeP2P').checked});
window.restoreAngleState=state=>{pendingAngleState=state||{};for(const id of angleStateIds){const el=$(id),v=state?.values?.[id];if(v!=='upload'&&[...el.options].some(o=>o.value===v))el.value=v;}};
function draw(){
 const host=$('anglePlot'),list=$('angleList'),detail=$('angleDetail');if(!host)return;
 const mode=$('angleSource').value,source=currentSource();
 $('angleDataUpdated').textContent=angleRefreshLabel(mode,liveUpdated,reportUpdated,importUpdated);
 $('angleSourceNote').textContent=(mode==='combined'?'Combined · '+(combinedLoaded?source.length+' measurements · '+source.filter(d=>d.dataSource==='Google Sheets').length+' supplementary · ':'Not loaded · ')+(combinedTable?'Table '+combinedTable+' only; unknown table excluded.':'All tables, including unknown context.')+' '+combinedError:mode==='live'?'Live TTR Log; Statistics table filter applies.':mode==='snapshot'?'Google Sheets Report · '+source.length+' measurements · '+(reportUpdated?'Live refresh confirmed.':'Saved copy from 2026-12-04; live update not confirmed. Click Refresh Google Sheets data.')+'. Table and date unknown; Statistics table filter does not apply.':'Imported Report '+(importName||'(no file loaded)')+' · '+source.length+' measurements. Table and date unknown; Statistics table filter does not apply.')+(importError?' Import error: '+importError:'');
 if(!reportBusy&&!combinedBusy){$('angleRefresh').textContent=mode==='combined'?'Refresh combined data':mode==='live'?'Refresh TTR Log data':'Refresh Google Sheets data';$('angleRefresh').disabled=false;}
 const target=$('angleTarget').value,officialEl=$('angleOfficial'),old=officialEl.value;
 const names=[...new Set(source.filter(d=>(!target||d.target===target)&&d.official).map(d=>d.official))].sort((a,b)=>a.localeCompare(b));
 if([...officialEl.options].map(o=>o.value).join('|')!==['',...names].join('|')){officialEl.replaceChildren(new Option('All officials',''),...names.map(n=>new Option(n,n)));officialEl.value=names.includes(old)?old:'';}if(pendingAngleState){const prior=pendingAngleState.values?.angleOfficial;if(names.includes(prior))officialEl.value=prior;pendingAngleState=null;}
 officialEl.disabled=target==='opponent';
 const barView=$('angleView').value==='bars',metric=$('angleBarMetric').value;
 const band=$('angleFaultBand').value;
 $('angleFaultBandWrap').hidden=false;
 $('angleIncludeP2P').checked=target!=='official';$('angleP2PWrap').hidden=barView;
 $('angleBarMetricWrap').hidden=!barView;$('angleRange').disabled=barView||!!band;$('angleRayLegend').hidden=barView;$('angleLayout').classList.toggle('bar-view',barView);
 const scopeRows=faultBandRows(filterRows(source,officialEl.value,'',target),band);
 const data=faultBandRows(filterRows(source,officialEl.value,barView||band?'':$('angleRange').value,target),band).sort((a,b)=>a.angle-b.angle||String(a.created).localeCompare(String(b.created))||a.id.localeCompare(b.id));
 const counts=angleCounts(barView?data.filter(d=>d.target==='official'&&d.official&&d.official!=='Unknown calling official'):data);
 $('angleTotal').textContent=counts.total;$('angleLegalCount').textContent=counts.green;$('angleFaultCount').textContent=counts.red;$('angleFaultMean').textContent=counts.meanFault===null?'—':counts.meanFault.toFixed(2)+'°';
 const highlightSummary=$('angleHighlightSummary');
 const buckets=new Map();for(const d of data){if(!buckets.has(d.official))buckets.set(d.official,[]);buckets.get(d.official).push(d);}
 if(highlightOfficial!==null&&!buckets.has(highlightOfficial))highlightOfficial=null;
 host.replaceChildren();list.replaceChildren();$('angleMeanSummary').replaceChildren();detail.textContent='Select a ray or an observation.';
 if(barView){const mu=overallFaultMean(metric==='adjusted'?faultBandRows(source,band):scopeRows);drawBars(host,scopeRows,metric,mu,band);return;}
 if(!window.d3){host.textContent='D3 library unavailable. Reload with an internet connection.';return;}
 const d3=window.d3,W=480,H=720,x=96,y=350,R=288;
 const svg=d3.select(host).append('svg').attr('viewBox','0 0 '+W+' '+H).attr('role','group').attr('aria-label','Measured service toss angles from vertical; legal limit 30 degrees');
 const arc=d3.arc().innerRadius(0).outerRadius(R).startAngle(0).endAngle(radians(30));
 svg.append('path').attr('d',arc()).attr('transform','translate('+x+','+y+')').attr('fill','#80e2cc').attr('opacity',.085);
 [90,180,288].forEach(r=>{const p=d3.path();p.arc(x,y,r,-Math.PI/2,Math.PI/2);svg.append('path').attr('d',p.toString()).attr('class','angle-grid').attr('stroke-dasharray','3 5');});
 for(let a=0;a<=180;a+=15){const p1=point(a,R-5,x,y),p2=point(a,R+5,x,y),p3=point(a,R+19,x,y);
 svg.append('line').attr('x1',p1[0]).attr('y1',p1[1]).attr('x2',p2[0]).attr('y2',p2[1]).attr('stroke','#8294a8');
 svg.append('text').attr('x',p3[0]).attr('y',p3[1]+4).attr('text-anchor',a===0||a===180?'middle':'start').attr('class','angle-label').text(a+'°');}
 const line=(a,r,stroke,width,dash)=>{const p=point(a,r,x,y);return svg.append('line').attr('x1',x).attr('y1',y).attr('x2',p[0]).attr('y2',p[1]).attr('stroke',stroke).attr('stroke-width',width).attr('stroke-dasharray',dash||null);};
 line(0,R,'#dce5ee',2);line(30,R,'#e9c46a',2,'7 5');
 svg.append('text').attr('x',x-8).attr('y',32).attr('text-anchor','end').attr('class','angle-label').text('Vertical');
 svg.append('text').attr('x',250).attr('y',69).attr('fill','#e9c46a').attr('font-size',12).text('Legal limit');
 svg.append('circle').attr('cx',x).attr('cy',y).attr('r',4).attr('fill','#eef3f8');
 // Distinct radial endpoints for close or identical angles, without altering angle.
 const used=[];const plotted=data.map(d=>{let lane=0;while(used.some(p=>p.lane===lane&&Math.abs(p.angle-d.angle)<1.35))lane++;used.push({lane,angle:d.angle});return {...d,r:R-9-(lane%18)*12};});
 const layer=svg.append('g'),buttons=new Map(),groups=new Map(),byId=new Map(plotted.map(d=>[d.id,d]));
 const meanLayer=svg.append('g').attr('aria-hidden','true').style('pointer-events','none');
 function updateMean(){
  const el=$('angleMeanSummary');el.replaceChildren();meanLayer.selectAll('*').remove();
  const who=highlightOfficial!==null?highlightOfficial:officialEl.value;
  if(!who||who==='Unknown calling official')return;
  const stats=faultStats(scopeRows.filter(d=>d.target==='official'&&d.official===who));
  const label=document.createElement('span');label.textContent='Mean Fault angle: ';el.append(label);
  const val=document.createElement('strong');val.textContent=stats.mean===null?'—':stats.mean.toFixed(2)+'°';val.style.color='#89bfff';el.append(val);
  if(stats.mean===null){el.append(infoIcon(stats.n));return;}
  const count=document.createElement('small');count.textContent='  (n = '+stats.n+')';count.className='muted';el.append(count);
  const p=point(stats.mean,R,x,y);meanLayer.append('line').attr('class','angle-mean-line').attr('x1',x).attr('y1',y).attr('x2',p[0]).attr('y2',p[1]);meanLayer.append('title').text('Mean Fault angle: '+stats.mean.toFixed(2)+'° (n = '+stats.n+')');
  meanLayer.raise();
 }
 function updateHighlightSummary(){
  updateMean();
  highlightSummary.replaceChildren();
  if(highlightOfficial===null){highlightSummary.textContent='All rays visible · '+counts.total+' challenges';return;}
  const c=angleCounts(buckets.get(highlightOfficial)||[]);highlightSummary.append(document.createTextNode((highlightOfficial||'P2P challenges')+' · '+c.total+' challenges · '));
  const green=document.createElement('strong'),red=document.createElement('strong');green.className='angle-green';green.textContent=c.green+' Legal';red.className='angle-red';red.textContent=c.red+' Fault';highlightSummary.append(green,document.createTextNode(' / '),red);
 }
 updateHighlightSummary();
 function show(d,lock=false){if(lock)selected=d?.id||null;groups.forEach((g,id)=>{const st=rayStyle(byId.get(id),highlightOfficial,d?.id);g.select('.ray-visible').attr('stroke-width',st.width).attr('opacity',st.opacity);g.select('.ray-dot').attr('r',st.dot).attr('opacity',st.dotOpacity);if(st.raise)g.raise();});if(d&&groups.has(d.id))groups.get(d.id).raise();meanLayer.raise();buttons.forEach((b,id)=>{const row=byId.get(id),group=highlightOfficial!==null&&row.official===highlightOfficial;b.classList.toggle('selected',id===d?.id);b.classList.toggle('group-selected',group);b.classList.toggle('dimmed',rayStyle(row,highlightOfficial,d?.id).dim&&id!==d?.id);b.setAttribute('aria-pressed',String(group));});
 detail.textContent=d?((d.target==='opponent'?'P2P challenge':d.official+(d.caller?' · '+d.caller:''))+'\nMeasured: '+d.angle.toFixed(2)+'°  |  '+(d.angle<=30?'Within limit':'Above limit')+'\n'+[d.day,d.table?'Table '+d.table:'',d.match,d.player?'Subject: '+d.player+(d.playerLink==='unique_angle_candidate'?' (candidate)':''):'',d.team,d.category||d.decision,d.source].filter(Boolean).join(' · ')):'Select a ray or an observation.';}
 const restore=()=>show(plotted.find(d=>d.id===selected)||null);
 plotted.forEach(d=>{
 const p=point(d.angle,d.r,x,y),g=layer.append('g').attr('class','angle-ray').attr('tabindex',0).attr('role','button').attr('aria-label',(d.official||'P2P')+' '+d.angle.toFixed(2)+' degrees').style('cursor','pointer');groups.set(d.id,g);
 g.append('line').attr('class','ray-visible').attr('x1',x).attr('y1',y).attr('x2',p[0]).attr('y2',p[1]).attr('stroke',color(d)).attr('stroke-width',1.35).attr('opacity',.43);
 g.append('line').attr('x1',x).attr('y1',y).attr('x2',p[0]).attr('y2',p[1]).attr('stroke','transparent').attr('stroke-width',9);
 g.append('circle').attr('class','ray-dot').attr('cx',p[0]).attr('cy',p[1]).attr('r',2.9).attr('fill',color(d));
 g.append('title').text((d.official||'P2P')+' · '+d.angle.toFixed(2)+'°');
 g.on('pointerenter focus',()=>show(d)).on('pointerleave blur',restore).on('click',()=>show(d,true)).on('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();show(d,true);}if(e.key==='Escape'){show(null,true);}});
 const b=document.createElement('button');b.type='button';const n=document.createElement('span'),v=document.createElement('strong');n.textContent=d.official||'P2P challenge';v.textContent=d.angle.toFixed(2)+'°';v.style.color=color(d);b.append(n,v);const sub=document.createElement('small');sub.textContent=[delta(d.angle),d.day,d.table?'T'+d.table:''].filter(Boolean).join(' · ');b.append(sub);b.setAttribute('aria-pressed','false');b.title='Click to highlight all angles of '+(d.official||'P2P challenges');b.addEventListener('click',()=>{highlightOfficial=highlightOfficial===d.official?null:d.official;selected=null;show(d);updateHighlightSummary();});b.addEventListener('pointerenter',()=>show(d));b.addEventListener('pointerleave',restore);b.addEventListener('focus',()=>show(d));b.addEventListener('blur',restore);buttons.set(d.id,b);list.append(b);
 });
 if(!plotted.length){list.textContent='No conclusive measured angles for the selected filters.';selected=null;}else if(!plotted.some(d=>d.id===selected))selected=null;
 restore();
}
function parseReportCSV(text,allowEmpty=false){
 if(!window.d3)throw Error('D3 library unavailable.');
 text=text.replace(/^\uFEFF/,'');
 let rows=window.d3.csvParseRows(text);
 if(!rows.some(r=>/service\s+toss\s+angle/i.test(r[1]||'')))rows=window.d3.dsvFormat(';').parseRows(text);
 return parseReportRows(rows,allowEmpty);
}
async function refreshReport(automatic=false){
 if(reportBusy)return;
 const button=$('angleRefresh'),status=$('angleRefreshStatus');
 reportBusy=true;button.disabled=true;button.textContent='Refreshing…';status.textContent='Reading Report…';
 const controller=new AbortController(),timeout=setTimeout(()=>controller.abort(),20000);
 try{
 if(!window.TTREnv.report.enabled)throw Error(window.TTREnv.report.disabledMessage);
 const url=new URL(window.TTREnv.report.url,location.href);
 url.searchParams.set('format','csv');url.searchParams.set('gid',window.TTREnv.report.gid);url.searchParams.set('_',String(Date.now()));
 const response=await fetch(url,{cache:'no-store',credentials:'omit',signal:controller.signal});
 if(!response.ok)throw Error('Google Sheets returned HTTP '+response.status);
 const csv=await response.text();
 if(/^\s*</.test(csv)||/text\/html/i.test(response.headers.get('content-type')||''))throw Error('Google returned a sign-in page or HTML instead of CSV.');
 const next=parseReportCSV(csv,true).map(d=>({...d,id:d.id.replace(/^import-/,'sheet-'),source:d.source.replace('Imported Report','Google Sheets · Report')}));
 reportRows=next;reportUpdated=new Date();importError='';selected=null;
 if(!automatic){highlightOfficial=null;$('angleSource').value='snapshot';$('angleOfficial').value='';$('angleTarget').value='official';$('angleRange').value='';}
 draw();status.textContent='Updated · '+next.length+' measurements ('+next.filter(d=>d.target==='official').length+' U/AU, '+next.filter(d=>d.target==='opponent').length+' P2P).';
 }catch(err){status.textContent='Refresh failed. Previous data retained. '+(err.name==='AbortError'?'Request timed out.':err.message||String(err))+' Use CSV import if needed.';}
 finally{clearTimeout(timeout);reportBusy=false;button.disabled=false;button.textContent='Refresh Google Sheets data';}
}
$('angleRefresh').addEventListener('click',async()=>{const mode=$('angleSource').value;if(mode!=='combined'&&mode!=='live')return refreshReport(false);if(combinedBusy)return;combinedBusy=true;$('angleRefresh').disabled=true;$('angleRefresh').textContent='Refreshing…';try{await window.refreshCombinedAngles();$('angleRefreshStatus').textContent=mode==='combined'?(combinedError||'Updated · '+combinedRows.length+' measurements.'):'TTR Log refreshed.';}catch(e){$('angleRefreshStatus').textContent='Refresh failed: '+e.message;}finally{combinedBusy=false;draw();}});
window.refreshAngleReportOnOpen=()=>{if($('angleSource').value==='snapshot')refreshReport(true);};
window.renderAngleViz=(rows,loadedAt,combined={})=>{liveRows=normalize(rows);liveUpdated=loadedAt||null;combinedLoaded=Array.isArray(combined.rows);combinedUpdated=combined.loadedAt||null;combinedError=combined.error||'';combinedTable=Number(combined.table)||0;combinedRows=normalize((combined.rows||[]).filter(r=>!combinedTable||Number(r.table_number)===combinedTable).map(r=>({id:String(r.observation_key),angle:r.measured_angle,target:r.challenge_target,official:r.calling_official,caller:r.calling_role,outcome:r.challenge_outcome,decision:r.reported_call_result,category:r.reported_call_result,day:r.match_date,table:r.table_number,created:r.recorded_at,player:r.server_player_name,team:r.server_team_code,playerLink:r.player_link_status,dataSource:r.data_source,source:r.data_source+(r.source_cell?' · '+r.source_sheet+'!'+r.source_cell:'')})));draw();};
$('angleSource').addEventListener('change',()=>{selected=null;highlightOfficial=null;$('angleOfficial').value='';$('angleRange').value='';$('angleRefreshStatus').textContent='';$('angleTarget').value=$('angleSource').value==='combined'?'':'official';draw();if($('angleSource').value==='snapshot')refreshReport(true);});
$('angleFile').addEventListener('change',async e=>{const file=e.target.files[0];if(!file)return;try{if(file.size>5*1024*1024)throw Error('CSV exceeds 5 MB.');if(!window.d3)throw Error('D3 library unavailable.');const text=(await file.text()).replace(/^\uFEFF/,'');let rows=window.d3.csvParseRows(text);if(!rows.some(r=>/service\s+toss\s+angle/i.test(r[1]||'')))rows=window.d3.dsvFormat(';').parseRows(text);const parsed=parseReportRows(rows);importedRows=parsed;importUpdated=new Date();highlightOfficial=null;importName=file.name;importError='';$('angleSource').value='upload';$('angleOfficial').value='';$('angleTarget').value='official';$('angleRange').value='';selected=null;}catch(err){importError=err.message||String(err);}finally{e.target.value='';draw();}});
$('angleTarget').value='';
$('angleIncludeP2P').addEventListener('change',()=>{selected=null;highlightOfficial=null;$('angleTarget').value=$('angleIncludeP2P').checked?'':'official';draw();});
['angleView','angleBarMetric','angleFaultBand'].forEach(id=>$(id).addEventListener('change',()=>{selected=null;draw();}));
['angleOfficial','angleRange','angleTarget'].forEach(id=>$(id)?.addEventListener('change',()=>{selected=null;highlightOfficial=null;draw();}));
})();