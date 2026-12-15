// Presentation only; permissions.js owns the authorization matrix.
(function(root){
 'use strict';
 const P=root.TTRPermissions;
 const names=Object.freeze({admin:'Administrator',match_official:'Match Official',observer:'Observer'});
 function describe(c){
  if(!P.validContext(c))return {name:'',note:''};
  return {name:names[c.role],note:P.can('review.delete',c)?'Full operational access':P.can('review.create',c)?'Create and edit your own reviews':'Read-only · export available'};
 }
 function applyNavigation(nav,c){
  for(const link of nav.querySelectorAll('[data-nav-page]'))link.hidden=!P.canPage(link.dataset.navPage,c);
 }
 function showActions(c){return P.can('review.create',c)||P.can('review.delete',c);}
 function recordActions(c,r){return {edit:P.canEdit(c,r),delete:P.can('review.delete',c)&&typeof r?.id==='string'&&r.id.length>0};}
 root.TTRRoleUI=Object.freeze({describe,applyNavigation,showActions,recordActions});
})(window);
