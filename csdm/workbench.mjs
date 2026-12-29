'use strict';
// Schedule workbench (S3 entry-point spec; master specification §8 workbench).
// Read the PDF here → store it through csdm-upload → receive → settle the
// queue → preview → acknowledge → approve and save → receipt and history.
// Every decision is the server's to check again: this page only asks.

import { configureWorker, pageItemsFromFile, sha256Hex } from './pdf-browser.mjs';
import { readSchedule } from './read-schedule.mjs';
import { printedDate } from './printed-date.mjs';
import { readRoster, groupIndex } from './roster-extract.mjs';
import { buildEnvelope } from './envelope.mjs';
import { loadCompetitions, isTeamEvent, usesVideoReview } from './competitions.mjs';

const $ = id => document.getElementById(id);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const say = (text, bad = false) => { $('status').textContent = text; $('status').classList.toggle('error', bad); };
const cfg = window.TTR_WORKBENCH_CONFIG || {};

const MESSAGES = {
  V01_BAD_SCOPE: 'The competition or the dates are not valid for this file.',
  V11_STALE_PLAN: 'The schedule changed since this preview was made. Nothing was written; build the preview again.',
  V12_AUTH_DENIED: 'This needs an administrator. Sign in again if your role changed.',
  V14_SOURCE_CONFLICT: 'The file and what was read from it do not match what the server stored.',
  FILE_TOO_LARGE: 'The file is larger than 15 MB.',
  NOT_A_PDF: 'The file is not a PDF.',
  WARNING_NOT_ACKNOWLEDGED: 'Tick every warning to confirm you have read it.',
  OPEN_BLOCKER: 'Something still needs settling before this can be approved.',
  IDEMPOTENCY_CONFLICT: 'This save was already used for a different preview. Build the preview again.',
  DELETED: 'The file has been deleted under the retention rule.',
  ENGINE_DISABLED: 'Schedule import is switched off on this site.',
  INTERNAL: 'The server could not complete this. Nothing was written.'
};
const explain = r => `${MESSAGES[r?.code] || r?.message || 'Something went wrong.'}${r?.code ? ` (${r.code})` : ''}`;

const DUTY_KINDS = [
  ['reserve_shift', 'Reserve shift'], ['call_area', 'Call area'], ['racket_control', 'Racket control'], ['video_review', 'Video review (TTR)']
];

if (!cfg.url || !cfg.anonKey) {
  say('This copy of the site is not connected to a database, so the workbench cannot be used here. Use Schedule preview to read a file without saving it.', true);
  throw new Error('workbench not configured');
  throw new Error('workbench not configured');
}
configureWorker('vendor/pdf.worker.min.js');
const db = window.supabase.createClient(cfg.url, cfg.anonKey);
const functionsUrl = cfg.functionsUrl || `${cfg.url}/functions/v1`;

let competitions = [], officials = new Map(), catalogue = null;
// Everyone a number can be settled as: the app's officials, umpires of the
// registry (the owner's umpire database) and people kept as printed. Filled
// as names are needed; ids above 1e9 are not app officials.
const people = new Map();
let atCompetition = { competition: null, list: [] };
let state = { competition: null, batch: null, revision: null, plan: null, file: null };

async function api(fn, args) {
  const { data, error } = await db.schema('csdm_api').rpc(fn, args);
  if (error) { const e = new Error(error.message); e.network = !error.code; throw e; }
  return data;
}
async function token() { return (await db.auth.getSession()).data.session?.access_token; }
const officialName = id => {
  const p = people.get(Number(id));
  if (!p) return `official ${id}`;
  return p.kind === 'printed' ? `${p.name} (as printed)` : p.kind === 'registry' ? `${p.name}${p.association ? ` (${p.association})` : ''} · umpire database` : p.name;
};
const remember = list => { for (const x of list || []) people.set(Number(x.id), { name: x.name, association: x.association, kind: x.kind }); };
// Names for ids the page has not seen yet (registry umpires, people kept as printed).
async function ensureNames(ids) {
  const missing = [...new Set(ids.map(Number).filter(n => n && !people.has(n)))];
  if (!missing.length || !state.competition) return;
  const r = await api('people', { competition: state.competition.id, ids: missing });
  if (Array.isArray(r)) remember(r);
}
async function loadAtCompetition() {
  if (atCompetition.competition === state.competition?.id) return atCompetition.list;
  const r = await api('people', { competition: state.competition.id });
  const list = Array.isArray(r) ? r.filter(x => x.kind === 'registry') : [];
  remember(list); atCompetition = { competition: state.competition.id, list };
  return list;
}
const busy = async (button, fn) => {
  button.disabled = true;
  try { await fn(); } catch (e) { say(e.message || String(e), true); } finally { button.disabled = false; }
};

