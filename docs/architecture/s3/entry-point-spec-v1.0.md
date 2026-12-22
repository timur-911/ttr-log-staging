# CSDM S3 — Server entry point, upload and retention, design v1.0

**Status:** proposed, 22 December 2026. Section 2: the owner chose option A (a server upload function) on 22 December 2026. Section 5 (retention) carries the owner's decisions of 22 December 2026: the rule, and notification by email over the owner's own SMTP mailbox. Nothing here is deployed.
**Depends on:** S3 engine as built (`db/csdm/s3/01`–`08`), master specification §6 (service interface), §8 (security).

## 0. What this adds

The engine is a set of `csdm.*` functions with no grants. The website cannot call them, and nothing yet puts a document's bytes anywhere. This step adds the three things between the admin's browser and the engine:

1. **A callable surface**: a schema `csdm_api` of thin wrappers, the only thing the browser can execute.
2. **An upload path**: a private bucket and a small server function that stores the bytes and writes the server's own upload record (sha256, size, media type), which `receive_batch` already compares against the envelope (V14).
3. **Retention**: what is kept, for how long, and what removes the rest.

Reading the PDF stays where it is today: in the admin's browser, with pdf.js and the S4 adapters. The envelope remains untrusted input.

## 1. The callable surface: `csdm_api`

- One schema, `csdm_api`, added to the API's exposed schemas at cutover. `public` is not touched; the RC12 manifest stays identical.
- Every function is `SECURITY DEFINER`, owned by `postgres`, `search_path` pinned to `pg_catalog`, `EXECUTE` granted to `authenticated` only and revoked from `PUBLIC`/`anon`. No table, view or sequence in `csdm` is granted to any API role.
- Every function first re-checks `public.ttr_is_admin()` from `auth.uid()` (never from arguments or `user_metadata`), then delegates to the engine function of the same step. The engine re-checks again (`s3_actor`), so a missed check in a wrapper is not a hole.
- Every function returns `jsonb`. Engine exceptions are caught and returned as `{status:'ERROR', code, message}`, with the code taken from the exception's prefix (`V11_STALE_PLAN`, `IDEMPOTENCY_CONFLICT`, …); anything unrecognised is `INTERNAL` with no detail, and the detail goes to `audit_event`.

| Wrapper | Engine | Notes |
|---|---|---|
| `receive(envelope, upload_ids uuid[])` | `receive_batch` | builds the `documents` argument from `csdm.upload` rows the caller's uploads produced; the browser never supplies sha256, size or object key |
| `resolve_batch(batch)` / `queue(batch)` | `resolve_batch` | `queue` is read-only: open issues, proposals |
| `decide(batch, candidate_key, choice, reason)` | `record_resolution` | |
| `classify_column(…)`, `approve_aliases(…)`, `close_adapter_blocker(…)` | same | |
| `plan(batch, base_revision)` | `build_plan` (dispatches reversals) | |
| `approve(plan, digest, acknowledged[])` | `approve_plan` | |
| `commit(plan, digest, idempotency_key)` | `commit_plan` | the browser generates the key once per click and retries with the same key |
| `receipt(competition, idempotency_key)` | — | after a network timeout, before any retry (master §6) |
| `propose_reversal(competition, revision, reason)` | `reverse_revision` | |
| `batch(batch)` / `history(competition, cursor)` | — | read-only, admin-only (master §8: import history is admin-only initially) |
| `source_url(document)` | — | short-lived signed URL for the evidence drill-down, admin-only |

## 2. Upload (owner decision of 22 December 2026: option A)

Postgres cannot read bytes in Storage, so whoever computes the sha256 is the authority for it. The whole provenance chain — evidence → document → digest — rests on that value.

