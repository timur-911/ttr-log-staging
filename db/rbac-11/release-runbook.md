# RBAC-11G — Production release runbook

**Current status (2026-12-18): CLOSED / GO — RC12 is the final live Production Release.** See [Final Go/No-Go Report](final-go-no-go-report.md) for final owner acceptance, Production Smoke Test PASS (10/10), opening evidence and residual limitations. All earlier NO-GO/PENDING statements and command blocks below are retained as historical preparation and recovery evidence, not current instructions. Do not replay the cutover. No additional Production changes are authorized by closure.

2026-12-17 | Technical acceptance PASS; deployment NO-GO pending operational gates. This is a command-level operator runbook, not authorization to execute Production writes. No Production writes performed in preparation.

## Immutable inputs and evidence
- Production repo timur-911/ttr-log, main baseline `1c236e8e6e04da3d9605e20a0fb8a618a35b662e` (v0.8.1). Staging repo timur-911/ttr-log-staging, RC12 `91b403c985e6e824dbf56f13d04a501cbdae64d3`. Test commit `e4da9f194f53e8de872bc27d88de0445c6b82167`. Acceptance `99d12a7a4b4137d79ac292fc580567e2dd98cc3b`.
- CI: https://github.com/timur-911/ttr-log-staging/actions/runs/50097794076 ; regression https://github.com/timur-911/ttr-log-staging/actions/runs/50097794273. 5/5 preflight, 117 API cases, 12/12 E, 4/4 SEC, 7/7 performance, 210 measurements, 30/30 XLSX, cleanup PASS.
- Reviewed SQL from test commit above: preflight blob d924203d7d875f49eca5e8b843f7e91e3cc9955e; forward b4fa8a820eeb9f6a6336580a696ab98b991a852d; validate 61cfee8f3c096e84a29b060f04ff7e6c77253e47; rollback 739dd7d9f1588bb1a63c487470997952b744d2e7. Verify blobs locally before use. Do not use older db/rbac-06 SQL.
- Production Supabase project nsxtbsmcmwmjyelhfyum, Free plan; 4 Auth users, 0 storage buckets/objects at read-only check. Operator created logical backup (roles/schema/data), SHA-256 3/3 OK, initial and final manifests matched. Local Supabase PostgreSQL 17.12 restore v2 matched original public schema/data/profile manifest exactly after default ACL preparation; Auth structural counts and representative admin/match official sign-in verified; five sequences and five extension versions checked, public Realtime table/columns/filter matched; encrypted off-device backup verified by cloud download and SHA-256. Free plan requires independent logical backup; no PITR. Baseline preflight previously obtained: 1 admin, 3 observers, 0 match officials, 60 native, 130 combined, 97 angle. Compare actual fresh baseline; do not blindly reuse hashes from earlier check.
- GitHub metadata: public repo, default branch main, admin permission. Operator CLI evidence: Pages legacy main/root, built, no custom domain, HTTPS enforced, https://timur-911.github.io/ttr-log/. Two active workflows: TTR PostgreSQL RBAC Tests (455503210) and pages-build-deployment (434502385). Operator verified latest Pages build 1464780545 deployed BASE, remote main still BASE, no .github tree on main; RBAC workflow path returns 404 on main and latest five runs belong to release/v0.9.0-performance. Selective runtime push preserves absence of workflows; external automation not independently ruled out. Compare reports 28 commits ahead, 0 behind, 46 changed files including SQL/tests. Do not merge RC history or overwrite whole repository.

