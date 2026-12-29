// Run: node tests/permissions.test.js
'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const sandbox={window:{}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../permissions.js'),'utf8'),sandbox);
const P=sandbox.window.TTRPermissions;
let n=0;
const check=(name,actual,expected)=>{assert.equal(actual,expected,name);n++;};
const own={id:'r1',created_by:'u1'},other={id:'r2',created_by:'u2'};
const read=['review.read','schedule.read','reference.read','analytics.read','data.export'];
const write=['review.create','review.update.own'];
const admin=['review.update.any','review.delete','schedule.manage','schedule.import','reference.manage'];
for(const role of ['admin','match_official','observer']){
 const c=P.context('u1',role);
 for(const perm of P.permissions)check(role+' '+perm,P.can(perm,c,own),read.includes(perm)||(role!=='observer'&&write.includes(perm))||(role==='admin'&&admin.includes(perm)));
 check(role+' own edit',P.canEdit(c,own),role!=='observer');
 check(role+' foreign edit',P.canEdit(c,other),role==='admin');
 check(role+' missing record',P.canEdit(c,null),false);
 check(role+' missing id',P.canEdit(c,{created_by:'u1'}),false);
 check(role+' own permission foreign',P.can('review.update.own',c,other),false);
 check(role+' owner entitlement',P.can('audit.read',P.context('u1',role,true)),true);
 check(role+' non-owner audit page',P.canPage('loginLog',c),false);
 check(role+' owner audit page',P.canPage('loginLog',P.context('u1',role,true)),true);
 for(const page of ['schedule','entry','journal','dashboard','statistics','export'])check(role+' '+page,P.canPage(page,c),page!=='entry'||role!=='observer');
 check(role+' landing',P.landing(c),role==='observer'?'journal':'entry');
 check(role+' unknown page',P.canPage('constructor',c),false);
 check(role+' unknown permission',P.can('constructor',c),false);
 check(role+' strict entitlement',P.can('audit.read',P.context('u1',role,'true')),false);
}
for(const c of [null,{},P.context('u1','invalid'),{role:'admin',userId:''},{role:'constructor',userId:'u1'},{role:'admin'}]){
 for(const perm of P.permissions)check('invalid context '+perm,P.can(perm,c,own),false);
 check('invalid landing',P.landing(c),null);
}
check('context frozen',Object.isFrozen(P.context('u1','admin')),true);
check('entitlements frozen',Object.isFrozen(P.context('u1','admin').entitlements),true);
check('registry frozen',Object.isFrozen(P.matrix.admin),true);
console.log(n+' permission assertions passed');
