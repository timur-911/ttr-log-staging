'use strict';
// Read-only operational view. No writes, no additional network requests.
(function(){
 const $=id=>document.getElementById(id),A=window.TTRAnalytics;
 const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const percent=r=>r.pct===null?'—':r.pct.toFixed(1)+'%';
 const rate=r=>r.pct===null?'—':percent(r)+' ('+r.n+'/'+r.d+')';
 const number=x=>x===null?'—':String(x);
 let all=[],native=[],matches=[],loadedAt=null,combined=[],combinedLoadedAt=null,combinedError='',activeTheme='aspect',scopedAngles=[];
 const themeSelections={umpire:'',aspect:'',team:'',player:''};
 const filterIds=['dashDay','dashTable','dashTarget','dashAngleSource','dashAspectFilter','dashSliceRows','dashSliceCols','sliceChartMode','sliceChartMeasure','sliceChartAspect','sliceChartRow','sliceChartSeries','sliceChartMetric','sliceChartStyle','labMeasure','labGroup'];
 let pendingState=null;
 function restoreSelect(id){const el=$(id),value=pendingState?.values?.[id];if(typeof value==='string'&&[...el.options].some(o=>o.value===value))el.value=value;}
 window.captureDashboardState=()=>({theme:activeTheme,entities:{...themeSelections},values:Object.fromEntries(filterIds.map(id=>[id,$(id).value]))});
 window.restoreDashboardState=state=>{if(!state||typeof state!=='object')return;pendingState=state;if(Object.hasOwn(themeDefs,state.theme))activeTheme=state.theme;for(const k of Object.keys(themeSelections))if(typeof state.entities?.[k]==='string')themeSelections[k]=state.entities[k];for(const id of filterIds)restoreSelect(id);};
 
 const themeDefs={umpire:{label:'Umpire',dimension:'official',entity:'Calling official',outcome:'internal'},aspect:{label:'Aspect',dimension:'aspect',entity:'Challenge aspect',outcome:'external'},team:{label:'Team',dimension:'team',entity:'Challenger team',outcome:'external'},player:{label:'Player',dimension:'challenger',entity:'Challenger',outcome:'external'}};

 const barTables=new Set(['dashThemeSummary','dashThemeAspects','dashSliceTable','dashDaily','dashAspects','dashOfficials','dashP2P','dashPlayers','labBins','labGroups','labQuartileGroups','dashQuality']);
 const countKeys=new Set(['officialInconclusive','officialRetained','playerUnfavorable','total','official','p2p','officialConfirmed','officialOverturned','p2pCorrect','p2pIncorrect','successful','unsuccessful','inconclusive','n','legal','fault','count']);
 function barKind(host,col,i){
  if(!barTables.has(host)||i===0)return null;
  const [key,label]=col;
  if(host==='dashThemeSummary'&&key==='dei')return 'index';
  if(typeof key==='string'&&countKeys.has(key))return 'count';
  if(['dashThemeAspects','dashSliceTable'].includes(host)&&typeof key==='function')return 'count';
  if(typeof key==='function'&&/^(?:Retained \/ known outcome|Correct \/ known outcome|Correct \/ conclusive|Confirmed \/ conclusive|Successful \/ conclusive|U\/AU retained|U\/AU confirmed|P2P successful|Success rate|Fault share)$/.test(label))return 'rate';
  return null;
 }
 function barColor(key,label){
  if(/^(?:officialConfirmed|p2pCorrect|successful|legal)$/.test(key)||/^(?:Correct|Confirmed|Successful|Legal|Retained \/ known outcome|Correct \/ known outcome|Correct \/ conclusive|Confirmed \/ conclusive|Successful \/ conclusive|U\/AU retained|U\/AU confirmed|P2P successful|Success rate)$/.test(label))return 'positive';
  if(/^(?:officialOverturned|p2pIncorrect|unsuccessful|fault)$/.test(key)||/^(?:Wrong|Overturned|Unsuccessful|Fault|Fault share)$/.test(label))return 'negative';
  if(key==='inconclusive'||key==='officialInconclusive'||label==='Inconclusive')return 'neutral';
  if(key==='p2p'||label==='P2P')return 'p2p';
  return 'default';
 }
 function barValue(value,kind){
  if(kind==='index')return typeof value==='number'&&Number.isFinite(value)&&value>=0&&value<=100?value:null;
  if(kind==='count')return typeof value==='number'&&Number.isFinite(value)&&value>=0?value:null;
  if(kind==='rate'){const match=String(value).match(/^(\d+(?:\.\d+)?)%/);return match&&Number(match[1])<=100?Number(match[1]):null;}
  return null;
 }
 function table(host,columns,data){
  if(!data.length){$(host).innerHTML='<p class="muted dash-empty">No observations in the selected scope.</p>';return;}
  const kinds=columns.map((c,i)=>barKind(host,c,i));
  const cells=data.map(r=>columns.map(c=>typeof c[0]==='function'?c[0](r):r[c[0]]));
  // Exclude the explicit cross-tab grand-total row from the shared count scale.
  const isTotal=(r,i)=>host==='dashSliceTable'&&i===data.length-1&&r.label==='Total';
  const max=Math.max(1,...cells.flatMap((row,i)=>isTotal(data[i],i)?[]:row.map((v,j)=>kinds[j]==='count'?barValue(v,'count')??0:0)));
  $(host).innerHTML='<table><thead><tr>'+columns.map(c=>host==='dashThemeSummary'&&c[0]==='dei'?'<th aria-sort="descending">DEI ↓ <a class="dei-info" href="dei.html" target="_blank" rel="noopener" aria-label="Decision Efficiency Index: statistically grounded comparison of reviewed decisions. Open explanation and calculator (new tab)." title="Decision Efficiency Index: accounts for the proportion of retained decisions and the number of reviewed calls with known outcomes. Click for explanation and calculator.">i</a></th>':'<th>'+esc(c[1])+'</th>').join('')+'</tr></thead><tbody>'+cells.map((row,i)=>'<tr'+(isTotal(data[i],i)?' class="dash-total-row"':'')+'>'+row.map((v,j)=>{
   const kind=kinds[j],n=barValue(v,kind);
   if(n===null||isTotal(data[i],i))return '<td>'+esc(kind==='index'?'—':v)+'</td>';
   const scale=kind==='rate'||kind==='index'?100:max,width=100*n/scale,color=kind==='index'?'positive':barColor(columns[j][0],columns[j][1]);
   const eligible=kind==='index'?data[i].officialRetentionRate.d:null,small=eligible!==null&&eligible<5,level=eligible===null?'':eligible<5?'Very small sample; interpret with particular caution':eligible<10?'Preliminary; below the suggested comparison threshold':eligible<30?'Preliminary comparative estimate':eligible<50?'More informative comparative estimate; still limited':'More informative comparative estimate';
   const hint=eligible===null?'':' title="'+esc(level+' (n='+eligible+' known outcomes)')+'"';
   return '<td><div class="dash-cell-bar'+(small?' dash-dei-small':'')+'"'+hint+'><span class="dash-cell-track" aria-hidden="true" title="'+esc('Scale: 0–'+scale+(kind==='rate'?'%':''))+'"><i class="dash-cell-fill '+color+'" style="width:'+width+'%"></i></span><span class="dash-cell-value">'+esc(kind==='index'?v.toFixed(2):v)+'</span></div></td>';
  }).join('')+'</tr>').join('')+'</tbody></table>'+(kinds.some(Boolean)?'<p class="dash-bar-note muted">Bars: counts share a 0–'+max+' scale in this table; rates use 0–100%; DEI uses 0–100. Grand totals excluded from count scale.</p>':'');
 }

 function renderAspectExplorer(rows){
  const aspect=$('dashAspectFilter'),previous=aspect.value,values=[...new Set(all.map(r=>r.aspect))].sort();
  if([...aspect.options].map(o=>o.value).join('|')!==['',...values].join('|')){aspect.replaceChildren(new Option('All aspects',''),...values.map(x=>new Option(x,x)));aspect.value=values.includes(previous)?previous:'';}restoreSelect('dashAspectFilter');
  const row=$('dashSliceRows').value,col=$('dashSliceCols').value;
  const t=A.crossTab(rows,row,col,aspect.value);
  $('dashSliceNote').textContent=t.total+' reviews · '+([row,col].some(x=>['official','internal'].includes(x))?'P2U only; P2P excluded.':'All selected targets.')+' Counts, not rates.';
  table('dashSliceTable',[['label',$('dashSliceRows').selectedOptions[0].textContent],...t.columns.map((c,i)=>[r=>r.values[i],c]),['total','Total']],[...t.rows,...(t.total?[{label:'Total',values:t.totals,total:t.total}]:[])]);
 }
 let scopedRows=[];
 const fmt=v=>v===null?'—':Number(v).toFixed(2);
 function renderServiceLab(rows){
  const id=$('labMeasure').value,d=A.measures[id],input=id==='angle'?scopedAngles:rows,source=A.measureRows(input,id),obs=A.observations(input,id),s=A.describe(obs,id);
  const skipped=source.filter(r=>!r.conclusive&&!r.measurementConfirmed).length,missing=source.filter(r=>(r.conclusive||r.measurementConfirmed)&&!Number.isFinite(r[id])).length;
  $('labScope').textContent=d.label+' · '+d.unit+' · '+s.n+' valid measurements · '+skipped+' non-conclusive/unknown measurement excluded · '+missing+' missing/invalid measurement(s). '+(id==='angle'?'Dashboard source: '+$('dashAngleSource').selectedOptions[0].textContent+'; unknown challenge outcomes retained for measured geometry only. ': '')+(id==='trajectory'?'Minimum visibility during trajectory; 0% = fault under current recording convention.':id==='strike'?'100% = legal under current recording convention.':id==='angle'?'Legal ≤ 30°.':'Legal ≥ 16 cm.');
  const cards=[['Measured',s.n],['Legal',s.legal],['Fault',s.fault],['Fault share',percent(s.faultRate)],['Mean',fmt(s.mean)],['Median',fmt(s.median)],['Min',fmt(s.min)],['Max',fmt(s.max)],['Mean signed legal margin',fmt(s.meanMargin)]];
  $('labKpis').innerHTML=cards.map(([k,v])=>'<div class="dash-kpi"><span>'+esc(k)+'</span><strong>'+esc(v)+'</strong></div>').join('');
  $('labQuartileKpis').innerHTML=[['Q1',fmt(s.q1)],['Q3',fmt(s.q3)],['Sample SD',fmt(s.sd)],['IQR',fmt(s.q1===null?null:s.q3-s.q1)]].map(([k,v])=>'<div class="dash-kpi"><span>'+esc(k)+'</span><strong>'+esc(v)+'</strong></div>').join('');
  const bins=A.distribution(obs,id),max=Math.max(1,...bins.map(x=>x.n));
  $('labHistogram').innerHTML=bins.map(b=>'<div class="dash-aspect-row"><span>'+esc(b.label+' '+d.unit)+'</span><div class="lab-stack" title="Legal '+b.legal+'; fault '+b.fault+'"><i class="lab-legal" style="width:'+100*b.legal/max+'%"></i><i class="lab-fault" style="width:'+100*b.fault/max+'%"></i></div><b>'+b.n+'</b></div>').join('');
  table('labBins',[['label','Range ('+d.unit+')'],['n','n'],['legal','Legal'],['fault','Fault'],['successful','Successful'],['unsuccessful','Unsuccessful']],bins);
  const min=d.type===5?0:Math.min(0,s.min??0),maxV=d.type===5?100:Math.max(d.threshold*1.15,s.max??0,1),pos=v=>100*(v-min)/(maxV-min);
  $('labBoxplot').innerHTML=s.n?'<div class="lab-boxplot" role="img" aria-label="'+esc('Min '+fmt(s.min)+', Q1 '+fmt(s.q1)+', median '+fmt(s.median)+', Q3 '+fmt(s.q3)+', max '+fmt(s.max))+'"><span class="lab-threshold" style="left:'+pos(d.threshold)+'%"></span><span class="lab-whisker" style="left:'+pos(s.min)+'%;width:'+(pos(s.max)-pos(s.min))+'%"></span><span class="lab-quartile" style="left:'+pos(s.q1)+'%;width:'+(pos(s.q3)-pos(s.q1))+'%"></span><span class="lab-median" style="left:'+pos(s.median)+'%"></span><span class="lab-dot" style="left:'+pos(s.min)+'%"></span><span class="lab-dot" style="left:'+pos(s.max)+'%"></span></div><div class="row between muted"><small>'+fmt(min)+' '+d.unit+'</small><small>Reference '+d.threshold+' '+d.unit+'</small><small>'+fmt(maxV)+' '+d.unit+'</small></div>':'<p class="muted">No valid measurements.</p>';
  const dim=$('labGroup').value,groups=A.measureGroups(obs,id,dim);
  table('labGroups',[['label',$('labGroup').selectedOptions[0].textContent],['n','n'],['legal','Legal'],['fault','Fault'],[r=>percent(r.faultRate),'Fault share'],[r=>fmt(r.min),'Min'],[r=>fmt(r.median),'Median'],[r=>fmt(r.max),'Max'],[r=>fmt(r.mean),'Mean'],[r=>fmt(r.meanMargin),'Mean margin'],['successful','Successful'],['unsuccessful','Unsuccessful']],groups);
  table('labQuartileGroups',[['label',$('labGroup').selectedOptions[0].textContent],['n','n'],[r=>fmt(r.min),'Min'],[r=>fmt(r.q1),'Q1'],[r=>fmt(r.median),'Median'],[r=>fmt(r.q3),'Q3'],[r=>fmt(r.max),'Max'],[r=>fmt(r.q1===null?null:r.q3-r.q1),'IQR'],[r=>fmt(r.sd),'Sample SD']],groups);
  table('labObservations',[['day','Date'],['table','Table'],['challengerName','Challenger'],['subjectName','Subject player'],[r=>A.dimensions.official(r),'Calling official'],[r=>A.dimensions.target(r),'Target'],[r=>A.dimensions.discipline(r),'Discipline'],[r=>fmt(r.value),'Value ('+d.unit+')'],[r=>fmt(d.margin(r.value)),'Signed margin'],[r=>d.legal(r.value)?'Legal':'Fault','Measured class'],['outcome','Recorded outcome'],[r=>r.source||'TTR Log','Source'],[r=>r.playerLink==='unique_angle_candidate'?'Candidate':r.playerLink||'','Subject link']],obs.slice().sort((a,b)=>a.value-b.value));
 }

 const chartColors=['#89bfff','#eab76b','#b4a0e8','#80e2cc','#e5a2bf','#8fcbd3','#c9c88a','#a0afc1'];
 const outcomeColors={Unfavorable:'#ff9797',Successful:'#80e2cc',Unsuccessful:'#ff9797',Correct:'#80e2cc',Wrong:'#ff9797',Inconclusive:'#a0afc1',P2U:'#89bfff',P2P:'#eab76b',Unknown:'#a0afc1'};
 const seriesColor=(label,i,dim)=>['external','internal','target','playerOutcome'].includes(dim)&&outcomeColors[label]?outcomeColors[label]:chartColors[i%chartColors.length];
 function renderSliceCharts(rows){
  const mode=$('sliceChartMode').value,measure=mode==='measure'?$('sliceChartMeasure').value:'',row=$('sliceChartRow').value,series=$('sliceChartSeries').value;
  $('sliceMeasureWrap').hidden=!measure;
  const aspect=$('sliceChartAspect'),prior=aspect.value,aspects=[...new Set(all.map(r=>r.aspect))].sort();
  if([...aspect.options].map(o=>o.value).join('|')!==['',...aspects].join('|')){aspect.replaceChildren(new Option('All aspects',''),...aspects.map(x=>new Option(x,x)));aspect.value=aspects.includes(prior)?prior:'';}restoreSelect('sliceChartAspect');
  $('sliceAspectWrap').hidden=!!measure;
  const metricEl=$('sliceChartMetric'),metricOptions=measure?[['count','Measured count'],['legal','Legal count'],['fault','Fault count'],['faultRate','Fault share (%)'],['mean','Mean'],['median','Median'],['margin','Mean signed legal margin']]:[['count','Challenge count']];
  if([...metricEl.options].map(o=>o.value).join('|')!==metricOptions.map(x=>x[0]).join('|')){const prev=metricEl.value;metricEl.replaceChildren(...metricOptions.map(([v,l])=>new Option(l,v)));metricEl.value=metricOptions.some(x=>x[0]===prev)?prev:'count';}restoreSelect('sliceChartMetric');
  const metric=metricEl.value,additive=['count','legal','fault'].includes(metric),styleEl=$('sliceChartStyle');
  const styles=additive?[['grouped','Grouped bars'],['stacked','Stacked bars'],...(metric==='count'?[['share','100% stacked bars']]:[])]:[['grouped','Grouped bars']];
  if([...styleEl.options].map(o=>o.value).join('|')!==styles.map(x=>x[0]).join('|')){const prev=styleEl.value;styleEl.replaceChildren(...styles.map(([v,l])=>new Option(l,v)));styleEl.value=styles.some(x=>x[0]===prev)?prev:'grouped';}restoreSelect('sliceChartStyle');
  const style=styleEl.value,share=style==='share',data=A.sliceChartData(measure==='angle'?scopedAngles:rows,{row,series,aspect:measure?'':aspect.value,measure,metric,share});
  const host=$('sliceChartPlot'),legend=$('sliceChartLegend'),note=$('sliceChartNote'),axis=$('sliceChartAxis');
  host.replaceChildren();legend.replaceChildren();axis.textContent='';$('sliceChartValues').replaceChildren();
  if(data.error){note.textContent=data.error;return;}
  note.textContent=data.total+' '+(measure?'valid measurements':'reviews')+(measure?' / '+data.scoped+' selected observations':'')+' · '+(data.p2uOnly?'P2U only; P2P excluded.':'Selected challenge targets.')+(share?' Each group totals 100%; denominator is its observation count.':'')+(metric==='faultRate'?' Denominator: valid measurements in each cell.':'')+(measure?' · '+A.measures[measure].label:'');
  if(!data.rows.length){host.textContent='No observations in the selected scope.';return;}
  // Bound the legend and mark omitted groups explicitly; never combine categories into an unlabeled remainder.
  const limit=12;
  if(data.columns.length>limit){note.textContent+=' Too many series ('+data.columns.length+'). Select a lower-cardinality series (e.g. outcome or call type), or swap grouping and series. Full values are below.';}
  const fmtValue=v=>v===null?'—':Number.isInteger(v)&&!data.unit?String(v):v.toFixed(data.unit==='%'?1:2)+(data.unit?' '+data.unit:'');
  table('sliceChartValues',[['label',$('sliceChartRow').selectedOptions[0].textContent],...data.columns.map((c,i)=>[r=>fmtValue(r.values[i].value)+' (n='+r.values[i].n+')',c]),['total','Observations']],data.rows);
  if(data.columns.length>limit)return;
  const colors=data.columns.map((c,i)=>seriesColor(c,i,series));
  legend.innerHTML=data.columns.map((c,i)=>'<span><i style="background:'+colors[i]+'"></i>'+esc(c)+'</span>').join('');
  const stacked=style!=='grouped',numbers=data.rows.flatMap(r=>r.values.map(x=>x.value).filter(x=>x!==null));
  const min=stacked?0:Math.min(0,...numbers),max=share||metric==='faultRate'?100:Math.max(0,...(stacked?data.rows.map(r=>r.values.reduce((s,x)=>s+(x.value??0),0)):numbers));
  const span=max-min||1,zero=100*(0-min)/span;
  axis.textContent=(metricEl.selectedOptions[0].textContent)+' · scale '+fmtValue(min)+' to '+fmtValue(max);
  host.innerHTML=data.rows.map(r=>{
   let body='';
   if(stacked){
    let left=0;
    body='<div class="slice-track">'+r.values.map((x,i)=>{const w=100*(x.value??0)/span,at=left;left+=w;return '<i tabindex="0" class="slice-mark" style="left:'+at+'%;width:'+w+'%;background:'+colors[i]+'" title="'+esc(data.columns[i]+': '+fmtValue(x.value)+' · n='+x.n)+'"></i>';}).join('')+'</div><small class="slice-total">'+esc(share?'100%':fmtValue(r.values.reduce((s,x)=>s+(x.value??0),0)))+'</small>';
   }else{
    body=r.values.map((x,i)=>{const val=x.value,p=val===null?zero:100*(val-min)/span,left=Math.min(zero,p),width=Math.abs(p-zero);return '<div class="slice-series-row"><span class="slice-series-name">'+esc(data.columns[i])+'</span><div class="slice-track"><span class="slice-zero" style="left:'+zero+'%"></span>'+(val===null?'':'<i tabindex="0" class="slice-mark" style="left:'+left+'%;width:'+width+'%;background:'+colors[i]+'" title="'+esc(r.label+' · '+data.columns[i]+': '+fmtValue(val)+' · n='+x.n)+'"></i>')+'</div><small class="slice-total">'+esc(fmtValue(val))+'</small></div>';}).join('');
   }
   return '<div class="slice-group"><strong>'+esc(r.label)+'</strong><div class="'+(stacked?'slice-stacked-row':'slice-series-list')+'">'+body+'</div></div>';
  }).join('');
 }
 window.renderTTRResearch=rows=>{scopedRows=rows;renderAspectExplorer(rows);renderServiceLab(rows);renderSliceCharts(rows);};
 ['sliceChartMode','sliceChartMeasure','sliceChartAspect','sliceChartRow','sliceChartSeries','sliceChartMetric','sliceChartStyle'].forEach(id=>$(id).addEventListener('change',()=>renderSliceCharts(scopedRows)));
 ['dashAspectFilter','dashSliceRows','dashSliceCols'].forEach(id=>$(id).addEventListener('change',()=>renderAspectExplorer(scopedRows)));
 ['labMeasure','labGroup'].forEach(id=>$(id).addEventListener('change',()=>renderServiceLab(scopedRows)));
 function render(){
  const combinedMode=$('dashAngleSource').value==='combined';all=combinedMode?combined:native;const filters={day:$('dashDay').value,table:$('dashTable').value,target:$('dashTarget').value},base=A.filterRows(all,filters),def={...themeDefs[activeTheme]};if(combinedMode&&activeTheme==='team'){def.dimension='subjectTeam';def.entity='Subject team';}if(combinedMode&&activeTheme==='player'){def.dimension='subject';def.entity='Subject player';}
  const el=$('dashThemeEntity'),available=A.thematicGroups(base,activeTheme,combinedMode).map(g=>g.label).sort((a,b)=>a.localeCompare(b)),prior=themeSelections[activeTheme];
  if([...el.options].map(o=>o.value).join('|')!==['',...available].join('|'))el.replaceChildren(new Option('All '+(activeTheme==='umpire'?'officials':activeTheme==='aspect'?'aspects':activeTheme==='team'?'teams':'players'),''),...available.map(x=>new Option(x,x)));
  // Update placeholder even when two themes have identical available labels.
  el.options[0].textContent='All '+(activeTheme==='umpire'?'officials':activeTheme==='aspect'?'aspects':activeTheme==='team'?'teams':'players');
  el.value=available.includes(prior)?prior:'';
  $('dashThemeLabel').textContent=def.entity;
  $('dashThemeTitle').textContent=def.label+' analytics';
  $('dashThemeNote').textContent=activeTheme==='umpire'?'P2U only · attributed to the actual calling U/AU, not both officials.':activeTheme==='team'?(combinedMode?'Team of the subject player; candidate links are labelled in measurement details.':'Team of the challenger, from competition entries.') :activeTheme==='player'?(combinedMode?'Subject player; unique-angle links from Google Sheets are provisional.':'Player initiating the challenge; subject player remains separately selectable in charts.'):'All challenge aspects; categorical and measured analysis.';
  document.querySelectorAll('[data-dash-theme]').forEach(b=>{const on=b.dataset.dashTheme===activeTheme;b.classList.toggle('active',on);b.setAttribute('aria-selected',String(on));b.tabIndex=on?0:-1;});
  document.querySelectorAll('[data-dash-topics]').forEach(e=>e.hidden=!e.dataset.dashTopics.split(' ').includes(activeTheme));
  const rows=A.thematicRows(base,activeTheme,el.value,combinedMode).rows,m=A.metrics(rows);scopedAngles=rows;
  $('dashAngleSourceNote').textContent=combinedMode?(combinedLoadedAt?'Combined · '+rows.length+' observations in scope · '+rows.filter(r=>r.source==='Google Sheets').length+' supplementary. ':'Combined not loaded. ')+combinedError+' Unknown date/table excluded by specific filters; unknown outcomes excluded from decision rates. Player/team tabs use subject attribution; provisional links remain candidates. Pending reviews excluded.':'Original TTR Log records only; player/team tabs use challenger attribution.';
  const tg=A.thematicGroups(rows,activeTheme,combinedMode);if(activeTheme==='umpire'){for(const g of tg){g.dei=A.decisionEfficiency(g);}tg.sort((a,b)=>(a.dei===null)-(b.dei===null)||(b.dei??0)-(a.dei??0)||b.officialRetentionRate.d-a.officialRetentionRate.d||a.label.localeCompare(b.label));}
  const cols=activeTheme==='umpire'?[['label',def.entity],['total','Calls'],['officialConfirmed','Correct'],['officialOverturned','Wrong'],['officialInconclusive','Inconclusive'],[r=>rate(r.officialRetentionRate),'Retained / known outcome'],['dei','DEI']]:[['label',def.entity],['total','Challenges'],['official','P2U'],['p2p','P2P'],['successful','Successful'],['unsuccessful','Unsuccessful'],['inconclusive','Inconclusive'],[r=>r.successful+r.unsuccessful?(100*r.successful/(r.successful+r.unsuccessful)).toFixed(1)+'% ('+r.successful+'/'+(r.successful+r.unsuccessful)+')':'—','Successful / conclusive']];
  table('dashThemeSummary',cols,tg);$('dashDeiNote').hidden=activeTheme!=='umpire';
  const matrix=A.crossTab(rows,def.dimension,'aspect');
  table('dashThemeAspects',[['label',def.entity],...matrix.columns.map((c,i)=>[r=>r.values[i],c]),['total','Total']],matrix.rows);
  $('dashThemeAspectMatrix').hidden=activeTheme==='aspect';

  const stamp=combinedMode?combinedLoadedAt:loadedAt;$('dashUpdated').textContent=stamp?'Supabase · Last successful refresh: '+stamp.toLocaleString('en-GB',{timeZone:'Asia/Shanghai',hourCycle:'h23'})+' (UTC+8)':'Supabase · Waiting for first successful load';
  const cards=[[combinedMode?'Total observations':'Total challenges',m.total,combinedMode?'Original + reconciled supplementary':'All recorded reviews'],['Service-related',percent(m.serviceRate),m.service+' / '+m.total+' reviews'],['U/AU decisions retained',percent(m.officialRetentionRate),m.officialRetentionRate.n+' / '+m.officialRetentionRate.d+' known outcomes'],['P2P challenges successful',percent(m.p2pRate),m.p2pRate.n+' / '+m.p2pRate.d+' conclusive P2P'],['U/AU challenges',m.official,'Including inconclusive'],['P2P challenges',m.p2p,'Including inconclusive'],['Inconclusive',m.inconclusive,'Initial call retained; unfavorable to challenger'],['Successful challenges',m.successful,'U/AU and P2P combined'],['Unknown outcome',m.unknownOutcome,'Not included in decision rates'],['Unknown target',m.unknownTarget,'Not attributed to P2U or P2P']];
  $('dashKpis').innerHTML=cards.map(([label,value,detail])=>'<div class="dash-kpi"><span>'+esc(label)+'</span><strong>'+esc(value)+'</strong><small>'+esc(detail)+'</small></div>').join('');
  const dateGroups=A.group(rows,r=>r.day||'Unknown date').sort((a,b)=>a.label.localeCompare(b.label));
  // Include scheduled dates with zero reviews, without representing them as completed matches.
  const dates=[...new Set(matches.filter(m=>(!filters.day||m.match_date===filters.day)&&(!filters.table||String(m.table_number)===filters.table)).map(m=>m.match_date))].sort();
  for(const d of dates)if(!dateGroups.some(g=>g.label===d))dateGroups.push({label:d,...A.metrics([])});
  dateGroups.sort((a,b)=>a.label.localeCompare(b.label));
  const columns=[['label','Date'],['total','Total'],['official','U/AU'],['p2p','P2P'],['inconclusive','Inconclusive'],[r=>rate(r.officialRetentionRate),'U/AU retained'],[r=>rate(r.p2pRate),'P2P successful']];
  table('dashDaily',columns,dateGroups);
  const aspects=A.group(rows,'aspect').sort((a,b)=>b.total-a.total||a.label.localeCompare(b.label));
  $('dashAspectBars').innerHTML=aspects.map(g=>'<div class="dash-aspect-row"><span>'+esc(g.label)+'</span><div class="dash-track"><i style="width:'+100*g.total/Math.max(1,m.total)+'%"></i></div><b>'+g.total+'</b></div>').join('');
  table('dashAspects',[['label','Challenge aspect'],['total','Total'],['officialRetained','U/AU retained'],['officialOverturned','U/AU overturned'],['p2pCorrect','P2P successful'],['p2pIncorrect','P2P unsuccessful'],['inconclusive','Inconclusive']],aspects);
  const officials=A.group(rows.filter(r=>r.challenge_target==='official'),r=>r.callerName||'Unknown calling official').sort((a,b)=>b.total-a.total||a.label.localeCompare(b.label));
  table('dashOfficials',[['label','Calling official'],['total','Calls'],['officialConfirmed','Correct'],['officialOverturned','Wrong'],['officialInconclusive','Inconclusive'],[r=>rate(r.officialRetentionRate),'Retained / known outcome']],officials);
  const p2p=A.group(rows.filter(r=>r.challenge_target==='opponent'),'aspect').sort((a,b)=>b.total-a.total);
  table('dashP2P',[['label','Challenge aspect'],['total','P2P'],['p2pCorrect','Successful'],['p2pIncorrect','Unsuccessful'],['inconclusive','Inconclusive'],[r=>rate(r.p2pRate),'Success rate']],p2p);
  const measures=[{label:'Service toss angle (°)',values:A.observations(scopedAngles,'angle').map(r=>r.value),fault:v=>v>30},{label:'Service toss height (cm)',values:rows.filter(r=>Number(r.challenge_type_id)===3&&r.conclusive&&r.height!==null).map(r=>r.height),fault:v=>v<16}].map(x=>({label:x.label,n:x.values.length,faults:x.values.filter(x.fault).length,min:x.values.length?Math.min(...x.values).toFixed(2):'—',max:x.values.length?Math.max(...x.values).toFixed(2):'—',mean:x.values.length?(x.values.reduce((s,v)=>s+v,0)/x.values.length).toFixed(2):'—'}));
  table('dashService',[['label','Measurement'],['n','Measured'],['faults','Beyond legal limit'],['min','Min'],['max','Max'],['mean','Mean']],measures);
  const players=A.group(rows,combinedMode?'subjectName':'challengerName').sort((a,b)=>b.total-a.total||a.label.localeCompare(b.label));
  table('dashPlayers',[['label',combinedMode?'Subject player':'Challenger'],['total','Challenges'],['successful','Successful'],['playerUnfavorable','Unfavorable']],players);
  const recent=rows.filter(r=>r.created_at).sort((a,b)=>String(b.created_at).localeCompare(String(a.created_at))).slice(0,10);
  table('dashRecent',[['day','Date'],['table','Table'],[r=>[r.teamA,r.teamB].filter(Boolean).join(' / '),'Match'],['challengerName','Challenger'],['aspect','Aspect'],[r=>r.challenge_target==='opponent'?'P2P':r.callerName||'Unknown','Caller'],['outcome','Outcome']],recent);
  window.renderTTRResearch(rows);
  const q=A.quality(rows),issues=q.reduce((s,x)=>s+x.count,0);
  $('dashQualityStatus').textContent=issues?issues+' flagged checks (may overlap)':'No issues detected by the current checks';
  $('dashQualityStatus').classList.toggle('error',issues>0);
  table('dashQuality',[['name','Validation check'],['count','Flagged records']],q);
 }
 window.renderTTRDashboard=(input)=>{native=A.normalizeReviews(input.reviews,input.matches,input.officials,input.players,input.types,input.entries||[]);combined=A.normalizeObservations(input.combinedObservations||[],input.types);all=$('dashAngleSource').value==='combined'?combined:native;matches=input.matches;loadedAt=input.loadedAt;combinedLoadedAt=input.combinedObservationsLoadedAt;combinedError=input.combinedObservationsError||'';const el=$('dashDay'),prior=el.value,days=[...new Set([...matches.map(m=>m.match_date),...all.map(r=>r.day)].filter(Boolean))].sort();if([...el.options].map(o=>o.value).join('|')!==['',...days].join('|')){el.replaceChildren(new Option('All dates',''),...days.map(d=>new Option(d,d)));el.value=days.includes(prior)?prior:'';}restoreSelect('dashDay');render();pendingState=null;};

 const themeTabs=[...document.querySelectorAll('[data-dash-theme]')];
 function selectTheme(tab){
  activeTheme=tab;const d={...themeDefs[tab]};if($('dashAngleSource').value==='combined'){if(tab==='team')d.dimension='subjectTeam';if(tab==='player')d.dimension='subject';}
  $('dashSliceRows').value=d.dimension;$('dashSliceCols').value=d.outcome;
  $('sliceChartMode').value='categorical';$('sliceChartRow').value=d.dimension;$('sliceChartSeries').value=d.outcome;
  $('labGroup').value=tab==='aspect'?'day':tab==='team'?'subjectTeam':tab==='player'?'subject':d.dimension;
  $('dashAspectFilter').value='';$('sliceChartAspect').value='';
  render();
 }
 themeTabs.forEach(b=>{b.addEventListener('click',()=>selectTheme(b.dataset.dashTheme));b.addEventListener('keydown',e=>{if(!['ArrowLeft','ArrowRight','Home','End'].includes(e.key))return;e.preventDefault();const i=themeTabs.indexOf(b),j=e.key==='Home'?0:e.key==='End'?themeTabs.length-1:(i+(e.key==='ArrowRight'?1:-1)+themeTabs.length)%themeTabs.length;selectTheme(themeTabs[j].dataset.dashTheme);themeTabs[j].focus();});});
 $('dashThemeEntity').addEventListener('change',()=>{themeSelections[activeTheme]=$('dashThemeEntity').value;render();});
 ['dashDay','dashTable','dashTarget'].forEach(id=>$(id).addEventListener('change',render));$('dashAngleSource').addEventListener('change',()=>{themeSelections.team='';themeSelections.player='';selectTheme(activeTheme);});
})();
