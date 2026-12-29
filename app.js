'use strict';
const page=document.body.dataset.page;
const perfLog=window.TTRPerf;perfLog.init(page);perfLog.mark('startup.appStart');
const pageUrls={tournament:'tournament.html',schedule:'schedule.html',entry:'index.html',journal:'journal.html',dashboard:'dashboard.html',statistics:'statistics.html',export:'export.html',loginLog:'login-log.html'};
const db=window.stagingDB;
const C='chengdu-2026', $=id=>document.getElementById(id), v=id=>$(id).value, num=id=>v(id)===''?null:Number(v(id)), esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let reviewsLoadedAt=null,combinedAngles=null,combinedAnglesLoadedAt=null,combinedAnglesError='',combinedObservations=null,combinedObservationsLoadedAt=null,combinedObservationsError='',reviewLoadSequence=0;
let canViewLoginLog=false,loginLogLoading=false,loginAuditWarning='';
let user,role,types=[],decisions=[],teams=[],players=[],entries=[],officials=[],matches=[],reviews=[],type=null,editing=null,version=null,channel=null,busy=false,pendingId=null,loading=false;
let formBaseline=null, leaving=false, workspaceReady=false, accessValidated=false;
const permissions=window.TTRPermissions;
let permissionContext=null,authorizationTask=null,authorizationChecking=false;
function can(permission,record){return !leaving&&!authorizationChecking&&permissions?.can(permission,permissionContext,record)===true;}
function canEditReview(record){return !leaving&&!authorizationChecking&&permissions?.canEdit(permissionContext,record)===true;}
function requirePermission(permission,record){if(!accessValidated||!workspaceReady||!can(permission,record))throw Error('Access denied.');}
function requireEdit(record){if(!accessValidated||!workspaceReady||!canEditReview(record))throw Error('Access denied.');}
function defaultPage(){return pageUrls[permissions?.landing(permissionContext)||'journal'];}
let displayName=null,displayNameFor=null;function stampTime(d){const p=n=>String(n).padStart(2,'0');return p(d.getDate())+'.'+p(d.getMonth()+1)+'.'+d.getFullYear()+' '+p(d.getHours())+':'+p(d.getMinutes())+':'+p(d.getSeconds());}function updateIdentity(){if(!user||!permissionContext)return;const view=window.TTRRoleUI.describe(permissionContext);const parts=[(displayNameFor===user.id&&displayName)||user.email,view.name];if(reviewsLoadedAt instanceof Date&&!isNaN(reviewsLoadedAt))parts.push('Last updated '+stampTime(reviewsLoadedAt));$('identity').textContent=parts.join(' · ');}async function resolveDisplayName(){const u=user;if(!u?.email||displayNameFor===u.id||!crypto?.subtle)return;try{const h=[...new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(u.email.trim().toLowerCase())))].map(b=>b.toString(16).padStart(2,'0')).join('');if(user!==u)return;displayName=(window.TTRPeople||{})[h]||null;displayNameFor=u.id;updateIdentity();}catch{}}function applyRoleUI(){const view=window.TTRRoleUI.describe(permissionContext);updateIdentity();void resolveDisplayName();$('accessMode').textContent=view.note;$('accessMode').hidden=!view.note;window.TTRRoleUI.applyNavigation(document.querySelector('#app nav'),permissionContext);if(page==='entry')$('scheduleEdit').hidden=!can('schedule.manage');}
function redirectDenied(message,destination=defaultPage()){try{sessionStorage.setItem('ttr-staging-access-notice',JSON.stringify({userId:user.id,destination,message}));}catch{}clearDataCache();leaving=true;location.replace(destination);}
function consumeAccessNotice(){try{const raw=sessionStorage.getItem('ttr-staging-access-notice');if(!raw)return;sessionStorage.removeItem('ttr-staging-access-notice');const n=JSON.parse(raw);if(n.userId===user.id&&n.destination===pageUrls[page]&&typeof n.message==='string'){$('accessNotice').textContent=n.message;$('accessNotice').hidden=false;}}catch{}}
function formFingerprint(){return JSON.stringify([type,editing,...Array.from($('reviewForm').querySelectorAll('input,select,textarea')).filter(e=>e.type!=='file').map(e=>[e.id,e.value,e.checked])]);}
function markFormClean(){if(page==='entry')formBaseline=formFingerprint();}
function hasUnsavedForm(){return page==='entry'&&formBaseline!==null&&(busy||formFingerprint()!==formBaseline);}
function clearEditUrl(){const url=new URL(location.href);if(url.searchParams.has('edit')){url.searchParams.delete('edit');history.replaceState(null,'',url);}}
window.addEventListener('beforeunload',e=>{if(!leaving&&hasUnsavedForm()){e.preventDefault();e.returnValue='';}});
window.addEventListener('pagehide',e=>{if(e.persisted)$('app').hidden=true;});
window.addEventListener('pageshow',e=>{if(e.persisted){$('app').hidden=true;leaving=true;location.reload();}});
function filterKey(){return 'ttr-staging-filters-v1:'+C+':'+user.id+':'+page;}
function readFilters(){try{return JSON.parse(sessionStorage.getItem(filterKey())||'{}')||{}}catch{return {}}}
function saveFilters(){if(!user||!workspaceReady||!['dashboard','statistics'].includes(page))return;try{let state=page==='dashboard'?window.captureDashboardState?.():window.captureAngleState?.();if(page==='statistics')state={...state,statisticsTable};sessionStorage.setItem(filterKey(),JSON.stringify(state||{}));}catch{}}
window.addEventListener('pagehide',saveFilters);
const categories=['U/AU call correct','U/AU call NOT correct','Challenging opponent correct','Challenging opponent NOT correct','Inconclusive'];
function workspaceView(state,message=''){
 const panel=$(page), loader=$('workspaceLoading'), ready=state==='ready';
 workspaceReady=ready;
 panel.hidden=!ready;
 panel.inert=!ready;
 panel.setAttribute('aria-busy',String(state==='loading'));
 loader.hidden=ready||state==='closed';
 loader.dataset.error=String(state==='error');
 $('workspaceRetry').hidden=state!=='error';
 $('workspaceLoadingText').textContent=message||'Loading page data…';
}
function showWorkspaceShell(){
 if(leaving)return;
 applyRoleUI();consumeAccessNotice();
 workspaceView('loading');
 authView('authenticated');
 perfLog.mark('navigation.ready');
 window.TTRResources.bind(document.querySelector('#app nav'),()=>accessValidated&&!leaving);
}
function authView(state,message=''){
 const loadingEl=$('authLoading');
 if(state!=='authenticated'){accessValidated=false;permissionContext=null;workspaceView('closed');$('identity').textContent='Chengdu 2026 · Tables 1 & 2';$('accessMode').hidden=true;$('accessMode').textContent='';$('accessNotice').hidden=true;$('accessNotice').textContent='';window.TTRRoleUI.applyNavigation(document.querySelector('#app nav'),null);}
 loadingEl.hidden=state!=='initializing'&&state!=='error';
 $('login').hidden=state!=='unauthenticated';
 $('app').hidden=state!=='authenticated';
 $('logout').hidden=state!=='authenticated'&&!(state==='error'&&user);
 loadingEl.dataset.error=String(state==='error');
 $('authRetry').hidden=state!=='error';
 $('authLoadingText').textContent=message||'Checking session…';
}
function authFailure(e){if(leaving)return;const message=e?.message||'Unable to restore session. Please retry.';if(accessValidated){workspaceView('error',message);}else{authView('error',message);}status(message,true);}
const status=(s,error=false)=>{$('status').textContent=s;$('status').className=error?'error':''};
function opts(id,items,selected='',placeholder='Select…'){let el=$(id);el.replaceChildren(new Option(placeholder,''));for(const [value,label] of items)el.add(new Option(label,value));el.value=String(selected??'');}
// Array identity is the dataset revision: applyRefs/applyReviews replace arrays.
const lookupIndexes=new WeakMap();
function lookup(list,id,stringKey=false){
 let maps=lookupIndexes.get(list);if(!maps){maps={};lookupIndexes.set(list,maps);}
 const slot=stringKey?'string':'strict';
 if(!maps[slot]){const m=new Map();for(const row of list){const k=stringKey?String(row.id):row.id;if(!m.has(k))m.set(k,row);}maps[slot]=m;}
 return maps[slot].get(stringKey?String(id):id);
}
function name(list,id){return lookup(list,id,true)?.name??''}
function matchBy(id){return lookup(matches,id,true)}
function typeLabel(id){return lookup(types,id)?.label??''}
function decisionLabel(id){return lookup(decisions,id)?.label??''}
let reviewIndexSource=null,reviewGroups=new Map(),reviewStringCounts=new Map();
function ensureReviewIndex(){
 if(reviewIndexSource===reviews)return;
 reviewGroups=new Map();reviewStringCounts=new Map();
 for(const r of reviews){
  let group=reviewGroups.get(r.match_id);if(!group){group={rows:[],positions:new Map()};reviewGroups.set(r.match_id,group);}
  group.rows.push(r);
  const k=String(r.match_id);reviewStringCounts.set(k,(reviewStringCounts.get(k)||0)+1);
 }
 for(const group of reviewGroups.values()){
  group.rows.sort((a,b)=>a.created_at.localeCompare(b.created_at)||a.id.localeCompare(b.id));
  group.rows.forEach((r,i)=>{if(!group.positions.has(r.id))group.positions.set(r.id,i+1);});
 }
 reviewIndexSource=reviews;
}
function reviewById(id){return lookup(reviews,id);}
function getCategory(target,outcome){return outcome==='inconclusive'?categories[4]:!outcome?'':target==='official'?(outcome==='successful'?categories[1]:categories[0]):(outcome==='successful'?categories[2]:categories[3]);}
async function rows(table,modify=q=>q){let all=[];for(let from=0;;from+=500){let {data,error}=await perfLog.measure('db.request',()=>modify(db.from(table).select('*')).range(from,from+499),{table});if(leaving)throw Error('Authorization context closed.');if(error){handleAuthorizationError(error);throw error;}all.push(...data);if(data.length<500)return all;}}
let dataCache=null,cacheUsed=false;
const staleDatasets=new Set();let swrTask=null,swrWarning='',swrUpdating=false;
function cacheStorage(name){try{return window[name]}catch{return null}}
function clearDataCache(){dataCache?.close();dataCache=null;window.TTRCache.purge(cacheStorage('sessionStorage'));}
function activateDataCache(){dataCache?.close();const storage=cacheStorage('sessionStorage'),signals=cacheStorage('localStorage'),environment='staging';window.TTRCache.retainScope(storage,environment,C,user.id,role);dataCache=window.TTRCache.create({storage,signals,environment,competition:C,userId:user.id,role});}
function invalidateReviewCache(){dataCache?.invalidate(window.TTRCache.reviews);}
function invalidateScheduleCache(){dataCache?.invalidate(['team_matches',...window.TTRCache.reviews]);}
async function dataset(table,modify,allowCache=false){
 const cycle=authCycle,end=perfLog.begin('dataset',{table});
 try{
  const value=dataCache?await dataCache.get(table,()=>rows(table,modify),{force:!allowCache,allowStale:allowCache==='swr'}):{data:await rows(table,modify),at:Date.now(),source:'network'};
  if(!authorizationCurrent(cycle))throw Error('Authorization context closed.');
   if(value.source==='cache')cacheUsed=true;
  if(value.stale)staleDatasets.add(table);
  end({source:value.stale?'stale':value.source,rows:value.data.length,outcome:'ok'});return value;
 }catch(e){end({outcome:'error'});throw e;}
}
async function fetchRefs(allowCache=false){
 const read=(table,modify)=>dataset(table,modify,allowCache).then(x=>x.data);
 const entry=page==='entry', dash=page==='dashboard', full=page==='journal'||page==='export';
 return Promise.all([
 entry||page==='tournament'?read('teams',q=>q.order('code')):[],
 entry||dash||full?read('players',q=>q.order('id')):[],
 entry||dash?read('competition_entries',q=>q.eq('competition_id',C).order('player_id')):[],
 read('officials',q=>q.order('id')),
 read('team_matches',q=>q.eq('competition_id',C).in('table_number',[1,2]).order('match_date').order('scheduled_time').order('id')),
 read('challenge_types',q=>q.order('id')),
 dash?[]:read('review_decisions',q=>q.order('id'))
 ]);}