## A. Read-only configuration and local preparation (allowed now)
Run in a fresh Bash shell on operator machine. Use SSH or authenticated gh. Do not paste database passwords, tokens, dumps or personal data into chat/GitHub. Keep private evidence outside cloud-sync and public repositories. Stop on every nonzero exit. Review output, do not blindly run subsequent sections.
```bash
set -euo pipefail
umask 077
export WORK="$(mktemp -d "$HOME/ttr-release-XXXXXX")"
export BASE=1c236e8e6e04da3d9605e20a0fb8a618a35b662e
export RC=91b403c985e6e824dbf56f13d04a501cbdae64d3
export TEST=e4da9f194f53e8de872bc27d88de0445c6b82167
gh api repos/timur-911/ttr-log/pages > "$WORK/pages.json"
gh api repos/timur-911/ttr-log/actions/workflows > "$WORK/workflows.json"
gh api repos/timur-911/ttr-log/pages/builds/latest > "$WORK/last-build.json" # for legacy branch builds; if unavailable, inspect Actions deployment instead
git clone git@github.com:timur-911/ttr-log.git "$WORK/prod"
cd "$WORK/prod"
git fetch origin main
test "$(git rev-parse origin/main)" = "$BASE"
git remote add staging git@github.com:timur-911/ttr-log-staging.git
git fetch staging rc12-security main
git cat-file -e "$RC^{commit}"; git cat-file -e "$TEST^{commit}"
git switch --detach "$BASE"
git ls-tree -r "$BASE" -- .github CNAME .nojekyll > "$WORK/infra-before.txt"
mkdir "$WORK/sql"
for name in preflight forward validate rollback; do git show "$TEST:db/rbac-11/reviewed/$name.sql" > "$WORK/sql/$name.sql"; done
test "$(git hash-object "$WORK/sql/preflight.sql")" = d924203d7d875f49eca5e8b843f7e91e3cc9955e
test "$(git hash-object "$WORK/sql/forward.sql")" = b4fa8a820eeb9f6a6336580a696ab98b991a852d
test "$(git hash-object "$WORK/sql/validate.sql")" = 61cfee8f3c096e84a29b060f04ff7e6c77253e47
test "$(git hash-object "$WORK/sql/rollback.sql")" = 739dd7d9f1588bb1a63c487470997952b744d2e7
git diff --name-status "$BASE" "$RC"
```
Review Pages JSON (build_type/source, html_url, cname, https_enforced), workflows, branch protection and actual deployed SHA. If source is not main/root, adapt and review deployment plan before GO; do not change Pages settings. If API fails, inspect Settings > Pages and Actions manually. Confirm existing workflows contain no unexpected DB migration or deployment triggers.

## B. Prepare deployment commit locally (no push)
```bash
cd "$WORK/prod"
git switch -c release/rc12-local "$BASE"
files=(app.js dashboard-bundle.js dashboard.html data-cache.js export.html index.html journal.html login-log.html performance.js permissions.js resource-loader.js role-ui.js schedule-import.js statistics-bundle.js statistics.html styles.css vendor)
git restore --source="$RC" --staged --worktree -- "${files[@]}"
git diff --cached --name-status
git diff --cached --quiet -- .github CNAME .nojekyll db tests
git diff --cached --check -- . ":(exclude)vendor/supabase.js"
git diff --quiet "$RC" -- "${files[@]}"
git commit -m "Release RC12: validated RBAC and local pinned dependencies"
export DEPLOY="$(git rev-parse HEAD)"
git ls-tree -r "$DEPLOY" -- .github CNAME .nojekyll > "$WORK/infra-after.txt"
cmp "$WORK/infra-before.txt" "$WORK/infra-after.txt"
git diff --exit-code "$RC" "$DEPLOY" -- "${files[@]}"
git diff --name-status "$BASE" "$DEPLOY"
```
Review actual diff for unexpected files, secrets, environment settings. Whitespace exceptions: vendor/supabase.js upstream formatting and dashboard-bundle.js line 161 trailing space already present in frozen RC; preserve exact bytes. Operator accepted both for this release. All remaining RC-vs-BASE differences are excluded db/tests documentation and test code; compare again locally to confirm no omitted runtime path. DEPLOY created locally: 47b3c8b6db2c4c1e671ef667ad1706b71c835387, parent BASE, 26 runtime files (3679 additions/64 deletions), clean tree, RC runtime equivalence and infrastructure integrity exit 0. Five vendor hashes matched. Static smoke 6/6; local API-adapted copy functional smoke 36/36, no historical TTR writes. Do not recreate or push yet.