// --- Sign-in and the admin gate ---------------------------------------------
async function start() {
  const { data } = await db.auth.getSession();
  if (!data.session) { $('login').hidden = false; $('app').hidden = true; $('signOut').hidden = true; return; }
  const { data: isAdmin } = await db.rpc('ttr_is_admin');
  if (isAdmin !== true) { say('The workbench is for administrators.', true); $('signOut').hidden = false; return; }
  $('login').hidden = true; $('app').hidden = false; $('signOut').hidden = false;
  const [c, o] = await Promise.all([
    db.from('competitions').select('id,name,starts_on,ends_on,timezone').order('starts_on', { ascending: false }),
    db.from('officials').select('id,name,association_code').order('name')
  ]);
  if (c.error || o.error) { say('Could not load competitions or officials.', true); return; }
  // The app's competitions and the tournaments added here, when the engine answers.
  const all = await api('competitions').catch(() => null);
  competitions = Array.isArray(all) ? all : c.data; officials = new Map(o.data.map(x => [x.id, x]));
  remember(o.data.map(x => ({ id: x.id, name: x.name, association: x.association_code, kind: 'app' })));
  fillCompetitions();
  try { catalogue = loadCompetitions(await (await fetch('csdm/competitions.json')).json()); } catch { catalogue = null; }
  await onCompetition();
  say('');
}
$('loginForm').addEventListener('submit', async e => {
  e.preventDefault();
  const { error } = await db.auth.signInWithPassword({ email: $('email').value, password: $('password').value });
  $('password').value = '';
  if (error) return say('Sign-in failed.', true);
  await start();
});
$('signOut').addEventListener('click', async () => { await db.auth.signOut(); location.reload(); });

function fillCompetitions(selected) {
  $('competition').replaceChildren(...competitions.map(x => new Option(`${x.name} (${x.starts_on} – ${x.ends_on})${x.source === 'engine' ? ' · added here' : ''}`, x.id, false, x.id === selected)));
}
$('addCompOpen').addEventListener('click', e => {
  e.preventDefault(); $('addComp').hidden = false;
  if (!$('acZones').children.length && Intl.supportedValuesOf) $('acZones').replaceChildren(...Intl.supportedValuesOf('timeZone').map(z => new Option(z)));
  $('acName').focus();
});
$('acCancel').addEventListener('click', () => { $('addComp').hidden = true; });
$('acSave').addEventListener('click', () => busy($('acSave'), async () => {
  const args = { name: $('acName').value.trim(), starts_on: $('acStart').value, ends_on: $('acEnd').value, timezone: $('acZone').value.trim(), reason: $('acReason').value.trim() };
  if (!args.name || !args.starts_on || !args.ends_on || !args.timezone || !args.reason) return say('Fill in the name, both days, the time zone and a reason.', true);
  const r = await api('add_competition', args);
  if (r.status === 'ERROR') return say(`${r.message || explain(r)} (${r.code})`, true);
  const all = await api('competitions');
  if (Array.isArray(all)) competitions = all;
  fillCompetitions(r.id); $('addComp').hidden = true; $('dutyDate').value = '';
  await onCompetition();
  say(`Added: ${args.name}.`);
}));

