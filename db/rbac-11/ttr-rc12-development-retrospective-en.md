# TTR Log — Development, Optimization and RC12 Release Retrospective

**Reporting period:** 14–18 December 2026 (Asia/Almaty, UTC+5).  
**Status:** completed development and operational release cycle; RC12 is the approved Production Release.  
**Purpose:** technical record of decisions, results and lessons for the further development of TTR Log. This document does not replace migration, backup or recovery procedures.

## 1. Executive Summary

The original TTR Log consisted of a single HTML page containing the TTR entry form, journal, analytics and supporting operational sections. After these sections were separated into standalone pages, a new challenge emerged: preserve correct authorization and data across navigation, eliminate redundant requests and unnecessary JavaScript loading, and reduce the time required for the interface to become usable without disrupting the TTR business logic.

The work comprised three interconnected cycles:

1. **Architecture and performance:** transition from v0.7.38 to the multi-page v0.8.0, the v0.8.1 hotfix, and ten successive v0.9.0 optimization candidates, RC1–RC10.
2. **Role-based access control and integration validation:** RC11, RBAC, an isolated database, a mock API, real Auth/PostgREST/Realtime and browser testing.
3. **RC12 and Production:** pinning dependency versions, final regression testing, demonstrated database recovery, role migration, publication of selected files, reopening the application and owner acceptance.

The outcome is the operational website at https://timur-911.github.io/ttr-log/. As of 18 December 2026, RBAC-11G is closed, the Production Smoke Test has been accepted 10/10, and a separate final report and runbook have been saved in Staging. Production deployment: [47b3c8b](https://github.com/timur-911/ttr-log/commit/47b3c8b6db2c4c1e671ef667ad1706b71c835387).

## 2. Initial State and Transition to Standalone Pages — 14 December

### 2.1. Rationale for the Architectural Change

By v0.7.38, the analytics component already included thematic Dashboard tables, statistics, geometric Service Toss Angle analysis, DEI, schedule import and export. The single-page design required general initialization of numerous UI components even when the user opened only one operational section. Splitting the interface enabled dedicated URLs and established the foundation for selective loading of code and data.

### 2.2. Implemented Changes