## C. Backup / restore readiness — mandatory before GO
Install PostgreSQL 17 client, Supabase CLI, Docker; verify `supabase db dump --help`, `psql --version`. Use Dashboard Connect session-mode port 5432 (not transaction pooler); use existing password, no reset under read-only authorization. Load PRODUCTION_DB_URL privately with TLS from dashboard; no echo, history or shell tracing. Confirm project ID in hostname or username. Backup reads only, restore target must be separately provisioned isolated PostgreSQL/Supabase 17, never Production or Umpires. Do not create a paid cloud project without approval.
```bash
case "$PRODUCTION_DB_URL" in *nsxtbsmcmwmjyelhfyum*) ;; *) echo "Wrong production URL"; exit 1;; esac
mkdir -m 700 "$WORK/backup"
cd "$WORK/backup"
psql -X "$PRODUCTION_DB_URL" -f "$WORK/sql/preflight.sql" > preflight-before.txt
supabase db dump --db-url "$PRODUCTION_DB_URL" -f roles.sql --role-only
supabase db dump --db-url "$PRODUCTION_DB_URL" -f schema.sql
supabase db dump --db-url "$PRODUCTION_DB_URL" -f data.sql --use-copy --data-only -x storage.buckets_vectors -x storage.vector_indexes
psql -X "$PRODUCTION_DB_URL" -f "$WORK/sql/preflight.sql" > preflight-after.txt
cmp preflight-before.txt preflight-after.txt
test -s roles.sql && test -s schema.sql && test -s data.sql
shasum -a 256 roles.sql schema.sql data.sql > SHA256SUMS
shasum -a 256 -c SHA256SUMS
```
These are three logical dumps, not a guaranteed single snapshot. Re-run under authorized write freeze; include auth changes in freeze, compare manifests and auth row counts before/after; check schema customizations on auth/storage, extensions, publications, auth settings, vault/encryption and external services per official docs. Ensure no storage objects appeared. Preserve config securely without exposing credentials. Store encrypted backup separately and verify retrieval. Verify data.sql includes required auth users, identities and profile/data tables; never disclose password hashes. Restore into an isolated clean Supabase target with appropriate extensions/config, using documented restore method below; record any target-specific adaptations separately, never silently ignore errors. Confirm target independently before executing.
```bash
case "$RESTORE_DB_URL" in *nsxtbsmcmwmjyelhfyum*|*seikkiiqmbpwgeyuoxge*) echo "Forbidden target"; exit 1;; esac
test "$RESTORE_DB_URL" != "$PRODUCTION_DB_URL"
# Operator must verify isolated target hostname/port and identity independently.
# Tested local sandbox only; verify clean auth.users=0 and public.profiles absent.
test "$RESTORE_DB_URL" = "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
cat > "$WORK/sql/restore-preparation.sql" <<'SQL'
\set ON_ERROR_STOP on
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM postgres, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM postgres, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM postgres, anon, authenticated, service_role;
SQL
shasum -a 256 -c SHA256SUMS
psql -X "$RESTORE_DB_URL" --single-transaction --set ON_ERROR_STOP=1 --file roles.sql --file "$WORK/sql/restore-preparation.sql" --file schema.sql --command "SET session_replication_role = replica" --file data.sql
psql -X "$RESTORE_DB_URL" -f "$WORK/sql/preflight.sql" > restore-manifest.txt
cmp preflight-before.txt restore-manifest.txt
```
Restore PASS only after manifest equivalence (investigate any platform-specific differences), auth/profile counts, key constraints, RLS, triggers, publications and representative auth/access tests. Verify restoration of relevant config and record recovery time. Rehearse reviewed forward/validate/rollback on restored isolated target before GO; no actual Production restore in this stage. If restore cannot be demonstrated, NO-GO.

## D. GO gate (separate explicit owner authorization required)
Require verified Pages configuration, local release commit/diff, backup checksum + successful restore record, maintenance window, all writers stopped (including existing clients, automation and auth/admin changes), release/rollback credentials and operator access, no schema drift, latest Production main still BASE. Obtain fresh preflight and compare to approved snapshot; any unexplained drift means STOP. Record fresh before profiles/schema/data and migrated_profiles as P0/S0/D0/MP in private manifest. Git bundle of baseline may be created locally now; remote backup tag only after GO. No fake freeze: owner must confirm enforcement. No change to Production until explicit GO.