async function onCompetition() {
  state.competition = competitions.find(x => x.id === $('competition').value) || null;
  if (state.competition) {
    $('dutyDate').min = state.competition.starts_on; $('dutyDate').max = state.competition.ends_on;
    const d = $('dutyDate').value;
    if (!d || d < state.competition.starts_on || d > state.competition.ends_on) $('dutyDate').value = state.competition.starts_on;
  }
  await loadHistory();
}
$('competition').addEventListener('change', onCompetition);
const ready = () => { $('read').disabled = !($('scheduleFile').files.length && $('issuer').value.trim() && $('dutyDate').value); };
for (const id of ['scheduleFile', 'issuer', 'dutyDate']) $(id).addEventListener('input', ready);
$('scheduleFile').addEventListener('change', ready);
// The date printed in the schedule's header fills the date field, so a new day is not stored under the last one.
const fmtDay = d => new Date(`${d}T00:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
$('scheduleFile').addEventListener('change', async () => {
  $('dateCheck').hidden = true;
  const file = $('scheduleFile').files[0], comp = state.competition;
  if (!file || !comp) return;
  const d = printedDate(await pageItemsFromFile(file).catch(() => null));
  if (!d) return;
  if (d < comp.starts_on || d > comp.ends_on) return say(`“${file.name}” is dated ${fmtDay(d)}, outside this tournament (${fmtDay(comp.starts_on)} – ${fmtDay(comp.ends_on)}). Check the tournament.`, true);
  if ($('dutyDate').value !== d) { $('dutyDate').value = d; ready(); }
  say(`“${file.name}”: date set to ${fmtDay(d)}, as printed in the file.`);
});
// Drag and drop: onto either box, or anywhere on the page for the schedule.
const pdfs = dt => [...(dt?.files || [])].filter(f => f.type === 'application/pdf' || /\.pdf$/i.test(f.name));
function putFiles(input, files) {
  if (!files.length) return say('Only PDF files can be read here.', true);
  const dt = new DataTransfer();
  for (const f of input.multiple ? files : files.slice(0, 1)) dt.items.add(f);
  input.files = dt.files;
  input.dispatchEvent(new Event('change', { bubbles: true }));
  say(`${input.multiple ? `${dt.files.length} file(s)` : `“${dt.files[0].name}”`} ready.`);
}
for (const zone of document.querySelectorAll('[data-drop]')) {
  zone.addEventListener('dragover', e => { e.preventDefault(); zone.classList.add('over'); });
  zone.addEventListener('dragleave', () => zone.classList.remove('over'));
  zone.addEventListener('drop', e => { e.preventDefault(); e.stopPropagation(); zone.classList.remove('over'); putFiles($(zone.dataset.drop), pdfs(e.dataTransfer)); });
}
window.addEventListener('dragover', e => e.preventDefault());
window.addEventListener('drop', e => { e.preventDefault(); if (!$('app').hidden) putFiles($('scheduleFile'), pdfs(e.dataTransfer)); });

// --- 1. Read here, store there, receive -------------------------------------
// A date that is already saved, or differs from the one printed, is confirmed by hand before reading.
// Suggested: today, when the tournament is on; otherwise its first day with nothing saved.
const isoToday = () => { const t = new Date(); return new Date(t.getTime() - t.getTimezoneOffset() * 60000).toISOString().slice(0, 10); };
function suggestDate(taken) {
  const c = state.competition, today = isoToday();
  if (today >= c.starts_on && today <= c.ends_on) return today;
  for (let d = new Date(`${c.starts_on}T00:00:00Z`); d.toISOString().slice(0, 10) <= c.ends_on; d.setUTCDate(d.getUTCDate() + 1)) {
    const x = d.toISOString().slice(0, 10);
    if (x !== taken && !state.savedDates?.has(x)) return x;
  }
  return taken;
}
function askDate(text, suggested) {
  $('dateCheckText').textContent = text;
  $('realDate').min = state.competition.starts_on; $('realDate').max = state.competition.ends_on;
  $('realDate').value = suggested;
  $('dateCheck').hidden = false; $('realDate').focus();
  say('Confirm the date of this file.', true);
}
$('dateCheckGo').addEventListener('click', () => {
  const d = $('realDate').value, file = $('scheduleFile').files[0], c = state.competition;
  if (!d || d < c.starts_on || d > c.ends_on) return say(`Choose a date from ${fmtDay(c.starts_on)} to ${fmtDay(c.ends_on)}.`, true);
  $('dutyDate').value = d; state.dateOk = `${file.name}|${file.size}|${d}`;
  $('dateCheck').hidden = true; ready(); $('read').click();
});
$('dateCheckCancel').addEventListener('click', () => { $('dateCheck').hidden = true; say(''); });
$('read').addEventListener('click', () => busy($('read'), async () => {
  const file = $('scheduleFile').files[0], comp = state.competition;
  if (!file || !comp) return;
  if (file.size > 15 * 1024 * 1024) return say(MESSAGES.FILE_TOO_LARGE, true);
  $('settle').hidden = true; $('preview').hidden = true; state.plan = null;
  say('Reading the PDF in this browser…');
  const pages = await pageItemsFromFile(file);
  const profile = catalogue?.get?.(comp.id) ?? null;
  // A tournament the app's catalogue does not describe (one added from this page) is a team event when its name says so.
  const teamEvent = isTeamEvent(profile) ?? (/\bteams?\b/i.test(comp.name || '') ? true : null);
  const doc = readSchedule(pages, { teamEvent, videoReview: usesVideoReview(profile) });
  const roster = { entries: new Map(readRoster(pages).entries) };
  for (const rf of $('rosterFile').files) for (const [ref, entry] of readRoster(await pageItemsFromFile(rf)).entries) if (!roster.entries.has(ref)) roster.entries.set(ref, entry);
  roster.groups = groupIndex(roster);
  const date = $('dutyDate').value, printed = printedDate(pages);
  const why = printed && printed !== date ? `The file is dated ${fmtDay(printed)}, but the date chosen is ${fmtDay(date)}.`
    : state.savedDates?.has(date) ? `A schedule for ${fmtDay(date)} is already saved. If this file changes that day, keep the date; if it is for another day, set the real one.`
    : null;
  if (why && state.dateOk !== `${file.name}|${file.size}|${date}`) return askDate(why, printed && printed !== date ? printed : date === printed ? date : suggestDate(date));
  const cells = doc.blocks.reduce((a, b) => a + b.assignments.length, 0);
  if (!cells) return say('No duties were read in this file. Check that it is a duty schedule.', true);
  const sha256 = await sha256Hex(file);

  say('Storing the file privately…');
  const q = new URLSearchParams({ competition: comp.id, name: file.name, issuer: $('issuer').value.trim() });
  const up = await fetch(`${functionsUrl}/csdm-upload?${q}`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, apikey: cfg.anonKey, 'content-type': 'application/pdf' }, body: file });
  const stored = await up.json().catch(() => ({}));
  if (!up.ok) return say(explain(stored), true);
  if (stored.sha256 !== sha256) return say(MESSAGES.V14_SOURCE_CONFLICT, true);

  const history = await api('history', { competition: comp.id });
  const envelope = buildEnvelope({
    extraction: doc, roster, competitionId: comp.id, competitionProfile: profile,
    sourceDocument: { sha256, sourceType: 'OFFICIAL_ASSIGNMENTS', issuer: $('issuer').value.trim() },
    dates: [$('dutyDate').value], coverageMode: $('coverage').value, baseRevision: history.revision_no ?? 0,
    adapterId: 'ttr:workbench', adapterVersion: '1.0.0'
  });
  say('Checking against the schedule…');
  const r = await api('receive', { envelope, upload_ids: [stored.upload_id] });
  if (!r?.batch_id) return say(explain(r), true);
  state.batch = r.batch_id; state.file = file.name;
  $('readSummary').textContent = `${file.name}: ${cells} duties read on ${doc.blocks.length} session block(s); ${roster.entries.size} roster entries.`;
  await refreshQueue();
}));

// --- 2. The queue -----------------------------------------------------------
function cellText(c) {
  if (!c) return '';
  const id = c.identity || {};
  const who = (c.officials || []).map(o => o.raw_name ? `${o.raw_name}${o.reference ? ` (#${o.reference})` : ''}` : `#${o.reference}`).join(', ');
  return `${id.local_time || 'untimed'} · ${id.resource_label || ''}${id.duty_kind ? ` · ${id.duty_kind}` : ''}${who ? ` · ${who}` : ''}`;
}
const label = x => `${x.name}${x.association ? ` (${x.association})` : ''}`;
function group(name, list, selected) {
  const g = document.createElement('optgroup'); g.label = name;
  for (const x of list) g.append(new Option(label(x), x.id, false, Number(x.id) === Number(selected)));
  return g;
}
// One number: suggestions first, then the app's officials, the umpires the
// registry assigns to this competition, a search of the whole registry, and
// "keep as printed".
function officialSelect(p, selected, atComp) {
  const s = document.createElement('select');
  s.append(new Option('— choose —', ''));
  const printedName = p.printed?.[0]?.name || `${p.provider === 'printed_ref' ? '#' : ''}${p.raw_key}`;
  const keep = new Option(`Keep as printed: ${printedName}`, 'printed', false, selected === 'printed');
  keep.dataset.name = printedName; keep.dataset.association = p.printed?.[0]?.association || '';
  s.append(keep);
  const sug = (p.suggestions || []).map(x => ({ id: x.official_id, name: x.name, association: x.association, kind: x.kind || 'app' }));
  remember(sug);
  if (sug.length) s.append(group('Suggested by the printed name', sug, selected));
  s.append(group('TTR Log officials', [...officials.values()].sort((a, b) => a.name.localeCompare(b.name))
    .map(o => ({ id: o.id, name: o.name, association: o.association_code })), selected));
  if (atComp.length) s.append(group('Umpire database: at this competition', atComp, selected));
  return s;
}
// The suggestion to preselect: the only one, or the first when it ranks
// above the rest (an app official, or the one umpire at this competition).
function preferred(sug = []) {
  if (sug.length === 1) return sug[0].official_id;
  const tier = x => x.kind === 'app' || !x.kind ? 0 : x.at_competition ? 1 : 2;
  if (sug.length > 1 && tier(sug[0]) < 2 && tier(sug[0]) < tier(sug[1])) return sug[0].official_id;
  return null;
}
function searchBox(sel) {
  const input = document.createElement('input');
  input.type = 'search'; input.placeholder = 'Search the umpire database'; input.className = 'wb-search';
  let timer;
  input.addEventListener('input', () => {
    clearTimeout(timer);
    timer = setTimeout(async () => {
      const q = input.value.trim();
      sel.querySelector('optgroup[data-search]')?.remove();
      if (q.length < 2) return;
      const r = await api('people', { competition: state.competition.id, query: q });
      if (!Array.isArray(r)) return say(explain(r), true);
      remember(r);
      const g = group(`Found for “${q}” (${r.length}${r.length === 50 ? '+' : ''})`, r, null); g.dataset.search = '1';
      sel.insertBefore(g, sel.children[2] || null);
      if (r.length) sel.value = String(r[0].id);
    }, 300);
  });
  return input;
}