**Option A (chosen): a server function `csdm-upload`.**
1. The browser POSTs the file with `competition_id` and the issuer the admin picked.
2. The function verifies the caller's JWT, calls `ttr_is_admin()` as that user, and refuses otherwise.
3. It refuses anything over 15 MB (today's limit in `schedule-import.js`) or not starting with `%PDF-`, computes sha256 itself, and stores the bytes in the private bucket `csdm-sources` under `<competition_id>/<sha256>.pdf`. The same bytes again reuse the object.
4. It writes `csdm.upload` through `csdm.record_upload(…)`, the one function granted to `service_role`, and returns `{upload_id, sha256, byte_count}`.
5. The browser reads the same file locally, builds the envelope with that sha256, and calls `csdm_api.receive(envelope, [upload_id])`. A mismatch is `V14_SOURCE_CONFLICT`, as today.

**Option B (not chosen): browser only.** The browser computes sha256, writes to the bucket under a Storage policy that lets admins insert, and `csdm_api.receive` builds the upload record from `storage.objects` (size and media type are Storage's; the sha256 is the browser's). No extra deployment step, but the digest is an assertion by the admin's browser that nothing re-checks.

`csdm.upload` (new, RLS on, no grants): `id`, `competition_id`, `actor_id`, `object_key`, `sha256`, `byte_count`, `media_type`, `original_name`, `issuer`, `uploaded_at`, `received_document_id` (set when a batch takes it). An upload can be received only by its own uploader, within 24 hours, and only for its competition.

## 3. Security checks this step must pass (master C20 and §8)

- `anon` and a non-admin `authenticated` user get a refusal from every wrapper, and the function call writes nothing but an audit row.
- A forged `competition_id`, someone else's `upload_id`, or an `upload_id` for another competition is refused.
- Admin rights revoked between plan and commit: `commit` refuses (the engine re-checks at approval and commit).
- No direct `SELECT`/`INSERT` on any `csdm` table through the API, for any role.
- The bucket is private; the only read path is `source_url`, which expires in minutes.
- `public` unchanged (RC12 manifest), `write_mode` still `legacy`: nothing the browser does through `csdm_api` changes what the current site shows.

These are tested through the real HTTP API of the local stack (PostgREST + GoTrue with real JWTs), not only in SQL.

## 3a. Found while building it (sandbox, 22 December 2026)

- Supabase's API connections load `safeupdate`; an `UPDATE` without `WHERE` fails there even on a temp table. Fixed in the engine.
- A function named `resolve` in any schema fires Supabase's pg_graphql event trigger. The wrapper is `resolve_batch`.
- `csdm_api` must exist before the API starts, or the API does not start. At cutover the schema is created first, then added to the exposed schemas.
- The engine refuses to run without the sandbox marker `csdm.s3_isolated=on`. That guard is replaced at cutover by the write-mode gate; until then nothing here can run on production by accident.
- The Edge runtime of the local stack downloads its bootstrap from deno.land, which this sandbox cannot reach. The handler has no imports and is tested under Deno against the real GoTrue, PostgREST and Storage; the deploy step at cutover runs it under the Edge runtime.

## 4. What stays as it is

- The current PDF importer (`schedule-import.js`) keeps writing `public.team_matches` until cutover (S7). The new path is reachable only from the workbench page (next step) and writes only `csdm`.
- Realtime, cache invalidation by revision and the workbench UI belong to the workbench step.

## 5. Retention (owner decisions of 22 December 2026)

**Rule.** A competition's source files are kept until the end of the third calendar day after its end date (`public.competitions.ends_on`), in the competition's own time zone: they go at the start of `ends_on + 4 days`, local. A day before, every admin receives an email.

- **What goes:** the bytes in `csdm-sources` and the `csdm.upload` rows. **What stays:** `source_document` (name, sha256, size, now with `bytes_deleted_at`), every evidence row that cites it, the schedule and its history. The evidence link then answers *"the file was deleted on … under the retention rule"*.
- **The warning is never skipped.** Deletion happens at the later of the due time and the notice plus one day. If the mail server refuses the letter, nothing is recorded, the next run tries again, and the file stays until a day after a letter that did go.
- **Files uploaded after a deletion** (a late correction) start a new cycle: their own letter, then deletion a day later.
- **Mechanism:** `csdm_api.retention_plan / retention_notified / retention_deleted` (service role only) and the server function `server/csdm-retention`, run once a day by the scheduler (at cutover: `pg_cron` calling the function through `pg_net` with the service key). Only the service key can run it.
- **Mail:** the owner's own mailbox over SMTP. Supabase Edge Functions refuse outgoing ports 25 and 587, so submission is on **465 (implicit TLS)**, which Gmail and most hosts support; with Gmail, an app password. Secrets at cutover: `SMTP_HOST`, `SMTP_PORT=465`, `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM`, optional `SITE_URL`. The client (`smtp.ts`) has no dependencies; the letter is plain text in Russian with the date in the competition's zone.
- Quota: at most 10 documents per batch, 15 MB each.