## E. Execution — DO NOT RUN NOW
After explicit GO and maintenance freeze, obtain final backup and validate as above; if backup differs from tested snapshot, restore and verify that new snapshot before advancing. Confirm baseline SHA again. Create protected local and remote rollback tag (no force):
```bash
cd "${PROD_REPO:-$WORK/prod}"
git fetch origin main; test "$(git rev-parse origin/main)" = "$BASE"
git tag -a pre-rc12-20261217 "$BASE" -m "Pre-RC12 rollback baseline"
git bundle create "$WORK/backup/pre-rc12.bundle" refs/tags/pre-rc12-20261217
git bundle verify "$WORK/backup/pre-rc12.bundle"
git push origin refs/tags/pre-rc12-20261217
psql -X "$PRODUCTION_DB_URL" -f "$WORK/sql/preflight.sql" > "$WORK/final-preflight.txt"
# Assign P0 S0 D0 MP manually from reviewed fresh manifest; no stale constants.
psql -X "$PRODUCTION_DB_URL" -v expected_profiles="$P0" -v expected_schema="$S0" -v expected_data="$D0" -f "$WORK/sql/forward.sql" > "$WORK/forward-result.txt"
psql -X "$PRODUCTION_DB_URL" -f "$WORK/sql/validate.sql" > "$WORK/validate-result.txt"
```
Check committed output: profiles=MP, data=D0, roles 1 admin/3 match_official/0 observers, native/combined/angles unchanged, policies/triggers correct. Record new schema/profile/data as S1/P1/D1. If forward failed prior to commit, verify baseline; if commit status uncertain, query read-only and do not rerun blindly. If validation fails, stop and use rollback decision below.
```bash
cd "$WORK/prod"
git fetch origin main; test "$(git rev-parse origin/main)" = "$BASE"
test "$(git rev-parse HEAD)" = "$DEPLOY"
git push origin "$DEPLOY:refs/heads/main"
```
Use normal non-force push only if verified Pages deployment source and branch permissions allow. If PR required, use reviewed PR from same tree and verify resulting runtime bytes; no bypass. Confirm Pages deployment is successful and deployed SHA/tree matches DEPLOY, TLS/domain unchanged, actual assets match manifest. Keep maintenance freeze until smoke and decision.

## F. Smoke and closure
Check anonymous denial, existing admin and match official sign-in, navigation all six pages, own/other review permissions, legacy compatibility, dashboard/statistics counts, PDF preview without apply, CSV/JSON/XLSX content and non-mutating operations. Production write tests require explicitly approved scoped records and cleanup; prefer isolated tests before release and avoid changing historical records. Realtime read subscription health; no artificial Production writes without approval. Check errors/network, correct Supabase project, vendor bytes, no CDN JS, RLS, and actual deployed revision. Review user-visible effects of role migration. Record evidence, then owner authorizes unfreeze and closure. Release tag optional after successful smoke.

## G. Rollback / incident
Before unfreeze, if app deployment fails or smoke fails, keep freeze. Restore prior client via a NEW commit reverting only deployment commit (no force, verify current remote HEAD equals deployed commit, no intervening changes). Coordinate DB rollback with frontend rollback while users remain blocked. Obtain current post-migration manifests, confirm P1/S1/D1 match approved forward output and no new data. Run reviewed rollback with exact post and original hashes:
```bash
psql -X "$PRODUCTION_DB_URL" -v expected_profiles="$P1" -v expected_schema="$S1" -v expected_data="$D1" -v original_profiles="$P0" -v original_schema="$S0" -f "$WORK/sql/rollback.sql" > "$WORK/rollback-result.txt"
psql -X "$PRODUCTION_DB_URL" -f "$WORK/sql/preflight.sql" > "$WORK/rollback-preflight.txt"
# Only if frontend was deployed, main still DEPLOY, and rollback authorized:
git fetch origin main; test "$(git rev-parse origin/main)" = "$DEPLOY"
git switch --detach "$DEPLOY"; git revert --no-edit "$DEPLOY"
git push origin HEAD:refs/heads/main
```
Confirm original roles/schema/data and client tree; verify Pages and legacy smoke. If post-release writes occurred, hashes differ, or rollback rejects: stop; never force rollback or overwrite new data. Escalate to reviewed data-preserving recovery; full restore is last resort with separate authorization and explicit data-loss assessment. Keep backup private.

## Final Go/No-Go
PASS: technical acceptance, RC frozen, initial read-only DB preflight and structural conditions, known baseline. PASS additionally: Pages source/config, workflow inventory (API), logical backup integrity, tested restore preparation and public manifest equivalence, real-copy forward/validate/rollback/repeated forward/validate. PASS additionally: deployed SHA, selective workflow review, local deployment commit, vendor integrity, static and functional smoke, Auth representative recovery, five sequences/extensions, public Realtime publication, encrypted image and independent cloud retrieval. PENDING: enforced maintenance/write freeze design and authorization, branch rules and external writer review, final fresh backup and preflight, explicit deployment GO. Overall NO-GO. No Production changes authorized or performed.