// resolve = false after a preview: re-resolving would send the batch back
// from PREVIEW_READY and the preview would no longer stand.
async function refreshQueue(resolve = true) {
  if (resolve) await api('resolve_batch', { batch: state.batch });
  const q = await api('queue', { batch: state.batch });
  if (q.status === 'ERROR') return say(explain(q), true);
  state.queue = q;
  $('settle').hidden = false;
  const blockers = q.issues.filter(i => i.severity === 'blocker');
  $('settleSummary').textContent = blockers.length
    ? `${blockers.length} point(s) to settle before the changes can be previewed.`
    : 'Nothing is left open. Preview the changes.';
  await renderAliases(q); renderColumns(q); await renderBlockers(q);
  $('docLinks').innerHTML = q.documents.map(d => `<button type="button" data-doc="${esc(d.id)}">Open ${esc(d.original_name)}</button>`).join(' ');
  $('buildPlan').disabled = blockers.some(i => i.detail?.origin !== 'plan');
  say(blockers.length ? 'Read and stored. Settle the points below.' : 'Read and stored.');
}

async function renderAliases(q) {
  const box = $('aliases');
  const rows = q.alias_proposals.filter(p => p.code === 'V05_REF_MISSING');
  if (!rows.length) { box.replaceChildren(); return; }
  box.innerHTML = `<h3>Who is each number? (${rows.length})</h3>
    <p class="muted">An approved answer is remembered for the whole competition: every cell with that number is settled at once.
      A number can be an official of TTR Log, an umpire of your umpire database, or kept as printed and sorted out later.</p>
    <div class="scroll"><table><thead><tr><th>Printed</th><th>Name on the page</th><th>Cells</th><th>Official</th></tr></thead><tbody></tbody></table></div>
    <div class="grid" style="margin-top:10px"><label>Reason<input id="aliasReason" value="Checked against the roster printed with the schedule"></label></div>
    <div class="row" style="margin-top:10px"><button id="approveAliases">Approve the chosen answers</button>
      <button type="button" id="keepRest">Keep every unchosen number as printed</button></div>`;
  const atComp = await loadAtCompetition().catch(() => []);
  const tbody = box.querySelector('tbody');
  for (const p of rows) {
    const tr = document.createElement('tr');
    const printed = (p.printed || []).map(x => `${x.name}${x.association ? ` (${x.association})` : ''}`).join('; ');
    tr.innerHTML = `<td>${p.provider === 'printed_ref' ? '#' : ''}${esc(p.raw_key)}</td><td class="wrap">${esc(printed) || '<span class="muted">not printed</span>'}</td><td>${p.cells}</td><td></td>`;
    const sel = officialSelect(p, preferred(p.suggestions), atComp);
    sel.dataset.rawKey = p.raw_key; sel.dataset.provider = p.provider;
    tr.lastElementChild.append(sel, searchBox(sel));
    tbody.append(tr);
  }
  box.querySelector('#approveAliases').addEventListener('click', e => busy(e.target, async () => {
    const reason = box.querySelector('#aliasReason').value.trim();
    const chosen = [...tbody.querySelectorAll('select')].filter(s => s.value).map(s => {
      const base = { raw_key: s.dataset.rawKey, provider: s.dataset.provider, reason };
      if (s.value !== 'printed') return { ...base, official_id: Number(s.value) };
      const o = s.selectedOptions[0];
      return { ...base, as_printed: o.dataset.association ? { name: o.dataset.name, association: o.dataset.association } : { name: o.dataset.name } };
    });
    if (!chosen.length || !reason) return say('Choose at least one answer and give a reason.', true);
    const r = await api('approve_aliases', { competition: state.competition.id, aliases: chosen });
    if (r.status === 'ERROR') return say(explain(r), true);
    await refreshQueue();
    say(`${r.count} answer(s) approved.`);
  }));
  box.querySelector('#keepRest').addEventListener('click', () => {
    for (const s of tbody.querySelectorAll('select')) if (!s.value) s.value = 'printed';
  });
}

