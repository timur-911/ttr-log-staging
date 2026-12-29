/* TTR Log RBAC-04. UI policy only; PostgreSQL RLS is authoritative. */
(function(root){
 'use strict';
 const roles=Object.freeze(['admin','match_official','observer']);
 const permissions=Object.freeze(['review.read','review.create','review.update.own','review.update.any','review.delete','schedule.read','schedule.manage','schedule.import','reference.read','reference.manage','analytics.read','data.export','audit.read']);
 const read=['review.read','schedule.read','reference.read','analytics.read','data.export'];
 const write=['review.create','review.update.own'];
 const matrix=Object.freeze({observer:Object.freeze([...read]),match_official:Object.freeze([...read,...write]),admin:Object.freeze([...read,...write,'review.update.any','review.delete','schedule.manage','schedule.import','reference.manage'])});
 const pages=Object.freeze({tournament:'schedule.read',schedule:'schedule.read',entry:'review.create',journal:'review.read',dashboard:'analytics.read',statistics:'analytics.read',export:'data.export',loginLog:'audit.read'});
 const validId=v=>typeof v==='string'&&v.trim().length>0;
 const validRole=v=>roles.includes(v);
 function validContext(c){return !!c&&validId(c.userId)&&validRole(c.role);}
 function context(userId,role,auditRead=false){return validId(userId)&&validRole(role)?Object.freeze({userId,role,entitlements:Object.freeze({auditRead:auditRead===true})}):null;}
 function can(permission,c,record){
  if(!validContext(c)||!permissions.includes(permission))return false;
  if(permission==='audit.read')return c.entitlements?.auditRead===true;
  if(!matrix[c.role].includes(permission))return false;
  if(permission==='review.update.own')return validId(record?.created_by)&&record.created_by===c.userId;
  return true;
 }
 function canEdit(c,record){return validId(record?.id)&&(can('review.update.any',c)||can('review.update.own',c,record));}
 function canPage(page,c){return Object.prototype.hasOwnProperty.call(pages,page)&&can(pages[page],c);}
 function landing(c){return canPage('entry',c)?'entry':canPage('journal',c)?'journal':null;}
 root.TTRPermissions=Object.freeze({roles,permissions,matrix,validRole,validContext,context,can,canEdit,canPage,landing});
})(typeof window!=='undefined'?window:globalThis);