function applyRefs(result){[teams,players,entries,officials,matches,types,decisions]=result;}
async function loadRefs(allowCache=false){const result=await fetchRefs(allowCache);if(!leaving)applyRefs(result);}
async function fetchReviews(allowCache=false){return Promise.allSettled([dataset('ttr_reviews',q=>q.eq('competition_id',C).order('created_at',{ascending:false}).order('id'),allowCache),page==='dashboard'?dataset('ttr_analytics_angle_observations',q=>q.eq('competition_id',C).order('observation_key'),allowCache):null,page==='dashboard'?dataset('ttr_analytics_observations',q=>q.eq('competition_id',C).order('observation_key'),allowCache):null]);}
function applyReviews([native,combined,unified]){if(native.status==='rejected')throw native.reason;reviews=native.value.data;reviewsLoadedAt=new Date(native.value.at);if(page==='dashboard'&&combined.status==='fulfilled'){combinedAngles=combined.value.data;combinedAnglesLoadedAt=new Date(combined.value.at);combinedAnglesError='';}else if(page==='dashboard'){combinedAnglesError='Combined source refresh failed; '+(combinedAngles===null?'no combined data loaded.':'last successful combined data retained.');console.warn('Combined angle refresh failed',combined.reason?.message);}if(page==='dashboard'&&unified.status==='fulfilled'){combinedObservations=unified.value.data;combinedObservationsLoadedAt=new Date(unified.value.at);combinedObservationsError='';}else if(page==='dashboard'){combinedObservationsError='Combined Dashboard refresh failed; '+(combinedObservations===null?'no combined data loaded.':'last successful combined data retained.');console.warn('Combined Dashboard refresh failed',unified.reason?.message);}}
async function loadReviews(allowCache=false,renderNow=true){const seq=++reviewLoadSequence;const result=await fetchReviews(allowCache);if(leaving||seq!==reviewLoadSequence)return;applyReviews(result);if(renderNow)render();}
let workspaceFetch=null,refreshPending=false;
async function fetchWorkspace(allowCache=false,requireCombined=false){
 if(page==='schedule')return window.TTRSchedule.load();
 if(workspaceFetch)return workspaceFetch;
 const seq=++reviewLoadSequence;
 const task=perfLog.measure('workspace.fetch',async()=>{
  const [refsResult,reviewsResult]=await Promise.allSettled([fetchRefs(allowCache),fetchReviews(allowCache)]);
  if(leaving)return false;
  if(seq!==reviewLoadSequence)throw Error('Data changed during loading. Retry to obtain the latest data.');
  if(refsResult.status==='rejected')throw refsResult.reason;
  if(reviewsResult.status==='rejected')throw reviewsResult.reason;
  if(reviewsResult.value[0].status==='rejected')throw reviewsResult.value[0].reason;
  const optional=page==='dashboard'?reviewsResult.value[2]:page==='statistics'?reviewsResult.value[1]:null;
  if(requireCombined&&optional?.status==='rejected')throw optional.reason;
  applyRefs(refsResult.value);applyReviews(reviewsResult.value);return true;
 });
 workspaceFetch=task;
 try{return await task;}finally{if(workspaceFetch===task)workspaceFetch=null;}
}
function freshnessNote(){
 const el=$('dataFreshness');if(!el)return;
 const messages=[];
 if(swrUpdating)messages.push('Showing cached data · Updating data…');
 if(swrWarning)messages.push(swrWarning);
 if(staleDatasets.size&&!swrUpdating&&!swrWarning)messages.push('Cached data · Refresh recommended.');
 el.textContent=messages.join(' ');el.hidden=!messages.length;
 el.classList.toggle('error',Boolean(swrWarning));
}
function combinedRefreshError(){return page==='dashboard'?combinedObservationsError:page==='statistics'?combinedAnglesError:'';}
function revalidateWorkspace(){
 if(swrTask)return swrTask;
 if(leaving||!accessValidated||!workspaceReady||!staleDatasets.size)return Promise.resolve(false);
 const cycle=authCycle;
 swrUpdating=true;swrWarning='';freshnessNote();const finishSWR=perfLog.begin('workspace.swr');let swrOutcome='cancelled';
 const task=(async()=>{
  try{
   // Normal TTL mode: only expired/missing datasets reach the network.
   if(!await fetchWorkspace(true,true)||leaving||cycle!==authCycle)return false;
   if(combinedRefreshError())throw Error(combinedRefreshError());
   staleDatasets.clear();render();swrOutcome='ok';
   status('Updated · '+reviews.length+' saved reviews · '+(reviewsLoadedAt?.toLocaleTimeString()||''));
   return true;
  }catch(e){
   swrOutcome='error';if(!leaving&&cycle===authCycle){swrWarning='Background update failed. Last available data retained. Use Refresh. '+(e.message||'');}
   return false;
  }finally{
   finishSWR({outcome:swrOutcome});if(cycle===authCycle&&!leaving){swrUpdating=false;freshnessNote();}
  }
 })();
 swrTask=task;
 void task.finally(()=>{if(swrTask===task)swrTask=null;});
 return task;
}
let manualRefreshTask=null;
function refreshWorkspace(){
 if(manualRefreshTask)return manualRefreshTask;
 if(leaving)return Promise.resolve(false);
 const task=(async()=>{
  refreshPending=true;const finishRefresh=perfLog.begin('workspace.refresh');let refreshOutcome='cancelled';
  try{
   if(!await revalidateAuthorization())return false;
   if(swrTask)await swrTask;
   if(leaving)return false;
   cacheUsed=false;
   if(!await fetchWorkspace(false,true)||leaving)return false;
   render();
   if(combinedRefreshError()){swrWarning='Combined refresh failed. Last available data retained. Use Refresh.';freshnessNote();throw Error(combinedRefreshError());}
   staleDatasets.clear();swrWarning='';freshnessNote();
   status('Refreshed · '+reviews.length+' saved reviews');refreshOutcome='ok';return true;
  }catch(e){refreshOutcome='error';if(!leaving){swrWarning='Refresh failed. Last available data retained. Use Refresh. '+(e.message||'');freshnessNote();}throw e;}finally{finishRefresh({outcome:refreshOutcome});refreshPending=false;}
 })();
 manualRefreshTask=task;
 void task.then(()=>{if(manualRefreshTask===task)manualRefreshTask=null;},()=>{if(manualRefreshTask===task)manualRefreshTask=null;});
 return task;
}
window.refreshCombinedAngles=refreshWorkspace;