References: https://supabase.com/docs/guides/platform/backups ; https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore ; https://docs.github.com/en/rest/pages/pages .

## Operator rehearsal acceptance — 2026-12-17
Evidence: operator-provided terminal output, not direct access to Mac. RESTORE-01: initial restore had wider default grants; function definitions/owners and view definitions/RLS/options matched, but function and relation ACL differed. Clean restore v2 with preparation above gave empty preflight diff. Original backup files unchanged. All four reviewed SQL blob hashes matched. Forward exit 0, validate exit 0, rollback exit 0, independent baseline diff exit 0, repeated forward exit 0 and repeat validation diff exit 0. Roles 1 admin/3 observer -> 1 admin/3 match_official -> baseline -> migrated; 60 native/130 combined/97 angle unchanged; public data manifest unchanged, schema/profile manifests restored exactly and forward reproduced. Local sandbox migrated and subsequently used for functional sign-in; Auth/Login Log state changed locally. No production DDL/DML or Git writes. This proves the reviewed manifest scope, not full platform recovery; Auth and sequence checks subsequently completed; platform-wide configuration recovery not established. Keep backup and sandbox private; do not expose local restored Auth or allow outbound mail/hooks. No GO yet.

## Final readiness evidence — 2026-12-17
Operator terminal/UI evidence: deployment SHA 47b3c8b6db2c4c1e671ef667ad1706b71c835387; vendor 5/5; static 6/6 (Journal transient initial spinner not reproduced, cause unknown); functional 36/36 across F01–F10, local-only backend and CSP isolation, no historical record edits. Auth counts 4 users/4 identities/4 profiles, no orphan profiles or users without profiles; successful sign-in of admin and one match official. Five sequences ahead of existing IDs; local Login Log advanced during smoke. Five extensions matched Production versions; Realtime public publication table/columns/filter matched. Encrypted AES-256 DMG verified, attached read-only, internal SQL checksums 3/3, independent cloud copy retrieved and SHA-256 matched. This is a tested earlier snapshot, not a final cutover backup; no private paths, credentials or dumps committed. Full cloud service configuration and disaster recovery beyond tested scope not established.

## Cutover gates (in order; supersedes ambiguous timing in D/E)
1. Read-only review current main/Pages, branch rules, all DB/API/Auth/Realtime writers and deployment dependencies. Owner approves maintenance mechanism separately; do not change Production under preparation permission.
2. Establish effective freeze including old browser tabs, direct API and automated writers and login audit writes. Mere notice or hiding UI is insufficient for enforced freeze. Do not invent untested privilege changes: any freeze mechanism that alters reviewed schema/ACL hashes must be separately rehearsed and explicitly approved, with recovery and exact baseline restoration accounted for. If no enforceable compatible freeze, remain NO-GO. Keep operator SQL access and rollback available. Auth smoke during freeze can mutate login audit; plan it after rollback decision or explicitly account for changed data manifest, never blindly reuse rollback D1 after writes.
3. Under confirmed freeze, make new backup in a new private directory; capture before/after manifests, Auth counts and relevant configuration, validate checksum, restore in clean isolated target and verify, encrypt and verify independent copy. Rehearse again if snapshot changed. Recheck actual baseline and frozen deployment SHA. Record fresh P0/S0/D0/MP, not stale rehearsal hashes.
4. Only after all gates PASS and separate explicit deployment GO: follow reviewed forward, validation, selective push and Pages verification. Keep freeze until approved rollback decision and controlled smoke/unfreeze. No force push. No release authorization implied by this documentation.

