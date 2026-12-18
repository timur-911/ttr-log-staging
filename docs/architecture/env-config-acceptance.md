# Environment configuration unification — acceptance record

**Branch:** `refactor/env-config`, commit `85fb53eb158827f838effb67cc19c734ce134618`, cut from staging `main` `3f659fd`.
**Date:** 18 December 2026 (Asia/Almaty).
**Closes:** findings S-01 and S-02 of the Staging Synchronization Audit v1.0.
**Scope:** Staging only. `timur-911/ttr-log`, its `main` branch, the deployed site and the Production database are untouched; the mirrored Production variant was generated but not committed anywhere.

## Problem

Staging resolved three of the four runtime libraries from public CDNs — d3 and SheetJS from jsdelivr, PDF.js and its worker from cdnjs — while Production shipped pinned local copies verified by SHA-256. The environment in which changes were rehearsed therefore never exercised the dependency path that Production actually serves, and a PDF.js or SheetJS upgrade was exactly the kind of change that gap would hide.

The underlying cause was broader: the runtime existed as two maintained copies differing only by environment configuration, so every change had to be applied twice and the second application was unverified.

## Change

Nineteen environment-dependent points across seven files were reduced to a single file, `env-config.js`, which declares the environment name, the storage key prefix, the diagnostics version tag, the connected-status text, the database client factory, the paths of the five pinned libraries, the angle snapshot script, and the Report refresh settings.

As a result these six files are now byte-identical in both environments, confirmed with `cmp`:

`app.js`, `performance.js`, `resource-loader.js`, `schedule-import.js`, `statistics-bundle.js`, `styles.css`

Supporting changes:

- `vendor/` was brought into Staging; all five libraries verified against `vendor/manifest.json`, five of five matching. No CDN reference remains in code or markup — the last one was a `<link rel="preload">` to jsdelivr in `statistics.html`, which a line-by-line diff did not surface.
- The angle Report snapshot was lifted out of `statistics-bundle.js` into a separately loaded script named by the configuration, so the bundle no longer embeds environment-specific data.
- Report refresh is now governed by configuration — URL, gid and an enabled flag — instead of Staging throwing an exception mid-function.
- Cache-busting labels were unified at `0.9.0-rc12-env1`. Two defects not listed in the audit were corrected along the way: `styles.css` had changed without its label being bumped, and the bundle preload disagreed with the loader's URL, causing a second request.

Deliberately still per-environment, because it is data or substitution rather than behaviour: `vendor/supabase.js` and `angle-report-snapshot.js` against `mock-db.js` and `mock-angle-snapshot.js`, one `<script>` line per page, and the Staging banner.

## Evidence

| Check | Result | Source |
|---|---|---|
| Shared runtime files identical across environments | 6 of 6 | `cmp`, local |
| Pinned libraries against vendor manifest | 5 of 5 | SHA-256, local |
| CDN references in code and markup | 0 | tree-wide grep |
| Staging authorization suite | 406 assertions (177 permission, 88 role UI, 24 lifecycle, 18 cache, 99 independent mock) | CI run 50297271445 |
| Browser RBAC regression | 29 PASS / 0 FAIL | CI run 50297278618 |
| Six pages in a real browser | load, sign-in, navigation, statistics render, lazy XLSX, no console errors, zero external requests | local preview, 18 Dec |

Scenario B10 exercised CSV, JSON and XLSX downloads and B12 an actual PDF preview and apply, so the vendored SheetJS and PDF.js — including the worker — were driven through real flows rather than merely loaded.

## Boundaries

The bootstrap path was not restructured, so one `<script>` line per page still names the environment's client library; removing it would move the client load off the critical path that ten optimization candidates tuned, and that deserves its own cycle with fresh measurement. No performance comparison was run for this change: the local figures in this record are functional checks, not timings.

Dead CDN route interceptions remain in `tests/performance-ab.test.js` and `tests/browser-rbac.test.js`; they map CDN URLs to local packages so CI can run offline, and the application no longer requests those URLs. They were left alone rather than edited without being able to run them locally.

Mirroring this change into Production is a separate decision. RC12 went live on 18 December and the retrospective asks for 24–48 hours of observation without artificial changes.