function renderColumns(q) {
  const box = $('columns');
  const rows = q.issues.filter(i => i.code === 'DUTY_COLUMN_NOT_CLASSIFIED' && i.detail?.heading);
  if (!rows.length) { box.replaceChildren(); return; }
  box.innerHTML = `<h3>What is each column? (${rows.length})</h3>`;
  for (const i of rows) {
    const div = document.createElement('div'); div.className = 'wb-issue';
    div.innerHTML = `<header><strong>“${esc(i.detail.heading)}”</strong><span class="muted">${(i.detail.candidates || []).length} cell(s)</span></header>
      <div class="grid"><label>This column is<select>${DUTY_KINDS.map(([v, l]) => `<option value="${v}">${esc(l)}</option>`).join('')}<option value="">Not a duty — leave it out</option></select></label>
      <label>Reason<input value="Column heading as printed by this issuer"></label>
      <label style="align-self:end"><span><input type="checkbox" checked> Remember for ${esc(i.detail.issuer || 'this issuer')}</span></label></div>
      <div class="row"><button>Settle this column</button></div>`;
    const [sel] = div.getElementsByTagName('select'), [reason, remember] = div.getElementsByTagName('input');
    div.querySelector('button').addEventListener('click', e => busy(e.target, async () => {
      const r = await api('classify_column', { batch: state.batch, label: i.detail.heading, duty_kind: sel.value || null, reason: reason.value.trim(), remember: remember.checked });
      if (r?.status === 'ERROR') return say(explain(r), true);
      await refreshQueue();
    }));
    box.append(div);
  }
}

// The printed name under a number differs from the person approved for it:
// the same person written differently, or someone else.
const isSpelling = i => i.code === 'V14_SOURCE_CONFLICT' && i.detail?.origin === 'resolver' && i.detail?.raw_key != null;
async function renderSpellings(q, box) {
  const rows = q.issues.filter(isSpelling);
  if (!rows.length) return;
  const atComp = await loadAtCompetition().catch(() => []);
  const head = document.createElement('div');
  head.innerHTML = `<h3>Printed name differs from the person chosen (${rows.length})</h3>
    <p class="muted">Often the same person written differently (initials, order, country code). Confirm it, or choose again. Either is remembered for the competition.</p>`;
  box.append(head);
  for (const i of rows) {
    const d = i.detail;
    const div = document.createElement('div'); div.className = 'wb-issue';
    div.innerHTML = `<header><strong>#${esc(d.raw_key)}</strong>
      <span>printed: <b>${esc(d.printed_name || '')}</b>${d.printed_association ? ` (${esc(d.printed_association)})` : ''}</span>
      <span>chosen: <b>${esc(d.alias_official || officialName(d.alias_official_id))}</b>${d.alias_association ? ` (${esc(d.alias_association)})` : ''}</span></header>
      <div class="row"><button data-same>Same person</button><span class="muted">or someone else:</span></div>`;
    const sel = officialSelect({ raw_key: d.raw_key, provider: 'printed_ref', printed: [{ name: d.printed_name, association: d.printed_association }], suggestions: [] }, null, atComp);
    sel.dataset.rawKey = d.raw_key;
    const other = Object.assign(document.createElement('button'), { textContent: 'Choose this one instead' });
    const row = div.querySelector('.row'); row.append(sel, searchBox(sel), other);
    const reason = Object.assign(document.createElement('input'), { value: 'Checked against the umpire list', placeholder: 'Reason (required)' });
    const label = document.createElement('label'); label.textContent = 'Reason'; label.append(reason); div.append(label);
    div.querySelector('[data-same]').addEventListener('click', e => busy(e.target, async () => {
      if (!reason.value.trim()) return say('Give a reason.', true);
      const r = await api('accept_alias_name', { competition: state.competition.id, raw_key: d.raw_key, reason: reason.value.trim() });
      if (r.status === 'ERROR') return say(explain(r), true);
      await refreshQueue();
      say(`#${d.raw_key}: “${d.printed_name}” accepted as the same person.`);
    }));
    other.addEventListener('click', () => busy(other, async () => {
      if (!sel.value || !reason.value.trim()) return say('Choose someone and give a reason.', true);
      const o = sel.selectedOptions[0];
      const answer = sel.value === 'printed'
        ? { as_printed: o.dataset.association ? { name: o.dataset.name, association: o.dataset.association } : { name: o.dataset.name } }
        : { official_id: Number(sel.value) };
      const r = await api('replace_alias', { competition: state.competition.id, raw_key: d.raw_key, answer, reason: reason.value.trim() });
      if (r.status === 'ERROR') return say(explain(r), true);
      await refreshQueue();
      say(`#${d.raw_key} settled again.`);
    }));
    box.append(div);
  }
}

