'use strict';
// Environment configuration — the only behavioural file that differs between
// Production and Staging. Every other script is byte-identical in both trees.
// Loaded first on every page; all other modules read window.TTREnv.
window.TTREnv=Object.freeze({
 name:'staging',
 keyPrefix:'ttr-staging-',
 diagnosticsVersion:'0.9.0-rc12-staging',
 liveStatus:'Staging \u00b7 local demo journal',
 createClient:()=>window.stagingDB,
 libraries:Object.freeze({
  client:'mock-db.js',
  d3:'vendor/d3.min.js',
  xlsx:'vendor/xlsx.full.min.js',
  pdf:'vendor/pdf.min.js',
  pdfWorker:'vendor/pdf.worker.min.js',
  angleSnapshot:'mock-angle-snapshot.js'
 }),
 report:Object.freeze({
  enabled:false,
  url:'mock-report.csv',
  gid:'804251037',
  disabledMessage:'External Report refresh disabled in Staging. Synthetic snapshot retained.'
 })
});
