'use strict';
(function(){
 const $=id=>document.getElementById(id),A=window.TTRAnalytics;
 const inputs=['correct','wrong'];
 const fmt=x=>x.toFixed(2);
 function render(){
  const values=inputs.map(id=>$(id).valueAsNumber);
  const valid=values.every(v=>Number.isSafeInteger(v)&&v>=0&&v<=1000000);
  const q=valid?A.decisionIndexStats(...values):null;
  $('validation').textContent=valid?'':'Enter whole numbers from 0 to 1,000,000.';
  $('n').textContent=valid?String(values[0]+values[1]):'—';
  $('accuracy').textContent=q?fmt(q.accuracy)+'%':'—';$('dei').textContent=q?fmt(q.lower):'—';
  $('interval').style.display=q?'':'none';
  $('ci').textContent=q?'Statistical uncertainty interval: '+fmt(q.lower)+'% – '+fmt(q.upper)+'%.':valid?'No calls with known outcomes: DEI and uncertainty interval are undefined.':'';
  $('intervalTitle').textContent=q?'Statistical uncertainty interval '+fmt(q.lower)+' to '+fmt(q.upper)+' percent; observed accuracy '+fmt(q.accuracy)+' percent':'No interval available';
  if(q){const x=v=>15+3.1*v;$('band').setAttribute('x',x(q.lower));$('band').setAttribute('width',x(q.upper)-x(q.lower));$('lower').setAttribute('x1',x(q.lower));$('lower').setAttribute('x2',x(q.lower));$('raw').setAttribute('cx',x(q.accuracy));}
 }
 for(const id of inputs){$(id).addEventListener('input',()=>{const v=$(id).valueAsNumber;if(Number.isFinite(v))$(id+'Range').value=Math.min(100,Math.max(0,v));render();});$(id+'Range').addEventListener('input',()=>{$(id).value=$(id+'Range').value;render();});}
 document.querySelectorAll('[data-c]').forEach(b=>b.addEventListener('click',()=>{$('correct').value=b.dataset.c;$('wrong').value=b.dataset.w;$('correctRange').value=b.dataset.c;$('wrongRange').value=b.dataset.w;render();}));
 for(const [c,w] of [[1,0],[2,0],[5,0],[9,1],[19,1],[7,5],[20,0],[50,0],[100,0]]){const q=A.decisionIndexStats(c,w),tr=document.createElement('tr');for(const v of [c,w,fmt(q.accuracy)+'%',fmt(q.lower)]){const td=document.createElement('td');td.textContent=v;tr.append(td);}$('examples').append(tr);}
 render();
})();