| Date (local) | Production commit | Result |
|---|---|---|
| 14 Dec | [bb3ffec](https://github.com/timur-911/ttr-log/commit/bb3ffec253c1f5e91138523b218d8a4cb4967bd6) | v0.7.38 — last recorded baseline before refactoring |
| 14 Dec | [9e83552](https://github.com/timur-911/ttr-log/commit/9e835521328bbf90f00d23e1462127b66588bc35) | Standalone pages, shared navigation and Auth |
| 14 Dec | [3d47fa4](https://github.com/timur-911/ttr-log/commit/3d47fa4981ab98b5001d0d968423d1c37bb07af9) | Session restoration, editing state, unsaved-form protection and page-scoped data |
| 14 Dec | [437fd67](https://github.com/timur-911/ttr-log/commit/437fd67821e4c2ec6ad2aa7fcd70d0f59e4a1e7d) | v0.8.0 accepted following pre-release audit, hardening and Staging acceptance; backup/pre-v0.8.0 |
| 14 Dec | [1c236e8](https://github.com/timur-911/ttr-log/commit/1c236e8e6e04da3d9605e20a0fb8a618a35b662e) | v0.8.1: seamless authentication and inter-page navigation without a flash of the login form |

Six routes: `index.html` (New TTR / schedule), `journal.html`, `dashboard.html`, `statistics.html`, `export.html`, and `login-log.html`. Shared components remained in app.js and styles.css. Navigation became actual page-to-page navigation; editing from Journal passes the record identifier to the entry page. An isolated Staging preview with synthetic data was created, without requests to Production or the external Report.

### 2.3. A New Class of Problems

When navigating between HTML documents, the browser initializes the application again. Instead of merely switching tabs, it therefore became necessary to manage repeated profile retrieval, sessions, database requests, library parsing, module initialization and the display of a ready workspace. Optimization must not allow users to see a previous user's data or bypass access permissions.

## 3. Sequential Performance Optimization Program — RC1–RC10

All optimization candidates listed below were recorded sequentially in Staging on 14 December. These are intermediate milestones, not ten separate Production releases.

| RC / Staging commit | Change | Purpose |
|---|---|---|
| [RC1 / 368c0bd](https://github.com/timur-911/ttr-log-staging/commit/368c0bd7e7968b162c72ce091f649fe420038a8b) | Shared data cache, initially using synthetic fixtures | Reduce repeated API calls during navigation |
| [RC2 / cc6312c](https://github.com/timur-911/ttr-log-staging/commit/cc6312c7c9b8cfcbcf07301d6da38798101da4ae) | Progressive authenticated shell | Display the verified interface before heavy data and charts finish loading |
| [RC3 / 82ff69c](https://github.com/timur-911/ttr-log-staging/commit/82ff69c4902efd8c15f1942c53319192484d2947) | Non-blocking login audit and permission checks | Remove secondary operations from the critical loading path while retaining mandatory authorization |
| [RC4 / 25d2ecd](https://github.com/timur-911/ttr-log-staging/commit/25d2ecd15a5bedf4686c5dc5133936acc9bfb6ac) | Parallel reference and observation fetching | Reduce sequential network waits |
| [RC5 / 3693452](https://github.com/timur-911/ttr-log-staging/commit/36934524ceb7aab2c5cd13fe515366aa090effa8) | Bounded stale-while-revalidate and freshness indicator | Display eligible read-only data quickly and subsequently refresh it; do not treat cached data as valid indefinitely |
| [RC6 / 0bf7a90](https://github.com/timur-911/ttr-log-staging/commit/0bf7a903a46dbd8c546b7ff37f840c22701c5e56) | Navigation prefetch and lazy loading of libraries | Prepare likely navigation without loading PDF/XLSX unnecessarily |
| [RC7 / 83da47d](https://github.com/timur-911/ttr-log-staging/commit/83da47d50f39947457fab88c2006969236ba1280) | Indexed Journal projection and summaries | Reduce repeated computations when filtering and displaying records |
| [RC8 / 0c584e8](https://github.com/timur-911/ttr-log-staging/commit/0c584e83864b1d49a1a83e89c6321c3a5ec6ce9b) | Local performance diagnostics | Measure individual stages instead of relying on subjective impressions of speed |
| [RC9 / d004ffc](https://github.com/timur-911/ttr-log-staging/commit/d004ffc78fb71464a1a5f7e5cae8d9c09324c2b2) | Deferred bootstrap and Resource Timing | Isolate the cost of application startup, resources and initialization |
| [RC10 / c0f54cb](https://github.com/timur-911/ttr-log-staging/commit/c0f54cb9c5ceded5cf605056da0c99937e002403) | Page-specific bundles and dependency loading recovery | Load only the modules required by the current page and report network or initialization failures correctly |

### 3.1. Final Performance Architecture

As implemented at the exact RC12 Production SHA:

- `data-cache.js` — caches an approved set of reference datasets, schedules, reviews and analytics views. Mandatory scope: environment + competition + user ID + role. Identical concurrent requests are consolidated; generations and invalidation signals are checked, preventing an outdated result from overwriting a more recent one.
- TTL / maximum total age for reads: teams, players and officials — 1 h / 24 h; challenge types and review decisions — 24 h / 7 days; competition entries — 30 min / 6 h; matches — 5 min / 30 min; TTR and analytics observations — 1 min / 5 min. These are cache limits, not guarantees of freshness when the network is unavailable. Stale admission must be explicitly allowed for the relevant read-only paths. User or role changes, sign-out and invalidation must not leave previously protected contexts accessible.
- `resource-loader.js` — allowlisted pages and libraries, separate module loading. Prefetch is limited to same-origin pages following navigation intent (120 ms), accounting for saveData or slow connections, with no arbitrary external URLs. Validation of the expected module API; handling of network, initialization and timeout failures (20 s). Lazy PDF and XLSX loading.
- `dashboard-bundle.js` and `statistics-bundle.js` — isolated analytical bundles with the ordering of dependent components preserved. Entry uses schedule-import.js; Journal, Export and Login Log do not require these analytical bundles for their initial display.
- `performance.js` — records session/profile/audit, navigation.ready, workspace.ready, workspace.paint (approximated through two animation frames), fetch/render, cache/network/stale, library loading and Realtime events. Bounded log (500 events, 40 snapshots), local history and JSON export. The allowlist prevents retention of arbitrary API URLs, query strings or browser extension URLs.
- `app.js` — ties together the verified session, permitted navigation, current page data, refresh and Realtime. UI state is separated from server-controlled data. Optimization does not replace authorization.

### 3.2. Performance Measurement Results

The recovered early diagnostic files `ttr-performance (1).json` (RC9) and `ttr-performance (1)(1).json` (RC10) provide the following individual observations:

| Metric, ms | RC9 | RC10 | Change |
|---|---:|---:|---:|
| workspace.ready | 1,227.2 | 292.0 | −76.2% |
| workspace.paint | 1,448.4 | 398.8 | −72.5% |
| Navigation loadEnd | 1,807.7 | 396.3 | −78.1% |

These are **individual diagnostic observations**, not a statistical estimate of the speed improvement across all pages: exact comparability of routes, conditions, network and samples has not been established. They illustrate the potential benefit of shortening the critical loading path. The reproducible controlled RC10/RC11 A/B test is presented below. No fully comparable numerical series for the original single-page application was recovered; an exact percentage improvement for RC12 relative to v0.7.38 cannot be claimed.

## 4. Role Model and RC11

Alongside performance optimization, formal definition of permissions became important. The early RBAC-01 requirements (38 criteria, T01–T38) are traceable in the [RBAC-08 coverage matrix](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-08-coverage.md). Separate original RBAC-02/03/05 documents were not recovered from the available materials; their titles and dates are not reconstructed through speculation. RBAC-04 is confirmed by the source comment in permissions.js. The following describes verified decisions from these earlier activities, not an invented chronology.

### 4.1. Canonical Roles and Independent Owner Entitlement

| Operation | Admin | Match Official | Observer |
|---|---|---|---|
| Read Journal, schedule, reference data and analytics; export | Yes | Yes | Yes |
| Create TTR records | Yes | Yes | No |
| Edit own TTR records | Yes | Yes | No |
| Edit other users' TTR records | Yes | No | No |
| Delete TTR records | Yes | No | No |
| Edit/import schedules and manage reference data | Yes | No | No |
| Login Log | Only separately verified audit.read entitlement | Same rule | Same rule |

Login Log is not an automatic privilege of every Admin: MIG-ADR-10 (15 December) retained the existing server-side owner check and additionally required valid membership. An owner with no profile is denied; the entitlement is independent of the primary role. At the time of the Production release there was one Admin and three Match Officials. Observer remains a supported read-only role, although no profiles had that role at release.

`permissions.js` (RBAC-04) provides the immutable permission matrix and checks the context, record ownership and route. `role-ui.js` displays role names, actions and navigation; it is not an independent source of authorization. Invalid roles/contexts and missing profiles are denied. PostgreSQL RLS is the authoritative access boundary: hidden buttons, local caches and JavaScript do not replace server-side authorization.

### 4.2. RBAC-06 — Server-Side Migration and Protection

The SQL package saved in [db/rbac-06](https://github.com/timur-911/ttr-log-staging/tree/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06) prepared:

- a change to the profiles role constraint and migration of three existing users from the legacy observer role to match_official;
- review INSERT/UPDATE policies (Match Official — own records, Admin — all records), applicable read/delete rules and the separate ttr_can_write_reviews helper;
- a separate guard ensuring id, created_by and created_at cannot be changed on UPDATE, with the existing ttr_validate retained; the UUID selected on INSERT remains available for duplicate-save protection;
- membership validation for the existing owner RPC (MIG-ADR-10), without rewriting historical Login Log records;
- transactional preflight/forward/validate/rollback procedures with mandatory profile, schema and data fingerprints; fail-closed behavior on schema/ACL discrepancies, with no automatic application to Production.

PostgreSQL 17.12 scenarios: initial [run #1](https://github.com/timur-911/ttr-log/actions/runs/49617309310) — 45/45; expanded — 65/65. The tests covered permissions of different roles, anonymous access, profiles, ownership, field changes, rollback and exact baseline fingerprint equivalence. The initial synthetic PostgreSQL rehearsal did not constitute verification of real Supabase Auth/REST. The final deployment used the reviewed db/rbac-11 package, not the earlier db/rbac-06 copy.

### 4.3. RBAC-07 — Staging RC11

[6a7a92f](https://github.com/timur-911/ttr-log-staging/commit/6a7a92f9776d3e3a589abfab2efc5adb7948b139), 15 December: an independent mock API with five test accounts (two Admins, two Match Officials and one Observer), 32 reviews and a separate local storage namespace. The mock independently denies unauthorized operations rather than simply mirroring the UI Permission Engine. Role transitions, profile removal, account switching and cache clearing were checked. The mock is not a security boundary — browser localStorage is accessible to the tester.

## 5. Automated Validation and RBAC Performance

### 5.1. RBAC-08 and RBAC-09

| Test | Result | Evidence |
|---|---|---|
| RBAC-08 Release CI #3, frontend | 307/307 | [49622204874](https://github.com/timur-911/ttr-log/actions/runs/49622204874) |
| RBAC-08 PostgreSQL | 65/65, forward and exact rollback PASS | Same run |
| RBAC-08 Staging #1 | 406/406, including 99 independent mock assertions | [49622340592](https://github.com/timur-911/ttr-log-staging/actions/runs/49622340592) |
| RBAC-09 Browser run #3 | 29 PASS / 0 FAIL | [49624883027](https://github.com/timur-911/ttr-log-staging/actions/runs/49624883027) |
| RBAC-09 Staging unit #3 | 406/406 | [49624883010](https://github.com/timur-911/ttr-log-staging/actions/runs/49624883010) |

RBAC-08 accounted for 471 unique automated assertions/scenarios, without double-counting shared frontend tests (307 + 65 + 99). This is not the number of unique end-to-end requirements. Browser validation added 29 scenarios at a different level of granularity: anonymous access to six routes, role-based navigation, own/other record editing, creation/deletion, audit, three export formats, PDF preview/apply in a synthetic environment, downgrade/promotion, account switching and direct mock API bypass attempts with persisted-state verification.

Browser run #1 stopped on an unsupported runner; #2 achieved 22/29 due to test setup issues; #3 passed after selecting Ubuntu 24.04, choosing the required match and expanding Notes. These were test-environment corrections, not defects in the Production application. Chromium 141.0.7390.37 was used against the local Staging preview; real RLS and network latency still required validation.

### 5.2. RBAC-10 — Controlled RC10/RC11 A/B Benchmark

[CI run 49626406066](https://github.com/timur-911/ttr-log-staging/actions/runs/49626406066), [report](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-10-performance-results.md); 16 December local time. Identical Chromium and Ubuntu environments; 30 owner visits per version plus 9 Match Official and 8 Observer visits in the documented test.

| Median, ms | RC10 | RC11 | RC11/RC10 change |
|---|---:|---:|---:|
| Navigation | 22.9 | 25.0 | +9.2% |
| Workspace | 30.85 | 32.0 | +3.7% |
| Paint | 47.8 | 53.2 | +11.3% |
| Warm cache hits | 96/96 | 96/96 | Unchanged |

RC11 maxima for the three metrics were 34.8/50.0/68.7 ms. One initial profile request per page; there were no unexpected network requests or uncaught page errors in controlled CI. Absolute differences were small and no blocking regression was found. Export paint increased by 9.8 ms and Entry by 8.1 ms — monitoring observations.

Manual measurements of published Staging (10 route-matched visits):

| Median, ms | RC10 | RC11 | Change | Threshold |
|---|---:|---:|---:|---:|
| Navigation ready | 232.75 | 179.55 | −22.9% | ≤400 |
| Workspace ready | 292.9 | 230.05 | −21.5% | ≤500 |
| Paint | 406.35 | 397.45 | −2.2% | ≤650 |
| Warm data cache | 32/32 | 32/32 | Unchanged | 100% |

Manual results showed considerable variability: individual visits exceeded 1 s to paint. Part of the delay occurred before JavaScript startup (HTML responseEnd), but its exact root cause was not established. The medians passed the accepted thresholds. **The RC9→RC10 and RC10→RC11 percentages must not be added, and artificial CI timings must not be treated as Production network service-level guarantees.**

## 6. RBAC-11A–11F: Real Supabase Integration and RC12

| Stage / date | Validation scope | Result and evidence |
|---|---|---|
| 11A, 17 Dec | Temporary Supabase in GitHub Actions (CLI 2.79.0, Docker, PG17); Auth JWT, PostgREST RLS, Realtime | 4/4 + cleanup, [run #3 50072336041](https://github.com/timur-911/ttr-log-staging/actions/runs/50072336041). The Free plan did not permit a separate permanent cloud project; disposable CI was chosen. Realtime confirmed following explicit JWT, bounded readiness checks and independent control delivery. |
| 11B, 17 Dec | Sanitized application schema without real data; comparison of 13 categories, 557 objects/entries; real synthetic Auth, legacy roles, fixture | [50077492791](https://github.com/timur-911/ttr-log-staging/actions/runs/50077492791), [50079132655](https://github.com/timur-911/ttr-log-staging/actions/runs/50079132655), 13/13, S01–S04 PASS. Four accounts, 8 native / 10 combined / 6 angle observations. Not full equivalence of managed schemas. |
| 11C, 17 Dec | Reviewed SQL on the reconstructed full application schema: forward, exact rollback, repeated forward | M01–M03 PASS, [50080446715](https://github.com/timur-911/ttr-log-staging/actions/runs/50080446715). First attempt stopped before runner due to YAML; shell corrected without changes to SQL. |
| 11D, 17 Dec | Real JWT/PostgREST: CRUD, ownership, immutable identity, denied persisted state, owner entitlement, live role changes, invalid JWT, upsert and audit idempotency | D01–D18, 117/117, [50082342230](https://github.com/timur-911/ttr-log-staging/actions/runs/50082342230). Run #1 stopped on P0001 for no-profile INSERT; the expected specific exception was refined with unchanged-state verification, and own-delete cases were added. RLS/migration unchanged. |
| 11E, 17 Dec | Actual client application, legacy compatibility, Realtime, PDF/export, browser integration | 12/12 E01–E12, 117 API cases, preflight 5/5, [50088986618](https://github.com/timur-911/ttr-log-staging/actions/runs/50088986618). Browser dependency resolution corrected. |
| 11F, 17 Dec | Strict security gates, repeated performance tests, regression and RC12 freeze | preflight 5/5, API 117/117, E12/12, SEC 4/4, PERF 7/7, 210 measurements, XLSX 30/30, cleanup PASS: [CI #5](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794076), [Regression #14](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794273). |

### 6.1. Dependency Security Hardening — RC12

In RC11, the final SEC-03/SEC-04 gates required an exact pinned Supabase JS version and elimination of unverified external executable libraries. Instead of weakening the tests, [RC12 / 91b403c](https://github.com/timur-911/ttr-log-staging/commit/91b403c985e6e824dbf56f13d04a501cbdae64d3) was created with verified local distributions:

| Library | Pinned version | Files |
|---|---|---|
| Supabase JS | 2.89.0 | vendor/supabase.js |
| D3 | 7.9.0 | vendor/d3.min.js |
| SheetJS xlsx | 0.18.5 | vendor/xlsx.full.min.js |
| PDF.js (pdfjs-dist) | 3.11.174 | vendor/pdf.min.js, vendor/pdf.worker.min.js |

Licenses, npm lockfile and vendor/manifest.json with SHA-256 and npm integrity were added. All five files were checked against independently installed distributions and subsequently verified in the local Production commit. SEC-05 verified literal Notes round-trip without DOM injection, and SEC-06 covered CSV neutralization and XLSX string types. This is not a complete audit of all XSS or CVEs; the older PDF.js and SheetJS packages remain candidates for separate upgrades. The existing isEvalSupported:false and export-only scope are mitigation measures, not proof that risks are absent.

### 6.2. Final RC12 Performance Acceptance

Thirty repetitions per scenario; p50/p95/max (nearest-rank), ms, in a local synthetic integration environment. Thresholds from [final-validation.md](https://github.com/timur-911/ttr-log-staging/blob/99d12a7a4b4137d79ac292fc580567e2dd98cc3b/db/rbac-11/final-validation.md).

| Scenario | p50 | p95 | max | Threshold, ms |
|---|---:|---:|---:|---:|
| P01 Cold login (including context setup/close) | 432 | 456 | 527 | 5,000 |
| P02 Warm Export/Journal round trip | 334 | 394 | 411 | 3,000 |
| P03 Authenticated API read | 2 | 3 | 21 | 500 |
| P04 Form preparation, save and persisted-state check | 355 | 408 | 438 | 1,500 |
| P05 Independent API write → observed Journal update | 337 | 399 | 431 | 3,000 |
| P06 XLSX download + re-enable | 141 | 164 | 243 | 5,000 |
| P07 Input → two animation frames | 33 | 50 | 50 | 300 |

All seven scenarios passed. P06: 30 actual downloads, with validation of each workbook (74 rows), and 250 ms pacing outside the measurement. The root cause of previously observed excessively rapid repeated downloads was not conclusively established. The 210 measurements are the total repetitions, not the number of distinct functional requirements. These metrics do not represent an SLA for the actual network.

**Decision:** on 17 December, RBAC-11F was closed, RC12 was frozen at a separate commit, with CI/test commit e4da9f1 and acceptance 99d12a7. Deployment had not yet been authorized; RBAC-11G was required.

## 7. RBAC-11G: Preparing the Actual Release — 17–18 December

### 7.1. Backup & Restore

- Read-only Production inspection: baseline v0.8.1 `1c236e8`, PostgreSQL 17.12, one Admin and three legacy Observers, 60 native / 130 combined / 97 angle observations (Chengdu 2026); four Auth users, no storage buckets/objects.
- GitHub Pages: legacy, main/root, HTTPS enforced, no CNAME. TTR PostgreSQL RBAC Tests and pages-build-deployment were inventoried. The previous main had no .github directory; the RBAC workflow existed on the release branch. Merging the entire development branch indiscriminately was not appropriate.
- The local operator prepared PostgreSQL client 17.12, Docker 29.10.2 and Supabase CLI 3.7.0. Outdated Xcode Command Line Tools and missing CLI tools were addressed. A separately confirmed Session Pooler was used, without sharing passwords in chat.
- Logical backup: roles.sql, schema.sql and data.sql; SHA-256 3/3; unchanged public manifest before and after the dump. The first local restore produced a different schema hash despite matching data/profile hashes. Diagnostics of six functions, 17 relations, ACLs and default privileges revealed broader local grants. A clean restore v2 with verified default-privilege preparation achieved full equivalence of the reviewed manifest. The original dump was not modified.
- Real isolated copy: four Auth users, four identities, four profiles, zero orphan profiles. Forward→validate→rollback→repeated forward→repeated validate all completed successfully; the original profile/schema/data hashes were restored, followed by reproduction of the expected migrated hashes. Five sequences, five extensions and the ttr_reviews Realtime publication (columns/filter) were also checked.
- Local browser testing on an adapted copy with access to the Production API restricted: Admin and Match Official, 6/6 static and 36/36 functional checks according to the consolidated runbook. PDF preview without applying, CSV/JSON/XLSX, Login Log, access to other users' records and sign-out.
- An AES-256 encrypted DMG was created, mounted read-only and its internal checksums matched. Local and independently retrieved cloud copies were verified using SHA-256. No Production changes had been made at this stage. Following a fresh freeze, a new separate final backup was prepared rather than reusing the older one.

### 7.2. Selective Product Assembly

Production commit `47b3c8b6db2c4c1e671ef667ad1706b71c835387` was prepared locally with parent `1c236e8` and exact RC12 runtime bytes (26 changed/added files, 3,679 insertions/64 deletions). The entire 28-commit RC12 branch was not merged: it also contained SQL, tests and documents. Infrastructure integrity and runtime equivalence = 0 (git diff --quiet exit code). All five vendor SHA-256 hashes matched. Two previously known formatting exceptions were accepted — vendor/supabase.js (upstream formatting) and trailing whitespace in dashboard-bundle.js:161 — preserving the unchanged verified bytes.

### 7.3. Maintenance Gate and Release

A separate PostgREST pre-request hook ttr_maintenance.reject_request() returning HTTP 503/PT503 was rehearsed locally; application schema and data remained unchanged during installation. Anonymous, Admin, Match Official and service_role were checked (19/19 HTTP/RPC calls); an existing JWT was blocked and direct operator SQL remained available. Auth sign-in was still possible while the gate was active: the mechanism restricts the Data API, not all managed endpoints. After agreement on the scoped freeze, the owner confirmed the absence of external direct writers. Auth fingerprints were checked at several checkpoints; a full technical Auth freeze was not established.

**Approval gates and results:**

| Gate | Result |
|---|---|
| Final Readiness | 7/7 PASS |
| MAINTENANCE GO (separate permission for gate and backup only) | Gate ON, fresh backup/restore and repeated local rehearsal; 8/8 PASS |
| CUTOVER GO (separate permission for migration and publication) | Forward/validate, rollback tag/bundle, normal push of approved SHA, Pages built, 21 asset byte checks |
| Post-deploy verification | 6/6 PASS, including Auth fingerprint comparison against backup, hook and reviewed manifest |
| OPEN GO (separate permission to reopen) | 5/5 PASS: hook OFF, API available without anonymous data disclosure, post-opening DB manifest matched pre-opening |
| Production Smoke Test | 10/10 PASS, confirmed by owner |

RC12 was finally accepted on 18 December. Roles: one Admin, zero Observers and three Match Officials. The schema and migrated profile fingerprint were confirmed through independent read-only preflight. Control counts of 60/130/97 were preserved. Before authenticated smoke, the full application data fingerprint matched the expected result. Following interactive sign-ins, the overall data hash changed (Login Log is included in the manifest); no independent per-relation attribution solely to Login Log was established. The aggregate hash must not be described as unchanged after reopening.

### 7.4. Incidents and Resolutions

| Incident | Decision / resolution |
|---|---|
| Initial local restore ACL mismatch | Diagnostics and a clean restored target with default-privilege preparation; exact manifest equality |
| Local service_role recovery HTTP 403; additional Python stdin EOF | Separate resume and authenticated Admin recovery; service_role 403 root cause unresolved |
| Port 54321 collision, network interfaces/offline guard, pooler timeout | Stop rather than reset Production; repeat the safe local rehearsal after addressing blockers |
| Maintenance catalog state differs | Corrected double-counting of pg_roles and pg_db_role_setting (the same setting); checked the authoritative catalog |
| Cutover stage 10: Session Pooler connection interruption after push | Verified actual DB and main rather than repeating migration; post-deploy 6/6 PASS |
| Incorrect password during opening | Stopped before change; re-entered password; opening 5/5 PASS |
| Temporary Match Official sign-in failure / earlier Journal spinner | Sign-in/page recovered without further Production changes; cause not established |

For each uncertain outcome, the actual state, manifest and commit were checked rather than relying solely on a script message. Automatic rollback, force push and blind repetition of forward migration were not used.

## 8. Final Architecture and Operational Status

| Component | Production | Staging / testing |
|---|---|---|
| Repository | timur-911/ttr-log, main | timur-911/ttr-log-staging; rc12-security retained as the frozen candidate; main contains documentation and Staging history |
| Frontend | GitHub Pages, static HTML/JS/CSS and local libraries | Synthetic local mock preview; isolated CI browser fixtures |
| Backend | Production Supabase PostgreSQL/Auth/PostgREST/Realtime; RLS | Disposable Supabase through GitHub Actions (no claim that a separate permanent hosted Staging DB exists) |
| Users | Real accounts; admin/match_official/observer model | Synthetic accounts; a separate offline local sandbox with Production data was used for recovery testing |
| Status | RC12 LIVE; maintenance hook OFF | Frozen RC12 unchanged; subsequent development cycle to be separate |

### 8.1. Boundaries of the Achieved Result

- No universal percentage speedup for all networks or devices has been established; laboratory and manual measurements cover different conditions.
- Tests are representative but do not cover every browser, threat model, API operation or sustained load scenario. Local service_role recovery HTTP 403, transient Auth/Journal issues and pooler issues remain observations.
- The tested logical backup/restore covers the application database and the recorded Auth/sequence/ACL checks; full disaster recovery of the entire cloud platform was not demonstrated. A Data API freeze is not a complete technical Auth freeze.
- The inactive maintenance function is retained for separately authorized controlled reactivation. After reopening, the previous rollback must not be executed blindly; new records must be assessed, DB and frontend rollback coordinated, and recovery separately authorized.
- The two older vendor packages, CI checkout deprecation, regular backup arrangements and improvements to release automation are future work. They are not presented as implemented in RC12.

### 8.2. Lessons and Recommendations (Not Yet Implemented)

1. Monitor Production during the first 24–48 h: Auth errors, Journal/Statistics/Dashboard, Realtime and cold/warm opening performance; avoid artificial data changes.
2. Archive the release: this report, Final Go/No-Go Report, Release Runbook, private encrypted backups/checksums, baseline tag/bundle and frozen RC12.
3. After stabilization — conduct a Staging Synchronization Audit; create a new development branch, retain historical RC12 unchanged and verify mock/real integration separation. Do not replace Staging with a full copy of Production.
4. Improve CI/CD: one idempotent release runner, read-only retries for transient connection failures, resume-state verification, one atomic set of manifest checks, limited manual approval gates, reporting and safe recovery. Do not automate unjustified destructive rollback.
5. Establish regular backups and recovery checks, retention policy and removal of the offline real-data sandbox following separate agreement. Address the inactive maintenance function and vendor upgrades separately.
6. Establish a Production latency testing baseline across representative routes, networks and browsers, without mixing CI and network measurements. Refine metric definitions and SLOs.

## 9. Primary Sources and Artifact Index

- [Production history](https://github.com/timur-911/ttr-log/commits/main/) — 9e83552, 3d47fa4, 437fd67, 1c236e8, 47b3c8b.
- [Staging history](https://github.com/timur-911/ttr-log-staging/commits/main/) — RC1–RC10, RBAC-07–11F and RBAC-11G closure.
- [Frozen RC12 tree](https://github.com/timur-911/ttr-log-staging/tree/91b403c985e6e824dbf56f13d04a501cbdae64d3) — earlier RBAC SQL/test docs, permissions/cache modules and vendor manifest/lockfile.
- [RBAC-06 test-results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06/test-results.md), [MIG-ADR-10](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06/MIG-ADR-10.md).
- [RBAC-08 coverage](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-08-coverage.md), [RBAC-09 browser results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-09-browser-results.md), [RBAC-10 performance results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-10-performance-results.md).
- RBAC-11A–D acceptance documents in the frozen candidate tests/: RBAC-11A-feasibility-results.md, RBAC-11B-acceptance.md, RBAC-11C-acceptance.md, RBAC-11D-acceptance.md. [RBAC-11 reviewed SQL](https://github.com/timur-911/ttr-log-staging/tree/e4da9f194f53e8de872bc27d88de0445c6b82167/db/rbac-11/reviewed). [RBAC-11E/F final validation](https://github.com/timur-911/ttr-log-staging/blob/99d12a7a4b4137d79ac292fc580567e2dd98cc3b/db/rbac-11/final-validation.md).
- [Final Go/No-Go Report](final-go-no-go-report.md) — commit 901412a; [Production Release Runbook](release-runbook.md) — commit 6f5b61b. These are the sources of detailed backup/restore/maintenance/cutover evidence and procedures. Earlier NO-GO decisions represent historical stages, not the current decision after closure.
- Private RC9/RC10 diagnostic JSON files and owner terminal/UI evidence: early individual measurements and operational checks. Private originals, backups, user UUIDs, passwords and Auth fingerprints are not included in the public archive.

Scope of the retrospective: compiled from actual commit history, available repository documents and preserved operator messages. It is a reconstruction of the completed cycle, not a transcript of every intermediate command. Separate early RBAC-02/03/05 records and a full single-page timing baseline were not found. No claim is made that all historical tests were independently rerun.

**Outcome:** the architectural cycle is complete — a multi-page application, a faster critical loading path, cache and module isolation, server-side RBAC, automated testing and a reproducible release with verified recovery. RBAC-11G CLOSED, RC12 LIVE, owner acceptance GO (18 December 2026). Documentation does not modify Production or frozen RC12.
