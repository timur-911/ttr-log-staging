// The workbench in a real browser (Chromium, Playwright) against the isolated
// stack: sign in, read a real PDF, store it, settle the numbers, settle a
// conflict, preview, approve and save, then undo it from the history.
//   node test-workbench.mjs <local-status.json> <container> <deno> [screenshot dir]
import { spawn, execFileSync } from 'node:child_process';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { pdfFromPages } from '../../../tools/csdm/fixture-pdf.mjs';
import { createRequire } from 'node:module';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const [statusFile, container, deno, shots] = process.argv.slice(2);
const cfg = JSON.parse(fs.readFileSync(statusFile, 'utf8'));
const require = createRequire(import.meta.url);
const F = require('../../../tests/csdm-fixtures.js');
const { chromium } = require('playwright');  // the preinstalled one (NODE_PATH)
let passes = 0;
const pass = s => { passes++; console.log('PASS ' + s); };
const check = (ok, what) => { if (!ok) throw new Error('FAIL ' + what); };
const sql = q => execFileSync('docker', ['exec', container, 'psql', '-X', '-q', '-At', '-U', 'postgres', '-d', 'postgres', '-c', q]).toString().trim();

// A real PDF the readers must read: two crews at 10:00, numbers only.
const pdfPath = path.join(fs.mkdtempSync('/tmp/wb-'), 'duties-2-january.pdf');
fs.writeFileSync(pdfPath, pdfFromPages(F.tieAboveTimeAboveOfficials));
// A grid with its roster: it prints names beside the numbers.
const rosterPath = path.join(path.dirname(pdfPath), 'duties-3-january.pdf');
fs.writeFileSync(rosterPath, pdfFromPages(F.numericGridRosterRight));

// The site, from the repository, with the workbench pointed at the stack.
const fnPort = 54399, sitePort = 54398, origin = `http://127.0.0.1:${sitePort}`;
const site = http.createServer((req, res) => {
  const u = new URL(req.url, origin);
  if (u.pathname === '/csdm/workbench-config.js') {
    res.writeHead(200, { 'content-type': 'application/javascript' });
    return res.end(`window.TTR_WORKBENCH_CONFIG=Object.freeze(${JSON.stringify({ url: cfg.API_URL, anonKey: cfg.ANON_KEY, functionsUrl: `http://127.0.0.1:${fnPort}` })});`);
  }
  const f = path.join(root, path.normalize(u.pathname).replace(/^\/+/, ''));
  if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); return res.end(); }
  const type = { '.html': 'text/html', '.js': 'application/javascript', '.mjs': 'application/javascript', '.css': 'text/css', '.json': 'application/json' }[path.extname(f)] || 'application/octet-stream';
  res.writeHead(200, { 'content-type': type }); fs.createReadStream(f).pipe(res);
}).listen(sitePort, '127.0.0.1');
const fn = spawn(deno, ['run', '--quiet', '--allow-net', '--allow-env', path.join(root, 'db/csdm/s3/serve-upload.ts')], {
  env: { ...process.env, DENO_NO_UPDATE_CHECK: '1', PORT: String(fnPort), API_URL: cfg.API_URL, ANON_KEY: cfg.ANON_KEY, SERVICE_ROLE_KEY: cfg.SERVICE_ROLE_KEY, SITE_ORIGIN: origin }
});
await new Promise((ok, bad) => { fn.stdout.on('data', d => String(d).includes('listening') && ok()); fn.on('exit', c => bad(new Error('upload function exited ' + c))); });

