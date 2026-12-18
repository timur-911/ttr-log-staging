# RBAC-11G — Final Go/No-Go Report
Date: 2026-12-18 (Asia/Almaty)
Decision: **GO — ACCEPTED / CLOSED**
Release: **RC12 — final Production Release, LIVE**
Owner acceptance: Production Smoke Test PASS (10/10), explicitly confirmed in the release conversation on 2026-12-18. This record closes RBAC-11G; it does not authorize additional Production changes.

## 1. Release identity and scope
- Production repository: [timur-911/ttr-log](https://github.com/timur-911/ttr-log), branch main.
- Live application: https://timur-911.github.io/ttr-log/
- Previous production baseline: `1c236e8e6e04da3d9605e20a0fb8a618a35b662e`.
- Frozen staging RC12: `91b403c985e6e824dbf56f13d04a501cbdae64d3`.
- Approved selective Production deployment: [47b3c8b6db2c4c1e671ef667ad1706b71c835387](https://github.com/timur-911/ttr-log/commit/47b3c8b6db2c4c1e671ef667ad1706b71c835387).
- Reviewed SQL/test commit: `e4da9f194f53e8de872bc27d88de0445c6b82167`; prior technical acceptance `99d12a7a4b4137d79ac292fc580567e2dd98cc3b`.
- Deployment contains 26 selected runtime/vendor files, not staging SQL/test documentation. Infrastructure equivalence (.github, CNAME, .nojekyll, db, tests) passed in operator verification. This preserves the baseline absence of workflow files on main; workflow metadata previously listed the RBAC workflow and generated Pages workflow, not an obligation to copy staging workflows into production.
- RBAC-11F technical acceptance: [CI Run #5](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794076), [Regression Run #14](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794273); earlier runbook records 5/5 preflight, 117 API cases, 12/12 browser integration, 4/4 SEC, 7/7 performance, 210 measurements, 30/30 XLSX, cleanup PASS.

## 2. Acceptance matrix
| Gate | Result | Evidence scope |
|---|---|---|
| RC12 pinned, reviewed SQL and runtime equivalence | PASS | Prior operator evidence and accepted staging record |
| Backup checksums, encrypted archive, independent retrieval | PASS | Operator-verified fresh final backup; no backup bytes stored in Git |
| Clean local restore and forward/validate/rollback/repeated forward | PASS | Operator-reported manifest equivalence and rehearsals |
| Local static and functional smoke | PASS | 6/6 static; 36/36 functional; prior runbook |
| Final readiness | PASS 7/7 | Operator report |
| Maintenance and final backup | PASS 8/8 | Operator report; maintenance gate activated, HTTP 503/PT503 verified |
| Production forward migration and validation | PASS | Operator cutover output and independent read-only exact manifest comparison before opening |
| Pages publication | PASS | Operator verified built deployment SHA, main/root legacy HTTPS configuration and 21 published runtime assets; independent current main inspection |
| Post-deployment verification | PASS 6/6 | Operator report; Auth fingerprint comparison against final backup passed |
| Production opening | PASS 5/5 | Operator report; gate removed, anonymous protection and pre/post manifest equivalence passed |
| Production smoke | PASS 10/10 | Explicit owner confirmation, not an independently executed browser test |
| Current catalog/role/cardinality verification | PASS | Independent read-only database query at closure |

## 3. Production data and security evidence
Before migration: 1 admin, 3 observer, 0 match official. After migration: 1 admin, 0 observer, 3 match official. At the pre-opening checkpoint the complete reviewed manifest matched the fresh-backup rehearsal: migrated profiles/schema expected, data hash unchanged from the final pre-migration state. Production validation and post-opening manifest equivalence passed before authenticated smoke. Current independent read-only inspection reran the exact reviewed preflight (blob `d924203d7d875f49eca5e8b843f7e91e3cc9955e`): migrated profile fingerprint and schema fingerprint remain identical to the approved migration result. Native/combined/angle counts for Chengdu 2026 remain 60/130/97. Current catalog pre-request hook count = 0; inactive gate function remains present intentionally. All four Auth accounts were found confirmed, not banned or deleted in the login incident diagnostic.

The overall covered-data fingerprint now differs from pre-opening after interactive sign-in/smoke; the manifest includes public.login_log, which can change on legitimate login. The precise per-relation post-opening delta has not been independently attributed to Login Log alone. This is distinct from the exact pre-opening and immediate post-opening equality and unchanged schema/profile fingerprints and observation counts. Do not describe the final aggregate data hash as unchanged after user activity. No artificial Production review writes were requested as part of smoke.

## 4. Production smoke test — owner acceptance
P01 Admin login and role; P02 New TTR/Schedule Edit; P03 Journal and historical records; P04 Dashboard/Statistics; P05 Login Log; P06 Match Official login and role; P07 Journal/New TTR; P08 Schedule Edit/Login Log denied; P09 other users' edits denied; P10 logout and protected data hidden. All 10 explicitly accepted by owner. No additional live write/delete tests requested. Earlier isolated tests cover broader functionality, including PDF preview and CSV/JSON/XLSX.

## 5. Recovery and deviations
- Fresh encrypted final backup independently retrieved and restored in isolated local sandbox; preserve the archive, checksum, private logs, local rollback bundle and pre-RC12 rollback tag (operator-reported tag push during cutover: `pre-rc12-20261218-003509-81880`). The older encrypted backup is retained separately. No secret material, raw user records, machine-local paths, passwords or tokens are included here.
- Cutover initially stopped at a double-counted catalog hook check (pg_roles and pg_db_role_setting reflected the same setting); corrected to authoritative catalog count. Later stage 10 Session Pooler connection interruption occurred after migration and publication; independent inspection confirmed exact committed state and repeated read-only post-deployment verification passed. No reapplication or rollback performed.
- Opening first encountered password authentication failure before change; operator retry passed 5/5. Match Official login initially failed during final smoke, then recovered without further Production changes; exact cause not established. Owner subsequently confirmed all 10 smoke checks passed.
- Earlier transient Journal spinner and Session Pooler connectivity issues were not root-caused; local service_role post-maintenance HTTP 403 also remains unexplained. Admin and Match Official are the supported frontend roles; service_role recovery is not inferred from them. Track these as follow-up observations, not as resolved defects.
- Maintenance froze PostgREST Data API, not every managed Auth, Realtime, or other platform path. Owner confirmed no external direct writers and scoped freeze instructions; Auth fingerprints matched at sampled cutover checkpoints. Full platform-wide freeze and disaster recovery were not proven. The inactive ttr_maintenance function/schema is retained for controlled emergency use; hook is OFF. Any cleanup or reactivation requires separate review and authorization.
- The tested rollback is only valid for matching reviewed fingerprints and a coordinated DB/frontend rollback. Once users resume activity, never blindly execute the old rollback or restore a stale backup. Assess changes and obtain explicit recovery authorization.

## 6. Decision and closure
Owner gave separate MAINTENANCE GO, CUTOVER GO and OPEN GO authorizations and subsequently confirmed Production Smoke Test PASS (10/10) and requested final closure. The accepted deployment is running on Production main. **RBAC-11G CLOSED / GO; RC12 designated final Production Release.** No additional Git push/tag, database mutation, configuration or workflow change in Production is part of this documentation closure. The frozen staging RC12 remains unchanged. Earlier NO-GO statements in [release-runbook.md](release-runbook.md) are historical gate decisions, superseded by this final report.