async function renderBlockers(q) {
  const box = $('blockers');
  // The same conflict reported once per official reads as one point with a count.
  const groups = new Map();
  for (const i of q.issues.filter(i => i.code !== 'DUTY_COLUMN_NOT_CLASSIFIED' && !isSpelling(i) && !(i.code === 'V05_REF_MISSING' && i.detail?.key?.startsWith('ref:')))) {
    const k = `${i.code}|${[...new Set([...(i.detail?.candidates || []), ...(i.candidate_key ? [i.candidate_key] : [])])].sort().join(',')}`;
    if (groups.has(k)) groups.get(k).times++; else groups.set(k, { ...i, times: 1 });
  }
  const rows = [...groups.values()];
  box.replaceChildren();
  await renderSpellings(q, box);
  if (!rows.length) return;
  box.insertAdjacentHTML('beforeend', `<h3>Other points (${rows.length})</h3>`);
  for (const i of rows) {
    const keys = [...new Set([...(i.detail?.candidates || []), ...(i.candidate_key ? [i.candidate_key] : [])])];
    const div = document.createElement('div'); div.className = 'wb-issue';
    div.innerHTML = `<header><code>${esc(i.code)}</code><span class="wb-tag">${esc(i.severity)}</span><span>${esc(i.detail?.message || '')}${i.times > 1 ? ` (${i.times}×)` : ''}</span></header>
      <div class="wb-cells">${keys.map(k => `<div>${esc(cellText(q.candidates[k]))}${q.candidates[k]?.decision?.action === 'exclude' ? ' <span class="wb-tag">left out</span>' : ''}</div>`).join('')}</div>`;
    if (i.severity === 'blocker' && keys.length) {
      // One button per cell: settling a conflict usually means leaving out
      // one side of it, not both.
      const cells = div.querySelector('.wb-cells');
      cells.innerHTML = '';
      const reason = Object.assign(document.createElement('input'), { placeholder: 'Why a cell is left out (required)' });
      for (const k of keys) {
        const row = document.createElement('div'); row.className = 'row';
        const out = q.candidates[k]?.decision?.action === 'exclude';
        row.innerHTML = `<span>${esc(cellText(q.candidates[k]))}</span>${out ? '<span class="wb-tag">left out</span>' : ''}`;
        if (!out) {
          const b = Object.assign(document.createElement('button'), { textContent: 'Leave out' });
          b.dataset.cell = k;
          b.addEventListener('click', () => busy(b, async () => {
            if (!reason.value.trim()) return say('Give a reason.', true);
            const r = await api('decide', { batch: state.batch, candidate_key: k, choice: { action: 'exclude' }, reason: reason.value.trim() });
            if (r.status === 'ERROR') return say(explain(r), true);
            if (i.detail?.origin === 'adapter') {
              const excluded = keys.filter(x => x === k || q.candidates[x]?.decision?.action === 'exclude');
              const c = await api('close_adapter_blocker', { issue: i.id, excluded, reason: reason.value.trim() });
              if (c.status === 'ERROR') return say(explain(c), true);
            }
            await refreshQueue();
          }));
          row.append(b);
        }
        cells.append(row);
      }
      const label = document.createElement('label'); label.textContent = 'Reason'; label.append(reason);
      div.append(label);
    }
    box.append(div);
  }
}

$('docLinks').addEventListener('click', async e => {
  const id = e.target.dataset?.doc; if (!id) return;
  const r = await fetch(`${functionsUrl}/csdm-upload?document=${encodeURIComponent(id)}`, { headers: { authorization: `Bearer ${await token()}`, apikey: cfg.anonKey } });
  const b = await r.json().catch(() => ({}));
  if (!r.ok || !b.url) return say(explain(b), true);
  window.open(b.url, '_blank', 'noopener');
});

