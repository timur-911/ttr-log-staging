import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {chromium} from 'playwright';
const root = fileURLToPath(new URL('./node_modules/', import.meta.url));
const specs = [
 ['https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2','@supabase/supabase-js','2.89.0',['dist/umd/supabase.js','dist/umd/supabase.min.js'],'typeof globalThis.supabase?.createClient === "function"'],
 ['https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js','d3','7.9.0',['dist/d3.min.js'],'typeof globalThis.d3?.select === "function"'],
 ['https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js','xlsx','0.18.5',['dist/xlsx.full.min.js'],'typeof globalThis.XLSX?.read === "function"'],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js','pdfjs-dist','3.11.174',['build/pdf.min.js'],'typeof globalThis.pdfjsLib?.getDocument === "function"'],
 ['https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js','pdfjs-dist','3.11.174',['build/pdf.worker.min.js'],'typeof globalThis.pdfjsWorker?.WorkerMessageHandler === "function"']
];
export function resolveBrowserDependencies() {
 const libs = new Map();
 for (const [url,pkg,version,candidates] of specs) {
  const dir = path.join(root,pkg);
  assert.equal(JSON.parse(fs.readFileSync(path.join(dir,'package.json'),'utf8')).version,version,pkg+' version');
  const file = candidates.map(p=>path.join(dir,p)).find(p=>fs.existsSync(p)&&fs.statSync(p).isFile()&&fs.statSync(p).size>0);
  assert.ok(file,pkg+' browser bundle missing: '+candidates.join(', '));
  libs.set(url,file);
  console.log('DEPENDENCY RESOLVED '+pkg+' '+version+' '+path.relative(dir,file)+' '+fs.statSync(file).size+' bytes');
 }
 assert.equal(JSON.parse(fs.readFileSync(path.join(root,'playwright/package.json'),'utf8')).version,'1.56.1');
 return libs;
}
if (process.argv.includes('--preflight')) {
 const libs = resolveBrowserDependencies();
 const browser = await chromium.launch({headless:true});
 try {
  const page = await browser.newPage({serviceWorkers:'block'});
  const errors = [], blocked = [];
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',r=>{
   const url=r.request().url();
   if(libs.has(url)) return r.fulfill({status:200,contentType:'application/javascript',headers:{'Access-Control-Allow-Origin':'*'},body:fs.readFileSync(libs.get(url))});
   blocked.push(url); return r.abort();
  });
  for(const [url,pkg,,,check] of specs) {
   await page.addScriptTag({url});
   assert.ok(await page.evaluate(check),pkg+' browser API missing');
   console.log('BROWSER LOAD PASS '+url);
  }
  assert.deepEqual(errors,[]);
  assert.deepEqual(blocked,[]);
  console.log('BROWSER DEPENDENCY PREFLIGHT PASS 5/5');
 } finally { await browser.close(); }
}