const password = crypto.randomUUID() + 'Aa1!';
const adminId = sql("select id from auth.users where email = 'admin@example.test'");
const set = await fetch(`${cfg.API_URL}/auth/v1/admin/users/${adminId}`, { method: 'PUT', headers: { apikey: cfg.SERVICE_ROLE_KEY, authorization: `Bearer ${cfg.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' }, body: JSON.stringify({ password }) });
check(set.ok, 'test password');

const browser = await chromium.launch();
const errors = [];
try {
  const page = await browser.newPage({ viewport: { width: 1200, height: 900 }, deviceScaleFactor: shots ? 2 : 1 });
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => m.type() === 'error' && errors.push(m.text()));
  const shot = async name => { if (shots) await page.screenshot({ path: path.join(shots, `workbench-${name}.png`), fullPage: true }); };
  const status = () => page.locator('#status').innerText();

  sql(`insert into csdm.registry_person(umpire_id, family_name, first_name, association_code) values (9001, 'SEARCHABLE', 'Umpire', 'KAZ') on conflict do nothing`);
  await page.goto(`${origin}/workbench.html`);
  await page.fill('#email', 'admin@example.test'); await page.fill('#password', password);
  await page.click('#loginForm button');
  await page.waitForSelector('#app:not([hidden])');
  await page.selectOption('#competition', 'synthetic-other');
  await page.fill('#dutyDate', '2026-01-02');
  await page.fill('#issuer', 'synthetic-referee');
  await page.setInputFiles('#scheduleFile', pdfPath);
  await page.click('#read');
  await page.waitForSelector('#aliases select');
  check(await page.locator('#aliases tbody tr').count() === 6, 'six numbers to settle');
  check(sql(`select count(*) from csdm.upload where competition_id = 'synthetic-other' and original_name = 'duties-2-january.pdf'`) === '1', 'file stored with its record');
  pass('W1 sign in, read a real PDF in the browser, store it through the upload function, receive it: six printed numbers to settle');
  await shot('1-numbers');

  // Four app officials, one umpire found in the umpire database, one kept as printed.
  const who = { 28: 1, 4: 2, 3: 2, 1: 3 };
  for (const [ref, id] of Object.entries(who)) await page.selectOption(`#aliases select[data-raw-key="${ref}"]`, String(id));
  const row24 = page.locator('#aliases tr', { has: page.locator('select[data-raw-key="24"]') });
  await row24.locator('input.wb-search').fill('searchable');
  await page.waitForFunction(() => document.querySelector('#aliases select[data-raw-key="24"]').value === '1000009001', null, { timeout: 15000 })
    .catch(async e => { console.error('DEBUG', await status(), errors, await page.locator('#aliases select[data-raw-key="24"]').innerHTML()); throw e; });
  await page.click('#keepRest');
  check(await page.locator('#aliases select[data-raw-key="10"]').inputValue() === 'printed', 'keep the rest as printed');
  await page.click('#approveAliases');
  await page.waitForFunction(() => !document.querySelector('#aliases select'));
  check(sql(`select count(*) from csdm.reference_alias where competition_id = 'synthetic-other'`) === '6', 'aliases approved');
  check(sql(`select official_id from csdm.reference_alias where competition_id = 'synthetic-other' and raw_key = '24'`) === '1000009001', 'registry umpire');
  check(sql(`select count(*) from csdm.printed_person p join csdm.reference_alias a on a.official_id = p.person_id where a.raw_key = '10' and a.competition_id = 'synthetic-other'`) === '1', 'kept as printed');
  pass('W2 six numbers settled in one approval: app officials, an umpire found in the umpire database, one kept as printed; remembered for the competition');

  await page.click('#buildPlan');
  await page.waitForSelector('#blockers button[data-cell]');
  check((await status()).includes('conflicts'), 'conflict reported');
  await shot('2-conflict');
  // The three officials are on both tables at 10:00: leave Table 2 out.
  await page.fill('#blockers input', 'Table 2 crew is published on a separate sheet');
  const t2 = page.locator('#blockers .row', { hasText: 'Table 2' }).first().locator('button[data-cell]');
  await t2.click();
  await page.waitForFunction(() => [...document.querySelectorAll('#blockers .wb-tag')].some(t => t.textContent === 'left out'));
  pass('W3 the preview finds the officials in two places at 10:00; one cell is left out with a reason, from the page');

  await page.click('#buildPlan');
  await page.waitForSelector('#preview:not([hidden]) #changes table');
  check((await page.locator('#counts').innerText()).includes('officials assigned'), 'counts');
  check(await page.locator('#changes tbody tr').count() >= 4, 'changes listed');
  const changes = await page.locator('#changes').innerText();
  check(/as printed|umpire database/.test(changes) && !/official 1000|official 2000/.test(changes), 'names of people beyond the app shown');
  await shot('3-preview');
  await page.click('#approve');
  await page.waitForSelector('.wb-receipt');
  const receipt = await page.locator('.wb-receipt').innerText();
  const rev = Number(/revision (\d+)/.exec(receipt)?.[1]);
  check(rev === 2 && sql(`select revision_no from csdm.competition_state where competition_id = 'synthetic-other'`) === '2', 'saved as revision 2');
  check(sql(`select count(*) from csdm.assignment a join csdm.duty_block d on d.id = a.target_duty_id where d.competition_id = 'synthetic-other' and a.status = 'planned'`) === '3', 'crew written');
  await page.waitForSelector('#history button[data-reverse="2"]');
  pass('W4 preview of one duty and three officials, approved and saved as revision 2; history lists it');
  await shot('4-saved');

  // The same day again: the page asks for the real date first, suggesting a day with nothing saved.
  // It knows the saved days through the Schedule page's reading (15-schedule-read.sql).
  if (sql(`select to_regprocedure('csdm_api.schedule(text)') is not null`) === 't') {
    await page.click('#refreshHistory');
    await page.setInputFiles('#scheduleFile', pdfPath);
    await page.fill('#dutyDate', '2026-01-02');
    const batches = sql(`select count(*) from csdm.import_batch where competition_id = 'synthetic-other'`);
    await page.click('#read');
    await page.waitForSelector('#dateCheck:not([hidden])');
    check(/already saved/.test(await page.locator('#dateCheckText').innerText()), 'says the day is saved');
    const suggested = await page.inputValue('#realDate');
    check(suggested && suggested !== '2026-01-02', `suggests another day (${suggested})`);
    check(sql(`select count(*) from csdm.import_batch where competition_id = 'synthetic-other'`) === batches, 'nothing stored before the date is confirmed');
    await page.click('#dateCheckCancel');
    check(await page.locator('#dateCheck').isHidden(), 'cancel closes it');
    pass('W9 a day already saved: the real date is asked for before reading, another day suggested');
  } else console.log('W9 skipped: the Schedule page reading is not installed');

  await page.click('#history button[data-reverse="2"]');
  await page.fill('#history input', 'Sheet for 2 January was withdrawn');
  await page.click('#history td button');
  await page.waitForSelector('#preview:not([hidden]) .wb-warn input');
  check((await page.locator('#previewTitle').innerText()) === 'Undo revision 2', 'reversal preview');
  check(await page.locator('#approve').isDisabled(), 'approve enabled before the warning is ticked');
  await page.check('.wb-warn input');
  await shot('5-undo');
  await page.click('#approve');
  await page.waitForFunction(() => /revision 3/.test(document.querySelector('.wb-receipt')?.textContent || ''));
  check(sql(`select count(*) from csdm.assignment a join csdm.duty_block d on d.id = a.target_duty_id where d.competition_id = 'synthetic-other' and a.status = 'planned'`) === '0', 'undo wrote');
  pass('W5 undo from the history: the warning must be ticked; saved as revision 3, the crew cancelled');

  // The roster prints "DEMO Bravo (BBB)" under #3, approved above as Synthetic
  // Official AU: shown as a differing name; "same person", then (once more)
  // "someone else", kept as printed.
  await page.fill('#dutyDate', '2026-01-03');
  await page.setInputFiles('#scheduleFile', rosterPath);
  await page.click('#read');
  await page.waitForSelector('#blockers [data-same]');
  const spell = await page.locator('#blockers .wb-issue', { has: page.locator('[data-same]') }).first().innerText();
  check(/#3/.test(spell) && /DEMO Bravo/.test(spell) && /Synthetic Official AU/.test(spell), 'differing name shown: ' + spell);
  await page.click('#blockers [data-same]');
  await page.waitForFunction(() => !document.querySelector('#blockers [data-same]'));
  check(sql(`select count(*) from csdm.alias_printed_name n join csdm.reference_alias a on a.id = n.alias_id where a.competition_id = 'synthetic-other' and a.raw_key = '3' and n.printed_name = 'DEMO Bravo'`) === '1', 'same person recorded');
  await shot('6-same-person');
  sql(`delete from csdm.alias_printed_name n using csdm.reference_alias a where a.id = n.alias_id and a.competition_id = 'synthetic-other' and a.raw_key = '3'`);
  await page.setInputFiles('#scheduleFile', rosterPath);
  await page.click('#read');
  await page.waitForSelector('#blockers [data-same]');
  const issue = page.locator('#blockers .wb-issue', { has: page.locator('[data-same]') }).first();
  await issue.locator('select').selectOption('printed');
  await issue.locator('button', { hasText: 'Choose this one instead' }).click();
  await page.waitForFunction(() => !document.querySelector('#blockers [data-same]'));
  check(sql(`select official_id >= 2000000000 from csdm.reference_alias where competition_id = 'synthetic-other' and raw_key = '3'`) === 't', 'kept as printed instead');
  check(sql(`select official_id from csdm.alias_withdrawn where competition_id = 'synthetic-other' and raw_key = '3'`) === '2', 'old answer kept');
  pass('W7 a name printed differently from the person chosen: "same person" from the page, and "someone else" (kept as printed) with the old answer kept');

  // A tournament the app does not have, added from the page and chosen.
  await page.click('#addCompOpen');
  await page.fill('#acName', 'Synthetic Past Open'); await page.fill('#acStart', '2025-10-11'); await page.fill('#acEnd', '2025-10-19');
  await page.fill('#acZone', 'Asia/Kolkata');
  await page.click('#acSave');
  await page.waitForFunction(() => document.getElementById('competition').value === 'synthetic-past-open-2025');
  check(await page.inputValue('#dutyDate') === '2025-10-11', 'date moved into the new tournament');
  check(sql(`select timezone from csdm.competition where competition_id = 'synthetic-past-open-2025'`) === 'Asia/Kolkata', 'tournament stored');
  check(sql(`select count(*) from public.competitions where id = 'synthetic-past-open-2025'`) === '0', 'public untouched');
  await page.click('#addCompOpen'); await page.click('#acSave');
  await page.waitForFunction(() => /already exists/.test(document.getElementById('status').textContent));
  pass('W8 a tournament the app does not have is added from the page, in the engine only, and chosen; a second one with the same name is refused');

  // A non-admin gets nothing but the notice.
  const other = await browser.newPage();
  const mo = sql("select id from auth.users where email = 'match-official@example.test'");
  const pw2 = crypto.randomUUID() + 'Aa1!';
  await fetch(`${cfg.API_URL}/auth/v1/admin/users/${mo}`, { method: 'PUT', headers: { apikey: cfg.SERVICE_ROLE_KEY, authorization: `Bearer ${cfg.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' }, body: JSON.stringify({ password: pw2 }) });
  await other.goto(`${origin}/workbench.html`);
  await other.fill('#email', 'match-official@example.test'); await other.fill('#password', pw2);
  await other.click('#loginForm button');
  await other.waitForFunction(() => /administrators/.test(document.getElementById('status').textContent));
  check(await other.locator('#app').isHidden(), 'non-admin sees the workbench');
  pass('W6 a match official who signs in sees only "The workbench is for administrators"');
  const benign = errors.filter(e => !/Failed to load resource/.test(e));
  check(!benign.length, 'browser errors: ' + benign.join(' | '));
} finally {
  await browser.close(); site.close(); fn.kill();
}
console.log(`S3 WORKBENCH TESTS PASS (${passes})`);