// --- 3. Preview, acknowledge, approve and save --------------------------------
$('buildPlan').addEventListener('click', () => busy($('buildPlan'), async () => {
  const h = await api('history', { competition: state.competition.id });
  const r = await api('plan', { batch: state.batch, base_revision: h.revision_no });
  if (r.status === 'WAITING_RESOLUTION') { await refreshQueue(); return say('The preview found conflicts. Settle them below.', true); }
  if (!r.plan) return say(explain(r), true);
  await refreshQueue(false);
  await ensureNames(planIds(r.plan));
  showPlan(r, 'Changes to approve');
}));

// Every person id a plan names, for their names.
const planIds = p => [
  ...(p.assignments || []).flatMap(a => [a.official_id, a.replaces?.official_id]),
  ...(p.cancellations || []).flatMap(c => (c.crew || []).map(x => x.official_id)),
  ...(p.operations || []).flatMap(o => [o.before?.official_id, o.set?.official_id])
].filter(Boolean);
function showPlan(r, title) {
  state.plan = r; $('preview').hidden = false; $('receipt').replaceChildren(); $('retry').hidden = true;
  $('previewTitle').textContent = title;
  const p = r.plan;
  const counts = p.kind === 'reversal'
    ? [['changes', p.counts.operations], ['left as they are', p.counts.excluded]]
    : [['new duties', p.counts.duty_blocks_created], ['changed duties', p.counts.duty_blocks_updated], ['officials assigned', p.counts.assignments_created], ['cancelled', p.counts.duty_blocks_cancelled + p.counts.assignments_cancelled]];
  $('counts').innerHTML = counts.map(([l, n]) => `<div class="metric"><strong>${n}</strong><small>${esc(l)}</small></div>`).join('');
  $('warnings').innerHTML = (p.warnings || []).map(w => `<label class="wb-warn"><input type="checkbox" data-warning="${esc(w.id)}"><span><code>${esc(w.code)}</code> ${esc(w.detail?.message || '')}</span></label>`).join('');
  $('changes').innerHTML = p.kind === 'reversal' ? reversalTable(p) : changeTables(p);
  if (r.no_change) $('changes').insertAdjacentHTML('afterbegin', '<p class="muted">Nothing would change: the schedule already says this. Saving records that the file was checked.</p>');
  const sync = () => { $('approve').disabled = [...$('warnings').querySelectorAll('input')].some(x => !x.checked); };
  $('warnings').addEventListener('change', sync); sync();
  $('preview').scrollIntoView({ behavior: 'smooth' });
  say('Check the changes, then approve.');
}
const duty = code => { const m = /^duty:(\d{4}-\d{2}-\d{2}):([^:]+(?::\d{2})?):(.+)$/.exec(code || ''); return m ? `${m[1]} ${m[2]} · ${m[3]}` : code; };
const tag = op => `<span class="wb-tag ${esc(op)}">${esc(op)}</span>`;
function changeTables(p) {
  const duties = p.duty_blocks.filter(d => d.op !== 'none');
  const asg = p.assignments.filter(a => a.op !== 'none');
  const dutyRows = duties.map(d => `<tr><td>${tag(d.op)}</td><td>${esc(d.after.local_date)} ${esc(d.after.local_time || 'untimed')}</td><td>${esc(d.after.resource_code)}</td><td>${esc(d.after.duty_kind)}</td>
    <td class="wrap">${d.op === 'update' ? Object.keys(d.after).filter(k => JSON.stringify(d.after[k]) !== JSON.stringify(d.before?.[k])).map(k => `${esc(k)}: <span class="wb-old">${esc(d.before?.[k])}</span> → ${esc(d.after[k])}`).join('<br>') : ''}</td></tr>`).join('');
  const asgRows = asg.map(a => `<tr><td>${tag(a.op)}</td><td>${esc(duty(a.duty_code))}</td><td>${esc(a.role_code)}${a.role_slot > 1 ? ` ${a.role_slot}` : ''}</td>
    <td>${a.replaces ? `<span class="wb-old">${esc(officialName(a.replaces.official_id))}</span> → ` : ''}${esc(officialName(a.official_id))}</td></tr>`).join('');
  const cancelRows = (p.cancellations || []).map(c => `<tr><td>${tag('cancel')}</td><td>${esc(duty(c.code))}</td><td class="wrap">${(c.crew || []).map(x => esc(officialName(x.official_id))).join(', ')}</td><td class="wrap">${esc(c.source?.document || '')}</td></tr>`).join('');
  return `${dutyRows ? `<h3>Duties</h3><div class="scroll"><table><thead><tr><th></th><th>When</th><th>Where</th><th>Kind</th><th>Change</th></tr></thead><tbody>${dutyRows}</tbody></table></div>` : ''}
    ${asgRows ? `<h3>Officials</h3><div class="scroll"><table><thead><tr><th></th><th>Duty</th><th>Role</th><th>Official</th></tr></thead><tbody>${asgRows}</tbody></table></div>` : ''}
    ${cancelRows ? `<h3>Cancelled</h3><div class="scroll"><table><thead><tr><th></th><th>Duty</th><th>Crew</th><th>Last stated by</th></tr></thead><tbody>${cancelRows}</tbody></table></div>` : ''}`;
}
function reversalTable(p) {
  const ops = p.operations.map(o => `<tr><td>${tag(o.set?.status === 'cancelled' ? 'cancel' : 'update')}</td><td>${esc(o.entity_kind)}</td><td class="wrap">${o.entity_kind === 'assignment' && o.before?.official_id ? esc(officialName(o.before.official_id)) : esc(duty(o.before?.code) || '')}</td><td class="wrap">${o.set?.status === 'cancelled' ? 'cancelled' : `back to: ${esc(Object.entries(o.set || {}).map(([k, v]) => `${k} ${k === 'official_id' ? officialName(v) : v}`).join(', '))}`}</td></tr>`).join('');
  const ex = p.excluded.map(x => `<tr><td>${esc(x.entity_kind)}</td><td class="wrap">${esc(x.why)}</td></tr>`).join('');
  return `<p>Undoes revision ${esc(p.reverses_revision)}: <em>${esc(p.reason)}</em></p>
    ${ops ? `<h3>Undone</h3><div class="scroll"><table><tbody>${ops}</tbody></table></div>` : ''}
    ${ex ? `<h3>Left as they are</h3><div class="scroll"><table><tbody>${ex}</tbody></table></div>` : ''}`;
}