function resetLoginLogAccess(){
 canViewLoginLog=false;if(permissionContext)permissionContext=permissions.context(user.id,role,false);loginAuditWarning='';$('loginLogTab').hidden=true;if($('loginLog')){$('loginLog').hidden=true;$('loginLogBody').replaceChildren();$('loginLogStatus').textContent='';}$('loginLogWarning').textContent='';$('loginLogWarning').hidden=true;
}
let authCycle=0;
// A changed/invalid authorization context is terminal for this document.
function authorizationCurrent(cycle){return !leaving&&cycle===authCycle;}
function isAuthorizationError(error){return ['42501','PGRST301','PGRST302','PGRST303'].includes(error?.code)||[401,403].includes(Number(error?.status??error?.statusCode));}
function retireAuthorization(message,reload=false){
 if(leaving)return;
 ++authCycle;++reviewLoadSequence;leaving=true;accessValidated=false;permissionContext=null;
 clearDataCache();resetLoginLogAccess();authView('error',message);
 $('app').inert=true;status(message,true);
 if(channel){const old=channel;channel=null;void Promise.resolve().then(()=>db.removeChannel(old)).catch(()=>{});}
 $('authRetry').onclick=()=>location.reload();
 if(reload)location.reload();
}
function revalidateAuthorization(){
 if(authorizationTask)return authorizationTask;
 if(leaving||!accessValidated||!permissionContext)return Promise.resolve(false);
 const cycle=authCycle,previous=permissionContext;
 authorizationChecking=true;$('app').inert=true;
 const task=(async()=>{
  try{
   const {data,error}=await perfLog.measure('auth.revalidate',()=>db.from('profiles').select('role').eq('user_id',previous.userId).single());
   if(!authorizationCurrent(cycle))return false;
   if(error||!permissions.validRole(data?.role)){
    retireAuthorization('Unable to confirm current access. Retry to continue.');return false;
   }
   if(data.role!==previous.role){
    retireAuthorization('Your access role changed. Reloading…',true);return false;
   }
   if(page==='loginLog'){
    const result=await perfLog.measure('auth.loginLogPermission',()=>db.rpc('ttr_can_view_login_log'));
    if(!authorizationCurrent(cycle))return false;
    if(result.error||result.data!==true){retireAuthorization('Login Log access is no longer confirmed. Retry to continue.');return false;}
   }
   return true;
  }catch(e){if(authorizationCurrent(cycle))retireAuthorization('Unable to verify access. Retry to continue.');return false;}
 })();
 authorizationTask=task;
 // Clear the pending lock before awaiting callers resume.
 void task.finally(()=>{if(authorizationTask===task){authorizationTask=null;authorizationChecking=false;if(authorizationCurrent(cycle))$('app').inert=false;}});
 return task;
}
async function confirmWriteResult(error,data,expectedId){
 if(error){if(isAuthorizationError(error))await revalidateAuthorization();throw error;}
 if(!Array.isArray(data)||data.length!==1||(expectedId!=null&&String(data[0]?.id)!==String(expectedId))){
  await revalidateAuthorization();throw Error('Record changed or access denied. Refresh and retry.');
 }
 if(leaving)throw Error('Authorization context closed.');
}
function handleAuthorizationError(error){if(isAuthorizationError(error)&&!leaving&&accessValidated)void revalidateAuthorization();}

function auditCurrent(cycle){return !leaving&&cycle===authCycle&&accessValidated;}
async function recordLoginAudit(cycle){
 try{const result=await perfLog.measure('auth.audit',()=>db.rpc('ttr_log_login'));if(result.error)throw result.error;
  if(auditCurrent(cycle)){loginAuditWarning='';$('loginLogWarning').textContent='';$('loginLogWarning').hidden=true;}
 }catch(e){if(auditCurrent(cycle)){loginAuditWarning='Login audit could not be recorded. Reload to retry.';$('loginLogWarning').textContent=loginAuditWarning;$('loginLogWarning').hidden=false;console.warn('TTR login audit write failed');}}
}
async function checkLoginLogPermission(cycle){
 const result=await perfLog.measure('auth.loginLogPermission',()=>db.rpc('ttr_can_view_login_log'));
 if(leaving||cycle!==authCycle)return false;
 if(result.error)throw result.error;
 permissionContext=permissions.context(user.id,role,result.data===true);
 canViewLoginLog=can('audit.read');
 window.TTRRoleUI.applyNavigation(document.querySelector('#app nav'),permissionContext);
 return canViewLoginLog;
}
function launchLoginAudit(cycle){
 void recordLoginAudit(cycle);
 void checkLoginLogPermission(cycle).catch(()=>{if(auditCurrent(cycle)){canViewLoginLog=false;permissionContext=permissions.context(user.id,role,false);$('loginLogTab').hidden=true;console.warn('TTR login audit access check failed');}});
}
async function loadLoginLog(strict=false,permissionChecked=false){
 if(!can('audit.read')||loginLogLoading)return;
 const cycle=authCycle;
 loginLogLoading=true;$('loginLogRefresh').disabled=true;$('loginLogStatus').textContent='Loading login history…';$('loginLogBody').replaceChildren();
 try{
  if(!permissionChecked){const permission=await perfLog.measure('auth.loginLogPermission',()=>db.rpc('ttr_can_view_login_log'));
  if(leaving)return;
  if(permission.error||permission.data!==true){retireAuthorization('Login Log access is no longer confirmed. Retry to continue.');return;}}
  const {data,error}=await perfLog.measure('auth.loginLogRead',()=>db.from('login_log').select('id,email,role,logged_at').order('logged_at',{ascending:false}).order('id',{ascending:false}).limit(500));
  if(!authorizationCurrent(cycle))return;
  if(error){handleAuthorizationError(error);throw error;}
  const items=data||[];
  $('loginLogBody').innerHTML=items.map(row=>'<tr><td>'+esc(journalAddedTime(row.logged_at))+'</td><td>'+esc(row.email)+'</td><td>'+esc(row.role)+'</td></tr>').join('');
  $('loginLogStatus').textContent=items.length?items.length+' latest session records · UTC+8':'No recorded sessions yet.';
 }catch(e){$('loginLogStatus').textContent='Unable to load login history: '+(e.message||'Request failed');if(strict===true)throw e;}
 finally{loginLogLoading=false;$('loginLogRefresh').disabled=false;}
}
if(page==='loginLog')$('loginLogRefresh').onclick=async()=>{if(await revalidateAuthorization())await loadLoginLog(false,true);};