## RBAC-11G-MF local maintenance rehearsal — 2026-12-18
Operator-reported evidence: local PostgREST pre-request gate in separate ttr_maintenance schema, SECURITY INVOKER, PT503; authenticator role config reload. Public schema/profile/data manifests unchanged on installation and after API tests. 19/19 HTTP/RPC checks (anon/admin/match official five each, service_role four HTTP methods); existing administrator token worked before gate activation and was denied afterwards. Direct operator SQL available. Auth password sign-in remained possible while Data API blocked; public manifest unchanged, but Auth service writes are outside the freeze. Local inventory: no cron.job or net.http_request_queue relations, no user triggers in auth, zero storage buckets/objects; this does not establish production writer inventory. Local CLI 3.7.0 uses config.jsonc; PostgreSQL 17.12. Docker publishes services on all interfaces; offline isolation required for real-data rehearsal; operator used offline-confirmation launch. Combined v2 and v4 operator output reports LOCAL MIGRATION REHEARSAL PASS, including forward, rollback, repeated forward, gate removal, authenticated admin API recovery and local shutdown with volumes preserved. Evidence remains on operator machine; not independently executed by assistant. v2 stopped at stage 08 with service-role recovery HTTP 403 (root cause unresolved); v3 stopped on Python stdin EOF; v4 corrected terminal input and resumed successfully. Do not infer service-role recovery from admin recovery. Full post-maintenance browser smoke remains unverified. No Production or frozen RC12 modifications authorized or performed in this rehearsal. Maintenance gate is a Data API control, not a full Production write freeze. Production remains NO-GO pending writer/Auth control, branch rules/external automation review, final backup/preflight and explicit GO. Consolidate remaining checks into automated batches where possible rather than additional manual micro-steps.

## Final readiness acceptance — 2026-12-18
Owner explicitly confirms no external users or programs with direct write access to Production Supabase. Read-only connector audit: Production main identical to BASE; no maintenance schema or catalog pre-request setting, no Edge Functions, no auth custom triggers, no cron.job or net.http_request_queue relations, zero storage buckets/objects; 4 auth users and identities, 1 admin/3 observers. Fresh preflight schema/profile hashes equal baseline, native/combined/angles 60/130/97; data hash changed before final readiness. Operator subsequently reports FINAL READINESS CHECKS PASS (7/7), sandbox stopped with volumes preserved, no Production writes. Detailed table drift classification, branch rules and browser evidence remain in operator private logs; summary accepted as operator-reported result, not independently inspected. Service-role recovery HTTP 403 cause remains unresolved. Pre-release technical checks complete within reported scope. Production remains NO-GO: separately authorize maintenance controls, ensure Auth consistency and drain outstanding writers, obtain fresh verified backup and manifest under freeze, review actual branch rules and drift evidence before explicit cutover GO. No Production changes or RC12 changes authorized by this record.

## Final maintenance and backup acceptance — 2026-12-18
Owner explicitly granted MAINTENANCE GO only, excluding migration and publication. Operator-reported final resume result: MAINTENANCE & FINAL BACKUP PASS (8/8), state MAINTENANCE_BACKUP_VERIFIED_GATE_ON; gate HTTP 503/PT503 verified; fresh encrypted backup independently retrieved, restored and locally rehearsed; local sandbox stopped, volumes preserved. Production profiles/schema/counts unchanged, final data manifest 2c0d80ccdb65a9a0829495999e48833f; approved deployment 47b3c8b6db2c4c1e671ef667ad1706b71c835387. Auth fingerprints unchanged at sampled checkpoints; full managed Auth freeze not established. Temporary local startup port collision, pooler connectivity and active network interface blockers were resolved sufficiently for successful resume; no automatic Production rollback or cleanup. Production migration, remote tag and Git push not executed per operator report. Original backup and private resume logs retained by operator; no private data or paths committed. Pre-cutover readiness PASS within scoped maintenance model, not authorization for cutover. Keep users out. Before any Production migration, recheck gate, all manifests including Auth against final backup, remote main and pinned scripts/commit; stop on drift. Explicit separate CUTOVER GO required. Service-role recovery HTTP 403 cause remains unresolved; use scoped authenticated recovery checks, do not claim full service-role recovery. No Production modifications performed by this documentation update.


## Final closure — 2026-12-18
Production opening PASS (5/5), post-deployment verification PASS (6/6), Production Smoke Test owner-confirmed PASS (10/10). Independent closure checks confirmed main `47b3c8b6db2c4c1e671ef667ad1706b71c835387`, catalog maintenance hook absent, migrated profile/schema fingerprints unchanged, 1 admin/3 match officials and 60/130/97 observation counts. Overall covered data fingerprint changed after opening; see final report for qualification. RBAC-11G CLOSED, RC12 final Production Release. This supersedes all earlier operational NO-GO records. See [Final Go/No-Go Report](final-go-no-go-report.md).