async function save() {
  const r = state.plan, comp = state.competition.id;
  const keyName = `csdm-commit:${r.plan_id}`;
  const key = sessionStorage.getItem(keyName) || crypto.randomUUID();
  sessionStorage.setItem(keyName, key);
  let result;
  try {
    const acknowledged = [...$('warnings').querySelectorAll('input:checked')].map(x => x.dataset.warning);
    const a = await api('approve', { plan: r.plan_id, digest: r.digest, acknowledged });
    if (a.status !== 'APPROVED' && a.code !== 'ALREADY_APPROVED') return say(explain(a), true);
    say('Saving…');
    result = await api('commit', { plan: r.plan_id, digest: r.digest, idempotency_key: key });
  } catch (e) {
    // A timeout: ask what happened to this save before trying again.
    const known = await api('receipt', { competition: comp, idempotency_key: key }).catch(() => null);
    if (!known || known.status === 'UNKNOWN_KEY') { $('retry').hidden = false; return say('The connection dropped before the server answered. Nothing is known to be saved; try again — it cannot be saved twice.', true); }
    result = known;
  }
  $('retry').hidden = true;
  if (result.status === 'COMMITTED' || result.status === 'NO_CHANGE') {
    sessionStorage.removeItem(keyName);
    $('approve').disabled = true;
    $('receipt').innerHTML = `<p class="wb-receipt">${result.status === 'COMMITTED' ? `Saved as revision <strong>${esc(result.revision_no)}</strong>.` : 'Checked: nothing needed to change.'}${result.replayed ? ' (This save had already gone through.)' : ''}</p>`;
    say(result.status === 'COMMITTED' ? `Saved as revision ${result.revision_no}.` : 'Nothing needed to change.');
    await loadHistory();
  } else {
    say(explain(result), true);
    if (result.code === 'V11_STALE_PLAN') $('approve').disabled = true;
  }
}
$('approve').addEventListener('click', () => busy($('approve'), save));
$('retry').addEventListener('click', () => busy($('retry'), save));

// --- History and reversal ----------------------------------------------------
async function loadHistory() {
  if (!state.competition) return;
  const h = await api('history', { competition: state.competition.id });
  if (h.status === 'ERROR') return say(explain(h), true);
  state.revision = h.revision_no;
  // Days that already have a saved schedule. Read through the Schedule page's reading; until that is
  // installed the page cannot tell, and asks nothing.
  const sch = await api('schedule', { competition: state.competition.id }).catch(() => null);
  state.savedDates = Array.isArray(sch?.duties) ? new Set(sch.duties.map(d => d.date)) : null;
  $('history').innerHTML = h.revisions.map(r => `<tr><td>${r.revision_no}</td><td>${esc(new Date(r.committed_at).toLocaleString())}</td><td class="wrap">${esc(r.reason)}</td><td>${r.changes}</td>
    <td>${r.origin === 'document' || r.origin === 'reversal' ? `<button data-reverse="${r.revision_no}">Undo…</button>` : ''}</td></tr>`).join('') || '<tr><td colspan="5" class="muted">Nothing saved through the workbench yet.</td></tr>';
}
$('refreshHistory').addEventListener('click', () => busy($('refreshHistory'), loadHistory));
$('history').addEventListener('click', e => {
  const rev = e.target.dataset?.reverse; if (!rev) return;
  const cell = e.target.parentElement;
  cell.innerHTML = `<div class="row"><input placeholder="Why undo revision ${esc(rev)}?" maxlength="300"><button>Preview the undo</button></div>`;
  cell.querySelector('button').addEventListener('click', ev => busy(ev.target, async () => {
    const reason = cell.querySelector('input').value.trim();
    if (!reason) return say('Give a reason for undoing it.', true);
    const r = await api('propose_reversal', { competition: state.competition.id, revision: Number(rev), reason });
    if (!r.plan) return say(explain(r), true);
    $('settle').hidden = true;
    await ensureNames(planIds(r.plan));
    showPlan(r, `Undo revision ${rev}`);
  }));
});

db.auth.onAuthStateChange(ev => { if (ev === 'SIGNED_OUT') { $('app').hidden = true; $('login').hidden = false; } });
start().catch(e => say(e.message, true));