function tab(id){if(!leaving&&!authorizationChecking&&permissions.canPage(id,permissionContext)&&id!==page)location.assign(pageUrls[id]);}
function context(){let old=v('match');let list=matches.filter(m=>m.match_date===v('day')&&m.table_number===Number(v('table')));opts('match',list.map(m=>[m.id,`${m.scheduled_time.slice(0,5)} ${m.time_qualifier??''} · ${m.team_a??'TBD'} — ${m.team_b??'TBD'}`]),list.some(m=>String(m.id)===old)?old:'');selectMatch();}
function matchCount(){ensureReviewIndex();return reviewStringCounts.get(v('match'))||0;}
function renderMatchCount(){let m=matchBy(v('match'));$('matchCounter').textContent=m?`Team match TTR total: ${matchCount()} · ${editing?'Editing existing review':'Next review (estimated): #'+(matchCount()+1)}`:'Select a team match';}
function rotatedCrew(m,n){return n%2===0?[m?.assistant_umpire_id,m?.umpire_id]:[m?.umpire_id,m?.assistant_umpire_id];}
function applyCrew(){let m=matchBy(v('match'));let [u,a]=rotatedCrew(m,num('individual')||1);$('umpire').value=u??'';$('assistant').value=a??'';$('caller').value=$('p2p').checked?'none':'';}
if(page==='entry'){$('individual').addEventListener('change',applyCrew);$('individual').addEventListener('change',markExhaustedChallengers);}
function eligibleMatchEntries(match,discipline,roster,playerList){
 const sex=['MS','MD'].includes(discipline)?'M':['WS','WD'].includes(discipline)?'F':null;
 const byId=new Map(playerList.map(p=>[String(p.id),p]));
 return roster.filter(e=>[match?.team_a,match?.team_b].includes(e.team_code)&&(!sex||byId.get(String(e.player_id))?.sex===sex));
}
function eligiblePlayers(){return eligibleMatchEntries(matchBy(v('match')),v('discipline'),entries,players);}
// Regulation 1.1: max two unsuccessful reviews per player (singles) or per pair (XD/WD/MD) in one individual match.
function markExhaustedChallengers(){
 if(page!=='entry')return;const sel=$('challenger');if(!sel)return;
 const mid=v('match'),ind=num('individual'),doubles=['XD','WD','MD'].includes(v('discipline'));
 const team=pid=>entries.find(e=>String(e.player_id)===String(pid))?.team_code||null;
 const key=pid=>doubles?'T:'+team(pid):'P:'+pid;
 const used=new Map();
 if(mid)for(const r of reviews){if(String(r.match_id)!==String(mid)||Number(r.individual_match_number)!==ind||r.outcome!=='unsuccessful'||r.id===editing||r.challenger_id==null)continue;const k=key(r.challenger_id);used.set(k,(used.get(k)||0)+1);}
 for(const o of sel.options){if(!o.value)continue;if(o.dataset.base===undefined)o.dataset.base=o.textContent;const out=(used.get(key(o.value))||0)>=2;o.disabled=out;o.textContent=o.dataset.base+(out?' — no reviews left':'');}
 if(sel.selectedOptions[0]?.disabled&&!editing){sel.value='';}
}
function refreshChallengers(preserve=true){
 const previous=preserve?v('challenger'):'';
 const allowed=eligiblePlayers();
 const selected=allowed.some(e=>String(e.player_id)===previous)?previous:'';
 opts('challenger',allowed.map(e=>[e.player_id,`${e.team_code} · ${name(players,e.player_id)}`]).sort((a,b)=>a[1].localeCompare(b[1])),selected);
 markExhaustedChallengers();
 targetChange();
}
function selectMatch(){let m=matchBy(v('match'));let os=officials.map(o=>[o.id,`${o.name} (${o.association_code})`]);let [u,a]=rotatedCrew(m,num('individual')||1);opts('umpire',os,u);opts('assistant',os,a);renderMatchCount();opts('teamA',teams.map(t=>[t.code,t.code+' · '+t.name]),m?.team_a);opts('teamB',teams.map(t=>[t.code,t.code+' · '+t.name]),m?.team_b);$('matchInfo').textContent=m?`${m.stage} · Session ${m.session_number}`+(!m.team_a||!m.team_b?' · Teams not confirmed — administrator must update schedule.':''):'';refreshChallengers(false);if(user&&!editing)localStorage.setItem('ttr-staging-context-'+user.id,JSON.stringify({day:v('day'),table:v('table'),match:v('match')}));}
function visibilityAspect(){return $('visStrike').checked?'strike':'minimum';}
function validVisibility(s){return /^(?:\d{0,3})(?:\.\d{0,2})?$/.test(s)&&(s===''||s==='.'||Number(s)<=100);}
function visibilityRule(label,aspect){
 const decision=String(label||'').trim().toLowerCase().replace(/[.。]+$/,'').replace(/\s+/g,' ');
 if(decision==='service fault, ball hidden')return aspect==='minimum'?{fixed:'00.00',min:0,max:0}:{fixed:null,min:0,max:99.99};
 if(decision==='service legal, ball not hidden')return aspect==='strike'?{fixed:'100.00',min:100,max:100}:{fixed:null,min:0.01,max:100};
 return {fixed:null,min:0,max:100};
}
function currentVisibilityRule(){return visibilityRule(decisionLabel(num('decision')),visibilityAspect());}
function applyVisibilityRule(clear=false){
 const el=$('visibility'),rule=currentVisibilityRule();
 if(type!==5){el.readOnly=false;return;}
 const wasFixed=el.readOnly;
 el.readOnly=rule.fixed!==null;
 if(rule.fixed!==null)el.value=rule.fixed;
 else if(clear||wasFixed)el.value='';
 el.dataset.lastValid=el.value;
 $('visibilityHint').textContent=rule.fixed!==null?'Automatically set by TTR decision':`Required · ${rule.min.toFixed(2)}–${rule.max.toFixed(2)}%`;
}
function formatVisibility(){const el=$('visibility');if(!el.value||el.value==='.'){el.value='';return null;}if(!validVisibility(el.value)||!Number.isFinite(Number(el.value)))throw Error('Visibility must be 0–100, with up to two decimal places.');const rule=currentVisibilityRule(),value=Number(el.value);if(rule.fixed!==null){el.value=rule.fixed;return Number(rule.fixed);}if(value<rule.min||value>rule.max)throw Error(`Visibility must be between ${rule.min.toFixed(2)} and ${rule.max.toFixed(2)}% for this decision.`);el.value=value.toFixed(2);el.dataset.lastValid=el.value;return value;}
function updateVisibilityLabel(){ $('visibilityLabel').textContent=visibilityAspect()==='strike'?'Ball Strike Visibility (%)':'Minimum Ball Visibility (%)';}
function resetVisibility(){ $('visMinimum').checked=true;$('visibility').value='';updateVisibilityLabel();}
if(page==='entry'){$('visibility').addEventListener('input',()=>{const el=$('visibility'),s=el.value.replace(/,/g,'.');if(validVisibility(s)){el.value=s;el.dataset.lastValid=s;}else{el.value=el.dataset.lastValid||'';if(!validVisibility(el.value))el.value='';}syncOutcome();});}
if(page==='entry'){$('visibility').addEventListener('focus',()=>{$('visibility').dataset.lastValid=$('visibility').value;});}
if(page==='entry'){$('visibility').addEventListener('blur',()=>{try{formatVisibility();}catch(e){status(e.message,true);}syncOutcome();});}
if(page==='entry'){for(const id of ['visMinimum','visStrike'])$(id).addEventListener('change',()=>{$('visibility').value='';$('visibility').dataset.lastValid='';updateVisibilityLabel();applyVisibilityRule(true);syncOutcome();});}
function selectType(id,selected=''){type=id;document.querySelectorAll('#types button').forEach(e=>e.classList.toggle('active',Number(e.dataset.id)===id));opts('decision',decisions.filter(d=>d.challenge_type_id===id).map(d=>[d.id,d.label]),selected);$('visibilityWrap').hidden=id!==5;$('visibility').required=id===5;$('visibility').disabled=id!==5;if(id!==5)resetVisibility();applyVisibilityRule();$('angleWrap').hidden=id!==4;$('heightWrap').hidden=id!==3;if(id!==4)$('angle').value='';if(id!==3)$('height').value='';targetChange();}
function syncSubject(){
 const opp=$('p2p').checked, challenger=v('challenger'), previous=v('subject');
 const allowed=eligiblePlayers();
 const challengerTeam=allowed.find(e=>String(e.player_id)===challenger)?.team_code;
 const choices=opp?(challengerTeam?allowed.filter(e=>e.team_code!==challengerTeam):[]):allowed;
 if(opp)opts('subject',choices.map(e=>[e.player_id,`${e.team_code} · ${name(players,e.player_id)}`]).sort((a,b)=>a[1].localeCompare(b[1])),previous);else opts('subject',[],'','None');
 $('subject').disabled=!opp;
}
function isInconclusiveDecision(d){return Boolean(d?.inconclusive)||/\binconclusive\b/i.test(d?.label||'');}
function tossRule(challengeType,decision){
 const conclusive=Boolean(decision)&&!isInconclusiveDecision(decision);
 const fault=conclusive&&/\bfault\b/i.test(decision?.label||'');
 const legal=conclusive&&!fault&&/\blegal\b/i.test(decision?.label||'');
 if(challengeType===3)return {id:'height',min:legal?16:0,max:fault?15.99:99999.99,threshold:16};
 if(challengeType===4)return {id:'angle',min:fault?30.01:0,max:legal?30:180,threshold:30};
 return null;
}
function tossValue(raw,rule){
 if(raw===''||!/^\d+(?:\.\d{1,2})?$/.test(raw))return null;
 const n=Number(raw);
 return Number.isFinite(n)&&n>=rule.min&&n<=rule.max?n:null;
}
function tossOutcome(challengeType,decision,raw,target='official'){
 if(isInconclusiveDecision(decision))return 'inconclusive';
 const rule=tossRule(challengeType,decision);
 if(!rule)return null;
 if(!decision)return '';
 const n=tossValue(raw,rule);
 if(n===null)return '';
 if(target==='opponent'&&((challengeType===3&&Number(decision.id)===31)||(challengeType===4&&Number(decision.id)===41)))return 'unsuccessful';
 return (challengeType===3?n>=16:n<=30)?'successful':'unsuccessful';
}
function syncTossFields(){
 const decision=decisions.find(x=>x.id===num('decision')),rule=tossRule(type,decision);
 for(const id of ['height','angle']){
  const el=$(id),active=rule?.id===id;
  el.disabled=!active;
  el.required=Boolean(active);
  if(active){el.min=String(rule.min);el.max=String(rule.max);$(id+'Hint').textContent=(el.required?'Required':'Optional')+' · '+rule.min.toFixed(2)+'–'+rule.max.toFixed(2)+(id==='height'?' cm':'°');}
 }
}
function formatToss(id){
 const rule=tossRule(type,decisions.find(x=>x.id===num('decision')));
 if(rule?.id!==id||v(id)==='')return;
 const n=tossValue(v(id),rule);
 if(n!==null)$(id).value=n.toFixed(2);
}
if(page==='entry')for(const id of ['height','angle']){
 $(id).addEventListener('input',syncOutcome);
 $(id).addEventListener('blur',()=>{formatToss(id);syncOutcome();});
}
function automaticOutcome(challengeType,decision,aspect,raw,rule,target='official'){
 if(decision?.inconclusive||/inconclusive/i.test(decision?.label||''))return 'inconclusive';
 if(challengeType!==5)return null;
 if(!decision||raw===''||raw==='.'||!validVisibility(raw))return '';
 const n=Number(raw);
 if(!Number.isFinite(n)||n<rule.min||n>rule.max)return '';
 if(target==='opponent'&&Number(decision.id)===51)return 'unsuccessful';
 return (aspect==='minimum'?n!==0:n===100)?'successful':'unsuccessful';
}
function syncOutcome(){
 const el=$('outcome'),decision=decisions.find(x=>x.id===num('decision'));
 syncTossFields();
 const toss=tossRule(type,decision);
 const result=toss?tossOutcome(type,decision,v(toss.id),v('target')):automaticOutcome(type,decision,visibilityAspect(),v('visibility'),currentVisibilityRule(),v('target'));
 const wasAuto=el.disabled;
 el.disabled=result!==null;
 if(result!==null)el.value=result;
 else if(wasAuto||v('outcome')==='inconclusive')el.value='';
 $('category').textContent=getCategory(v('target'),v('outcome'));
}
function targetChange(){
 const p2p=$('p2p');
 p2p.disabled=!v('challenger');
 if(p2p.disabled)p2p.checked=false;
 const opp=p2p.checked;
 $('target').value=opp?'opponent':'official';
 $('callerWrap').hidden=false;
 $('caller').disabled=opp;
 $('caller').querySelector('option[value="none"]').disabled=!opp;
 if(opp)$('caller').value='none';else if(v('caller')==='none')$('caller').value='';
 syncSubject();
 syncOutcome();
}
function resetReview(){editing=null;version=null;pendingId=null;for(const id of ['challenger','subject','caller','outcome','angle','height','visibility','game','scoreA','scoreB','notes'])$(id).value='';$('p2p').checked=false;$('target').value='official';selectType(null);$('saveReview').textContent='Save TTR challenge';$('cancelEdit').hidden=true;renderMatchCount();}
function initForm(){let saved={};try{saved=JSON.parse(localStorage.getItem('ttr-staging-context-'+user.id)||'{}')}catch{}let dates=[...new Set(matches.map(m=>m.match_date))];let today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Shanghai',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());opts('day',dates.map((d,i)=>[d,`Day ${i+1} · ${d}`]),saved.day|| (dates.includes(today)?today:dates[0]));$('table').value=saved.table||'1';{const ui={1:['Edge Ball'],2:['Touching the Net'],3:['Service toss height','At least 16 cm'],4:['Service toss angle','Not more than 30 degrees'],5:['Service hidden'],6:['Service toss below the playing surface','Entire ball invisible'],7:['Service toss inside the end line','Entire ball is inside'],8:['Obstruction'],9:['Double Bounce'],10:['Centerline','Doubles']};const ord=[4,5,1,10,2,3,6,7,8,9],rank=t=>{const i=ord.indexOf(Number(t.id));return i<0?99:i;};$('types').innerHTML=[...types].sort((x,y)=>rank(x)-rank(y)).map(t=>{const u=ui[Number(t.id)]||[t.label];return `<button type="button" data-id="${t.id}">${esc(u[0])}${u[1]?`<small class="type-hint">${esc(u[1])}</small>`:''}</button>`;}).join('');}$('types').querySelectorAll('button').forEach(b=>b.onclick=()=>selectType(Number(b.dataset.id)));context();if(saved.match){$('match').value=saved.match;selectMatch();}resetReview();$('scheduleEdit').hidden=!can('schedule.manage');}
async function start(session){
 if(loading||leaving)return;
 loading=true;const cycle=++authCycle;authView('initializing','Checking access…');resetLoginLogAccess();
 try{
  user=session.user;
  const {data,error}=await perfLog.measure('auth.profile',()=>db.from('profiles').select('role').eq('user_id',user.id).single());
  if(!authorizationCurrent(cycle))return;
  if(error||!data){clearDataCache();throw Error('Account has no TTR access. Ask the administrator to assign a role.');}
  role=data.role;permissionContext=permissions?.context(user.id,role);
  if(!permissionContext){clearDataCache();throw Error('Unknown or invalid TTR role. Contact the administrator.');}
  if(page!=='loginLog'&&!permissions.canPage(page,permissionContext)){redirectDenied('New TTR is not available for your access role. You can view and export records.');return;}
  if(page!=='loginLog')activateDataCache();
  cacheUsed=false;staleDatasets.clear();swrWarning='';swrUpdating=false;freshnessNote();
  // Normal page shell needs a verified profile; Login Log also needs its dedicated RPC.
  if(page!=='loginLog'){accessValidated=true;showWorkspaceShell();launchLoginAudit(cycle);}
  if(leaving)return;
  if(page==='loginLog'){
   const allowed=await checkLoginLogPermission(cycle);
   if(leaving)return;
   if(!allowed){redirectDenied('Login Log is available only to the project owner.');return;}
   accessValidated=true;showWorkspaceShell();
   await recordLoginAudit(cycle);
   if(leaving)return;
   await loadLoginLog(true,true);
   if(leaving||!canViewLoginLog)return;
  }else{
   const allowCache=['journal','dashboard','statistics'].includes(page);
   const [dataResult,moduleResult]=await Promise.allSettled([fetchWorkspace(allowCache?'swr':false),perfLog.measure('startup.pageModules',()=>window.TTRResources.loadPage(page))]);
   if(leaving)return;
   if(dataResult.status==='rejected')throw dataResult.reason;
   if(moduleResult.status==='rejected')throw moduleResult.reason;
   if(!dataResult.value)return;
   if(page==='entry')initForm();
   const savedFilters=readFilters();
   if(page==='dashboard')window.restoreDashboardState?.(savedFilters);
   if(page==='statistics'){statisticsTable=[0,1,2].includes(savedFilters.statisticsTable)?savedFilters.statisticsTable:0;}
   if(page==='entry'){
    const id=new URLSearchParams(location.search).get('edit');
    if(id){const r=reviews.find(x=>x.id===id);if(r&&canEditReview(r)&&matchBy(r.match_id))edit(id);else{redirectDenied('Record unavailable or you do not have permission to edit it.',pageUrls.journal);return;}}
    markFormClean();
   }
  }
  if(leaving)return;
  workspaceView('ready');
  if(page!=='loginLog')render();
  perfLog.mark('workspace.ready');perfLog.paint();
  if(page==='dashboard')window.refreshAngleReportOnOpen?.();
  if(!$('status').classList.contains('error'))status(page==='loginLog'||page==='schedule'?'Connected':(cacheUsed?'Cached data · ':'Connected · ')+reviews.length+' saved reviews · '+(reviewsLoadedAt?.toLocaleTimeString()||''));
  if(page==='loginLog'||page==='schedule')return;
  if(staleDatasets.size)void revalidateWorkspace();
  if(channel)await db.removeChannel(channel);
  if(leaving)return;
  channel=db.channel('ttr-live').on('postgres_changes',{event:'*',schema:'public',table:'ttr_reviews'},()=>{invalidateReviewCache();if(workspaceFetch){const pending=workspaceFetch;void pending.catch(()=>{}).then(()=>{if(!leaving)loadReviews().catch(e=>status(e.message,true));});}else loadReviews().catch(e=>status(e.message,true));}).subscribe(s=>{if(leaving)return;if(s==='SUBSCRIBED'){if(!cacheUsed&&!swrUpdating&&!swrWarning&&!$('status').classList.contains('error'))status('Staging · local demo journal');}else if(s==='CHANNEL_ERROR'||s==='TIMED_OUT')status('Live updates unavailable. Use Refresh.',true);});
 }catch(e){authFailure(e);}finally{loading=false;}
}
$('loginForm').onsubmit=async e=>{e.preventDefault();if(loading)return;const email=v('email'),password=v('password');$('password').value='';authView('initializing','Signing in…');status('Signing in…');try{perfLog.nextAttempt();const {data,error}=await perfLog.measure('auth.signin',()=>db.auth.signInWithPassword({email,password}));if(error||!data?.session){authView('unauthenticated');status(error?.message||'Sign-in did not return a session.',true);return;}await start(data.session);}catch(e){authView('unauthenticated');status(e.message||'Sign-in failed.',true);}};$('logout').onclick=async()=>{if(hasUnsavedForm()&&!confirm('Discard unsaved review changes and sign out?'))return;leaving=true;$('app').hidden=true;let error;try{({error}=await db.auth.signOut());}catch(e){error=e;}if(error){leaving=false;$('app').hidden=!accessValidated;status(error.message,true);return;}++authCycle;permissionContext=null;clearDataCache();resetLoginLogAccess();if(channel)await db.removeChannel(channel);location.reload();};
if(page==='dashboard')$('dashRefresh').onclick=()=>refreshWorkspace().catch(e=>status(e.message,true));
if(page==='entry'){$('day').onchange=$('table').onchange=()=>{$('individual').value=1;$('discipline').value='';context();};$('match').onchange=()=>{$('individual').value=1;$('discipline').value='';selectMatch();};$('discipline').onchange=()=>refreshChallengers();$('p2p').onchange=$('challenger').onchange=$('outcome').onchange=targetChange;$('decision').onchange=()=>{let d=decisions.find(x=>x.id===num('decision'));applyVisibilityRule(true);targetChange();};}
if(page==='entry'){$('saveMatch').onclick=async()=>{try{requirePermission('schedule.manage');if(!v('match')||!v('teamA')||!v('teamB')||v('teamA')===v('teamB')||!v('umpire')||!v('assistant')||v('umpire')===v('assistant'))throw Error('Select two different teams and officials.');let id=num('match');let {data,error}=await db.from('team_matches').update({team_a:v('teamA'),team_b:v('teamB'),umpire_id:num(num('individual')%2===0?'assistant':'umpire'),assistant_umpire_id:num(num('individual')%2===0?'umpire':'assistant')}).eq('id',id).eq('competition_id',C).select('id');await confirmWriteResult(error,data,id);invalidateScheduleCache();await loadRefs();if(leaving)return;context();status('Schedule updated.');}catch(e){status(e.message,true);}};}
if(page==='entry'){$('reviewForm').onsubmit=async e=>{e.preventDefault();if(busy)return;if(!accessValidated||!workspaceReady||(editing?!canEditReview(reviewById(editing)):!can('review.create')))return status('Access denied.',true);busy=true;$('saveReview').disabled=true;try{let m=matchBy(v('match'));if(!m?.team_a||!m?.team_b)throw Error('Match teams must be confirmed first.');if(!type)throw Error('Select challenge type.');targetChange();if(!v('challenger')||($('p2p').checked&&!v('subject')))throw Error('Select challenger and, for P2P, subject player.');const eligible=eligiblePlayers(),challenger=eligible.find(e=>String(e.player_id)===v('challenger'));if(!challenger)throw Error('Challenger is not eligible for the selected match discipline.');if($('p2p').checked&&!eligible.some(e=>String(e.player_id)===v('subject')&&e.team_code!==challenger.team_code))throw Error('Select an eligible opponent for the selected match discipline.');if(v('umpire')===v('assistant'))throw Error('U and AU must be different.');if(v('target')==='opponent'&&![3,4,5,6,7,10].includes(type))throw Error('Opponent challenge is only available for service cases.');let d=decisions.find(x=>x.id===num('decision'));if(!d)throw Error('Select TTR decision.');const toss=tossRule(type,d);if(toss){const raw=v(toss.id);if(tossValue(raw,toss)===null){$(toss.id).focus();throw Error('Enter '+toss.id+' between '+toss.min.toFixed(2)+' and '+toss.max.toFixed(2)+' with up to two decimal places.');}formatToss(toss.id);}if((v('scoreA')==='')!==(v('scoreB')===''))throw Error('Enter both score values or neither.');if(type===5&&currentVisibilityRule().fixed!==null)applyVisibilityRule();let visibility=type===5?formatVisibility():null;if(type===5&&visibility===null){$('visibility').focus();throw Error('Enter a visibility measurement for the selected Service Hidden aspect.');}syncOutcome();if(!v('outcome')||isInconclusiveDecision(d)!==(v('outcome')==='inconclusive'))throw Error('Decision and outcome do not agree.');let r={competition_id:C,match_id:num('match'),umpire_id:num('umpire'),assistant_umpire_id:num('assistant'),individual_match_number:num('individual'),discipline:v('discipline')||null,challenger_id:num('challenger'),subject_player_id:$('p2p').checked?num('subject'):num('challenger'),challenge_type_id:type,decision_id:num('decision'),challenge_target:v('target'),calling_official:v('target')==='official'&&v('caller')!=='none'?v('caller')||null:null,outcome:v('outcome'),measured_angle:type===4?num('angle'):null,measured_height:type===3?num('height'):null,visibility_aspect:type===5?visibilityAspect():null,minimum_ball_visibility:type===5&&visibilityAspect()==='minimum'?visibility:null,ball_strike_visibility:type===5&&visibilityAspect()==='strike'?visibility:null,game_number:num('game'),score_a:num('scoreA'),score_b:num('scoreB'),notes:v('notes').trim()||null};if(!editing){await loadReviews();requirePermission('review.create');let dup=reviews.some(x=>x.match_id===r.match_id&&x.challenger_id===r.challenger_id&&x.subject_player_id===r.subject_player_id&&x.challenge_type_id===r.challenge_type_id&&x.decision_id===r.decision_id&&x.outcome===r.outcome&&Date.now()-new Date(x.created_at).getTime()<120000&&x.id!==pendingId);if(dup&&!confirm('A similar review was saved recently. Save another?'))return;pendingId=pendingId||crypto.randomUUID();r.id=pendingId;requirePermission('review.create');let {error}=await db.from('ttr_reviews').insert(r);if(error){if(error.code==='23505'){let {data}=await db.from('ttr_reviews').select('id').eq('id',pendingId).maybeSingle();if(!data)throw error;}else{if(isAuthorizationError(error))await revalidateAuthorization();throw error;}}if(leaving)return;}else{requireEdit(reviewById(editing));let {data,error}=await db.from('ttr_reviews').update(r).eq('id',editing).eq('updated_at',version).select('id');await confirmWriteResult(error,data,editing);}if(leaving)return;invalidateReviewCache();resetReview();applyCrew();clearEditUrl();markFormClean();status('Review saved.');await loadReviews();}catch(e){if(!leaving)status('Not confirmed: '+e.message+' — form retained; retry if needed.',true);}finally{busy=false;$('saveReview').disabled=false;}};}
if(page==='entry'){$('cancelEdit').onclick=()=>{if(hasUnsavedForm()&&!confirm('Discard unsaved changes?'))return;resetReview();applyCrew();clearEditUrl();markFormClean();};}
function flat(r){ensureReviewIndex();let m=matchBy(r.match_id)||{};let group=reviewGroups.get(r.match_id);return {...r,visibility_aspect:r.visibility_aspect??null,minimum_ball_visibility:r.minimum_ball_visibility??null,ball_strike_visibility:r.ball_strike_visibility??null,team_match_ttr_total:group?.rows.length||0,team_match_ttr_number:group?.positions.get(r.id)||null,match_date:m.match_date??'',scheduled_time:m.scheduled_time??'',table_number:m.table_number??'',team_a:m.team_a??'',team_b:m.team_b??'',umpire:name(officials,r.umpire_id),assistant_umpire:name(officials,r.assistant_umpire_id),challenger:name(players,r.challenger_id),subject_player:name(players,r.subject_player_id),challenge_type:typeLabel(r.challenge_type_id),ttr_decision:decisionLabel(r.decision_id)};}
function htmlTable(data,cols){return '<table><thead><tr>'+cols.map(([k,l])=>`<th>${esc(l)}</th>`).join('')+'</tr></thead><tbody>'+data.map(r=>'<tr>'+cols.map(([k])=>`<td>${esc(r[k])}</td>`).join('')+'</tr>').join('')+'</tbody></table>';}
function summary(list){
 const counts=new Map();
 for(const r of list){let x=counts.get(r.challenge_type_id);if(!x){x={total:0,categories:new Map()};counts.set(r.challenge_type_id,x);}x.total++;x.categories.set(r.report_category,(x.categories.get(r.report_category)||0)+1);}
 return types.map(t=>{const x=counts.get(t.id);return {'Challenge type':t.label,...Object.fromEntries(categories.map(c=>[c,x?.categories.get(c)||0])),Total:x?.total||0};});
}
let statisticsTable=0;
function renderDashAngle(){const list=reviews;if(window.renderAngleViz)window.renderAngleViz(list.filter(r=>Number(r.challenge_type_id)===4).map(r=>({id:String(r.id),angle:r.measured_angle,official:r.calling_official==='U'?name(officials,r.umpire_id):r.calling_official==='AU'?name(officials,r.assistant_umpire_id):'',caller:r.calling_official,target:r.challenge_target,outcome:r.outcome,decision:decisionLabel(r.decision_id),category:r.report_category,day:matchBy(r.match_id)?.match_date||'',table:matchBy(r.match_id)?.table_number||'',match:[matchBy(r.match_id)?.team_a,matchBy(r.match_id)?.team_b].filter(Boolean).join(' – '),created:r.created_at})),reviewsLoadedAt,{rows:combinedAngles,loadedAt:combinedAnglesLoadedAt,error:combinedAnglesError,table:0});}
function renderStatistics(){
  const list=statisticsTable?reviews.filter(r=>Number(matchBy(r.match_id)?.table_number)===statisticsTable):reviews;
  document.querySelectorAll('[data-stats]').forEach(b=>{const active=Number(b.dataset.stats)===statisticsTable;b.classList.toggle('active',active);b.setAttribute('aria-pressed',String(active));});
  $('metrics').innerHTML=[['Total',list.length],...['successful','unsuccessful','inconclusive'].map(x=>[x,list.filter(r=>r.outcome===x).length])].map(([k,n])=>`<div class="metric"><strong>${n}</strong>${k}</div>`).join('');
  const rows=summary(list);$('summaries').innerHTML=htmlTable(rows,Object.keys(rows[0]||{}).map(k=>[k,k]));
}
document.querySelectorAll('[data-stats]').forEach(b=>b.addEventListener('click',()=>{statisticsTable=Number(b.dataset.stats);renderStatistics();}));
const journalTimeFormatter=new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Shanghai',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'});
function journalAddedTime(createdAt){
 if(!createdAt)return '';
 const date=new Date(createdAt);
 if(!Number.isFinite(date.getTime()))return '';
 const parts=Object.fromEntries(journalTimeFormatter.formatToParts(date).map(p=>[p.type,p.value]));
 return `${parts.year}-${parts.month}-${parts.day} ${parts.hour}:${parts.minute}:${parts.second}`;
}
function journalDates(matches,reviews){
 return [...new Set([...matches.map(m=>m.match_date),...reviews.map(r=>matchBy(r.match_id)?.match_date)].filter(Boolean))].sort();
}
function syncJournalDates(dates=journalDates(matches,reviews)){
 const el=$('filterDate'),selected=el.value;
 if([...el.options].map(o=>o.value).join('|')!==['',...dates].join('|'))opts('filterDate',dates.map(d=>[d,d]),dates.includes(selected)?selected:'','All dates');
}
function journalDateMatches(row,selected){return !selected||row.match_date===selected;}
function journalCallingOfficial(r){return r.challenge_target==='opponent'?'P2P':r.calling_official==='U'||r.calling_official==='AU'?r.calling_official:'Unknown';}
let journalModel=null;
function getJournalModel(){
 const sources=[reviews,matches,officials,players,types,decisions];
 if(journalModel&&sources.every((x,i)=>x===journalModel.sources[i]))return journalModel;
 const rows=reviews.map(r=>{const row=flat(r);return {row,search:Object.values(row).join(' ').toLowerCase(),added:journalAddedTime(row.created_at),calling:journalCallingOfficial(row)};});
 journalModel={sources,rows,dates:journalDates(matches,reviews)};return journalModel;
}
function filterJournalRows(model,date,table,query){
 const search=query.toLowerCase();
 return model.rows.filter(({row,search:haystack})=>journalDateMatches(row,date)&&(!table||String(row.table_number)===table)&&(!search||haystack.includes(search)));
}
function render(){if(leaving||!accessValidated)return;return perfLog.sync('render',renderContent);}
function renderContent(){updateIdentity();if(page==='schedule'){window.TTRSchedule.render();return;}if(page==='tournament'){try{window.TTROverview?.render({matches,officials,canImport:can('schedule.manage')});}catch(e){console.warn('TTR overview render failed');}return;}if(window.renderTTRDashboard)window.renderTTRDashboard({reviews,matches,officials,players,types,entries,loadedAt:reviewsLoadedAt,combinedAngles,combinedAnglesLoadedAt,combinedAnglesError,combinedObservations,combinedObservationsLoadedAt,combinedObservationsError});if(page==='entry'){renderMatchCount();markExhaustedChallengers();}if(page==='dashboard'){try{renderDashAngle();}catch(e){console.warn('Angle panel render failed');}}if(page==='statistics')renderStatistics();if(page!=='journal')return;const model=getJournalModel();syncJournalDates(model.dates);let data=perfLog.sync('journal.filter',()=>filterJournalRows(model,v('filterDate'),v('filterTable'),v('search')));$('journalCount').textContent=data.length+' records';let cols=[['created_at','Added (UTC+8)'],['match_date','Date'],['table_number','Table'],['team_a','A'],['team_b','B'],['umpire','Umpire'],['assistant_umpire','AU'],['calling_official','Calling official'],['challenger','Challenger'],['subject_player','Subject'],['challenge_type','Challenge'],['ttr_decision','Decision'],['report_category','Result'],['measured_angle','Angle °'],['measured_height','Height cm'],['individual_match_number','Individual match'],['visibility_aspect','Visibility aspect'],['minimum_ball_visibility','Min. visibility %'],['ball_strike_visibility','Strike visibility %'],['team_match_ttr_total','Team match TTR total'],['team_match_ttr_number','TTR #']];const showActions=window.TTRRoleUI.showActions(permissionContext);$('journalTable').innerHTML='<thead><tr>'+cols.map(c=>`<th>${c[1]}</th>`).join('')+(showActions?'<th>Actions</th>':'')+'</tr></thead><tbody>'+data.map(({row:r,added,calling})=>'<tr>'+cols.map(c=>`<td>${esc(c[0]==='created_at'?added:c[0]==='calling_official'?calling:r[c[0]])}</td>`).join('')+(showActions?`<td>${window.TTRRoleUI.recordActions(permissionContext,r).edit?`<button type="button" data-edit="${esc(r.id)}">Edit</button>`:''} ${window.TTRRoleUI.recordActions(permissionContext,r).delete?`<button type="button" data-delete="${esc(r.id)}">Delete</button>`:''}</td>`:'')+'</tr>').join('')+'</tbody>';}
function edit(id){let r=reviewById(id),m=matchBy(r?.match_id);if(!r||!m||!accessValidated||!canEditReview(r))return;resetReview();editing=id;version=r.updated_at;$('day').value=m.match_date;$('table').value=m.table_number;context();$('match').value=m.id;selectMatch();let fields={umpire:'umpire_id',assistant:'assistant_umpire_id',individual:'individual_match_number',discipline:'discipline',challenger:'challenger_id',subject:'subject_player_id',target:'challenge_target',caller:'calling_official',outcome:'outcome',angle:'measured_angle',height:'measured_height',game:'game_number',scoreA:'score_a',scoreB:'score_b',notes:'notes'};selectType(r.challenge_type_id,r.decision_id);$('discipline').value=r.discipline??'';refreshChallengers(false);for(let [a,b] of Object.entries(fields))if(a!=='subject'&&a!=='discipline')$(a).value=r[b]??'';if(r.challenge_type_id===5){$('visStrike').checked=r.visibility_aspect==='strike'||r.ball_strike_visibility!=null;$('visMinimum').checked=!$('visStrike').checked;const val=visibilityAspect()==='strike'?r.ball_strike_visibility:r.minimum_ball_visibility;$('visibility').value=val==null?'':Number(val).toFixed(2);$('visibility').readOnly=false;updateVisibilityLabel();applyVisibilityRule();}$('p2p').checked=r.challenge_target==='opponent';targetChange();if($('p2p').checked)$('subject').value=r.subject_player_id??'';renderMatchCount();$('saveReview').textContent='Update review';$('cancelEdit').hidden=false;tab('entry');}
async function remove(id){requirePermission('review.delete');if(swrTask)await swrTask;requirePermission('review.delete');if(staleDatasets.size||swrWarning){status('Refresh data before deleting a review.',true);return;}if(!confirm('Permanently delete this review?'))return;let r=reviewById(id);if(!r)return status('Review no longer available. Refresh the journal.',true);let {data,error}=await db.from('ttr_reviews').delete().eq('id',id).eq('updated_at',r.updated_at).select('id');await confirmWriteResult(error,data,id);invalidateReviewCache();await loadReviews();if(!leaving)status('Review deleted.');}
if(page==='journal'){$('journalTable').addEventListener('click',e=>{const b=e.target.closest('button[data-edit],button[data-delete]');if(!b||!workspaceReady||leaving)return;if(b.hasAttribute('data-edit')){if(canEditReview(reviewById(b.dataset.edit)))location.assign(pageUrls.entry+'?edit='+encodeURIComponent(b.dataset.edit));}else if(can('review.delete'))remove(b.dataset.delete).catch(e=>status(e.message,true));});$('filterDate').onchange=$('filterTable').onchange=$('search').oninput=render;$('reloadJournal').onclick=()=>refreshWorkspace().catch(e=>status(e.message,true));}if(page==='entry')$('refresh').onclick=async()=>{try{if(!await revalidateAuthorization())return;await loadRefs();if(leaving)return;context();await loadReviews();if(!leaving)status('Refreshed.');}catch(e){if(!leaving)status(e.message,true);}};
function download(content,name,mime){let a=document.createElement('a');a.href=URL.createObjectURL(new Blob([content],{type:mime}));a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),1000);}
function safe(x){return typeof x==='string'&&/^[\s]*[=+\-@]/.test(x)?"'"+x:x;}function csvCell(x){return '"'+String(safe(x)??'').replace(/"/g,'""')+'"';}
let exportBusy=false;
async function exportData(kind){if(exportBusy||leaving||!workspaceReady||!can('data.export'))return;exportBusy=true;for(const k of ['csv','json','xlsx'])$(k).disabled=true;try{if(!await revalidateAuthorization())return;if(kind==='xlsx'){status('Loading Excel library…');await perfLog.measure('library.xlsx',()=>window.TTRResources.load('xlsx'));}if(leaving||!can('data.export'))return;await loadReviews();if(leaving||!can('data.export'))return;let data=reviews.map(flat),header=Object.keys(data[0]||flat({}));if(kind==='csv')download('\ufeff'+[header.map(csvCell).join(','),...data.map(r=>header.map(k=>csvCell(r[k])).join(','))].join('\r\n'),'ttr-chengdu-2026.csv','text/csv;charset=utf-8');else if(kind==='json')download(JSON.stringify({competition:C,exported_at:new Date().toISOString(),reviews:data},null,2),'ttr-chengdu-2026.json','application/json');else{if(!window.XLSX)throw Error('Excel library unavailable. Use CSV or retry.');let wb=XLSX.utils.book_new();let add=(n,d)=>XLSX.utils.book_append_sheet(wb,XLSX.utils.json_to_sheet(d),n.trim());add('Raw TTR Data',data.length?data:[Object.fromEntries(header.map(k=>[k,'']))]);add('Table 1',summary(reviews.filter(r=>matchBy(r.match_id)?.table_number===1)));add('Table 2',summary(reviews.filter(r=>matchBy(r.match_id)?.table_number===2)));add('Combined',summary(reviews));add('Service Angle',data.filter(r=>r.challenge_type_id===4));add('Service Hidden',data.filter(r=>r.challenge_type_id===5));XLSX.writeFile(wb,'ttr-chengdu-2026.xlsx');}status('Export prepared.');}catch(e){if(!leaving)status(e.message,true);}finally{exportBusy=false;for(const k of ['csv','json','xlsx'])$(k).disabled=false;}}
db.auth.onAuthStateChange?.((event,session)=>{if(user&&(event==='SIGNED_OUT'||(session&&session.user.id!==user.id))){++authCycle;++reviewLoadSequence;permissionContext=null;clearDataCache();resetLoginLogAccess();$('app').hidden=true;leaving=true;location.reload();}});
if(page==='export')for(let k of ['csv','json','xlsx'])$(k).onclick=()=>exportData(k);async function initializeAuth(){if(loading||leaving)return;perfLog.nextAttempt();authView('initializing');status('');try{const {data,error}=await perfLog.measure('auth.session',()=>db.auth.getSession());if(error)throw error;if(data?.session)await start(data.session);else{clearDataCache();user=null;permissionContext=null;authView('unauthenticated');}}catch(e){authFailure(e);}}
$('authRetry').onclick=$('workspaceRetry').onclick=initializeAuth;
initializeAuth();
