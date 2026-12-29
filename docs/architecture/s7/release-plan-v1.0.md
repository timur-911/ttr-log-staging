# CSDM S7 — Shadow release plan v1.0

**Status:** proposed, 23 December 2026. The owner chose the launch mode on 22 December 2026: **shadow first**. The engine goes to production switched off; when switched on, the admin imports schedules into `csdm` only. `public` (the current app's tables) is never written, `write_mode` stays `legacy` for every competition, and nothing in the app reads `csdm`. The bridge into the app and the cutover (M3) are later, separate decisions.
**Nothing here has been run against production.** Every production step below needs the owner's explicit go-ahead at the time.

## 1. What is released

| Piece | Where | Production effect |
|---|---|---|
| Schema `csdm` (S2 foundation + backfill from `public`, S3 engine) | `db/csdm/s2/*.sql`, `db/csdm/s3/01`–`11` | New schema; reads `public` once during backfill, never writes it |
| Schema `csdm_api` (SECURITY DEFINER wrappers) | `09-api.sql`, `10-retention.sql`, `11-workbench.sql` | Must be added to the API's exposed schemas |
| Private bucket `csdm-sources` (PDF, 15 MB, no policies) | `09-api.sql` | New bucket |
| Edge function `csdm-upload` | `server/csdm-upload/` | New function, admin JWT required |
| Edge function `csdm-retention` | `server/csdm-retention/` | New function, service key required; daily schedule |
| Workbench page | `workbench.html`, `csdm/workbench.mjs`, `csdm/workbench-config.js` | New page in the site repo, admin only |
| Switch `csdm.engine_gate` | `03-receive.sql`, `db/csdm/release/gate.sql` | Off at install; every engine entry refuses `ENGINE_DISABLED` until switched on with a reason (audited) |

The sandbox guards (`csdm.s2_isolated`, `csdm.s3_isolated`) are unchanged; the migrations also accept the release marker `csdm.release=csdm-v1`, set only by the release runner for its own session.

## 2. Tools

`db/csdm/release/release.sh preflight|apply|verify|rollback` with `CSDM_DB_URL` (production) or `CSDM_CONTAINER` (rehearsal). `apply` and `rollback` refuse unless `CSDM_CONFIRM` repeats the target host.

- `preflight.sql`: read-only. Postgres 17, required `public` tables, `csdm` absent, `csdm_api` absent or empty, bucket absent, every competition time zone valid; reports counts and whether `pg_cron`/`pg_net` are available.
- `apply`: preflight, then the 13 files in order, then S2's own verification (exact reconstruction of legacy data, counts, RLS) and `verify-release.sql` (switch off, all `legacy`, bucket private without policies, no API role reaches `csdm`, `anon` executes nothing in `csdm_api`, service_role-only set exactly {record_upload, retention_plan, retention_notified, retention_deleted}, every function SECURITY DEFINER where callable and with a pinned `search_path`).
- `gate.sql -v on=true|false -v reason='…'`: the switch, with an audit event.
- `rollback`: refuses while switched on, if any `write_mode` moved, if `public` depends on `csdm`, or if imports exist and `CSDM_DISCARD_SHADOW=yes` is not given; all refusals happen before any file is deleted. Then empties and removes the bucket (Storage API), drops the `csdm_api` functions and `csdm`.

## 3. Evidence so far (sandbox, RC12 fixture)

- Full S2+S3 suite: 100 checks pass, including the new X (switched off ⇒ `ENGINE_DISABLED`).
- `rehearse.sh` (S7-1…S7-5): from RC12 alone, preflight → apply → verify → upload refused while off → switch on → the workbench end to end in a real browser (W1–W6) → switch off → rollback refused without `discard_shadow` and nothing deleted → rollback → RC12 manifest of `public` byte-identical → apply again → rollback again → identical.

Real data, 23 December 2026 (owner's choice: production read with SELECT only, nothing written there). Production's `public` schema matched the sandbox column for column; the only difference was the body of `ttr_can_view_login_log`, which the release does not use. The application tables the release reads were copied into the sandbox (1 competition `chengdu-2026`, Asia/Shanghai; 20 teams, 155 players, 19 officials, 63 matches, 60 reviews, 4 profiles). Sign-in accounts were replaced by placeholders, and the sheet observations and supplemental reviews, which only enter the backfill's fingerprint, were left out. On that copy: preflight PASS, apply PASS (S2's exact reconstruction of all 63 matches and 60 reviews, release checks), the engine refused while off, rollback, `public` identical, apply again, rollback, identical. The backfill raised 16 warnings `V13_TIME_UNCERTAIN` (a match's start follows an earlier match that the data does not date). This is S2's designed behaviour, not a stop. The copy was then erased and the RC12 fixture restored.

Step 1 below is therefore done, except for one thing: a real PDF imported on real data, which needs the engine switched on (step 8).

## 4. Steps

Each step: who, and what proves it worked. Owner = Timur.

1. **Rehearsal on a copy of production.** Done on 23 December 2026, see §3. To repeat it: read production with SELECT only, load into the sandbox. Run `release.sh apply` against it, then `rehearse`-style checks by hand: switch on, one real PDF through the workbench on a past competition, switch off, `rollback`. Fix any backfill stop found here before going further. *Go/no-go 1.*
2. **Backup**: confirm a fresh point-in-time/daily backup of production exists, note its time.
3. **Expose `csdm_api`**: add it to the API exposed schemas (Dashboard → API settings) *before* step 4's `09-api.sql` is needed by the API; the schema is created empty first if needed (`CREATE SCHEMA csdm_api; REVOKE ALL ON SCHEMA csdm_api FROM PUBLIC`).
4. **Apply**: `CSDM_DB_URL=… CSDM_CONFIRM=<host> release.sh apply`. Must end `APPLY PASS`. *Go/no-go 2*: the S2 verification shows exact reconstruction for every competition.
5. **Edge functions**: deploy `csdm-upload` and `csdm-retention`; secrets `ALLOWED_ORIGINS` (the site origin), `SMTP_HOST`, `SMTP_PORT=465`, `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM`, `SITE_URL`.
6. **Retention schedule**: enable `pg_cron` and `pg_net`; store the service key in Vault; one daily job calling `csdm-retention`. A failed letter keeps the file (by design), so a broken mailbox cannot delete anything early.
7. **Workbench page** in the site repo (`timur-911/ttr-log`): add the three files, fill `workbench-config.js` with the project URL and publishable key (no service key), deploy. While switched off it shows the page and every action answers "schedule import is switched off".
8. **Switch on**: `gate.sql -v on=true -v reason='shadow trial'`. First import on a finished competition, then on the next real one. *Go/no-go 3*: preview matches the PDF, commit and undo work, the retention letter arrives the day before deletion.

## 5. Rollback matrix

| Situation | Action | Data loss |
|---|---|---|
| Something looks wrong, investigate | `gate.sql on=false` | none |
| Before any import | `release.sh rollback` | none |
| After imports (shadow) | switch off, `CSDM_DISCARD_SHADOW=yes release.sh rollback` | the shadow import history and stored PDFs; the app is unaffected |
| Edge function misbehaves | undeploy it; the switch can stay off | none |
| Workbench page | remove the page from the site | none |
| `public` damaged | not reachable by this release (nothing writes it, checked by `verify-release.sql` and the manifest); restore from step 2's backup | per backup |

After rollback, remove `csdm_api` from the exposed schemas, then drop the empty schema.

## 6. What the owner needs to do or give

- Attach `timur-911/ttr-log` to this work (step 7).
- SMTP credentials (entered as function secrets by the owner, not passed through chat).
- Explicit approval for each of steps 3–8 on production.

## 7. Upgrade: people beyond the app's officials (migration 12)

Owner decision, 29 December 2026: a printed number can be settled as an
official of the app, an umpire of the owner's umpire database (project Umpires,
schema `core`), or a person kept exactly as printed, to be sorted out later.
All three live in `csdm` only; `public` is not written, `write_mode` stays
`legacy`.

- `db/csdm/s3/12-people.sql`: five tables (`registry_person`,
  `registry_event_link`, `registry_event_umpire`, `registry_sync`,
  `printed_person`, RLS on, no grants), the view `csdm.person`, word-set name
  matching `csdm.name_key`, ranked suggestions (app → umpires assigned to the
  competition → rest of the registry), `approve_aliases` accepting any person
  id or `as_printed`, and the admin read `csdm_api.people`. Person ids: app
  officials keep theirs, registry = 1 000 000 000 + core id, printed from
  2 000 000 000.
- `db/csdm/registry/sync-umpires.sh`: reads `core` in a read-only session and
  loads the registry in one transaction. Never writes Umpires or `public`.
  `LINK=<competition>=<core event id>` with `LINK_REASON` ties a competition to
  a core event, so its assigned umpires rank first.
- Workbench: per number, suggestions, TTR Log officials, umpires at this
  competition, a search of the umpire database, "Keep as printed", and "Keep
  every unchosen number as printed".

Production steps, each with the owner's approval:

1. `CSDM_DB_URL=… CSDM_CONFIRM=<host> bash db/csdm/release/release.sh upgrade`
   (applies 12 if absent, checks 44 tables and the grants; the switch may stay on).
2. `UMPIRES_DB_URL=… CSDM_DB_URL=… bash db/csdm/registry/sync-umpires.sh`.
3. Site patch with the workbench changes.

Evidence: sandbox suite 105 PASS (new N, S, E, W checks and W2 in the
browser: an umpire found by search and a number kept as printed); rehearsal
S7-1…S7-6 PASS, S7-6 being this upgrade on a running release.

## 8. Upgrade: printed spellings (migration 13)

First real import: numbers settled with umpires of the database whose names
are written differently there ("M S Bindu" / MOHANA SASIDHARAN Bindu, MAL /
MAS) came back as V14 conflicts. `13-alias-names.sql`: each approval records
the names printed under the number as accepted spellings
(`alias_printed_name`); V14 is raised only for a spelling not accepted;
`accept_alias_name` ("same person") and `replace_alias` ("someone else", the
old alias kept in `alias_withdrawn`) settle an open V14. Workbench: a section
"Printed name differs from the person chosen" with both actions.
Production: `release.sh upgrade` (applies 13 only; 46 tables).
Evidence: suite 109 PASS (T1–T3, W7 in the browser), rehearsal S7-1…S7-6 PASS,
and upgrade from the release as installed (up to 12) applying 13 alone.

## 9. Upgrade: tournaments of the engine's own (migration 14)

The import page offered only `public.competitions` (one: Chengdu 2026). Past
tournaments, such as the 2025 Asian Championships in Bhubaneswar, are now
added in `csdm.competition` alone (with their own `competition_state`), from
the page or `csdm_api.add_competition`. Every read of a competition's name,
dates or time zone (resolve, plan, commit, retention) goes through the view
`csdm.competition_any`. `public` is not written. Retention applies as to any
competition: the PDF of a past tournament is due for deletion three days after
its end, so right away; the imported schedule stays.
Production: `release.sh upgrade` (applies 14; 47 tables).
Evidence: suite 113 PASS (C1, C2, W8), rehearsal S7-1…S7-6 PASS, and upgrade
from the release as installed (up to 13) applying 14 alone.
