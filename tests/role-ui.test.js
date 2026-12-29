'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const sandbox={window:{}};
for(const name of ['permissions.js','role-ui.js'])vm.runInNewContext(fs.readFileSync(path.join(__dirname,'..',name),'utf8'),sandbox);
const P=sandbox.window.TTRPermissions,U=sandbox.window.TTRRoleUI;
let n=0;const eq=(a,b,m)=>{assert.equal(a,b,m);n++;};
const pages=['schedule','entry','journal','dashboard','statistics','export','loginLog'];
for(const role of ['admin','match_official','observer']){
 for(const owner of [false,true]){
  const c=P.context('u1',role,owner),links=pages.map(p=>({dataset:{navPage:p},hidden:true}));
  U.applyNavigation({querySelectorAll:()=>links},c);
  for(const link of links)eq(link.hidden,link.dataset.navPage==='entry'?role==='observer':link.dataset.navPage==='loginLog'?!owner:false,role+' nav '+link.dataset.navPage);
  eq(U.describe(c).name,({admin:'Administrator',match_official:'Match Official',observer:'Observer'})[role],'name');
  eq(U.showActions(c),role!=='observer','actions column');
  for(const author of ['u1','u2']){
   const actions=U.recordActions(c,{id:'r',created_by:author});
   eq(actions.edit,role==='admin'||(role==='match_official'&&author==='u1'),'edit');
   eq(actions.delete,role==='admin','delete');
  }
 }
}
for(const c of [null,{role:'unknown',userId:'u1'}]){
 const links=pages.map(p=>({dataset:{navPage:p},hidden:false}));
 U.applyNavigation({querySelectorAll:()=>links},c);
 for(const link of links)eq(link.hidden,true,'invalid context');
 eq(U.describe(c).name,'','invalid name');eq(U.showActions(c),false,'invalid actions');
}
console.log(n+' role UI assertions passed');
