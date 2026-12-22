-- S3 sandbox tests: §6.1 duty-block time and §1 receive.
-- Run by run-isolated.sh after it has copied the fixture envelopes into the
-- container and set :admin and :official to user ids of the synthetic dataset.
-- Every check raises on failure; the script stops at the first one.
\set ON_ERROR_STOP 1
SET search_path = pg_catalog, public;
SET TIME ZONE 'UTC';

CREATE TEMP TABLE fx(name text PRIMARY KEY, env jsonb NOT NULL, docs jsonb NOT NULL);
\set e `cat /tmp/s3env/numeric-grid.envelope.json`
\set d `cat /tmp/s3env/numeric-grid.documents.json`
INSERT INTO fx VALUES ('numeric-grid', :'e', :'d');
\set e `cat /tmp/s3env/tie-above-time.envelope.json`
\set d `cat /tmp/s3env/tie-above-time.documents.json`
INSERT INTO fx VALUES ('tie-above-time', :'e', :'d');
\set e `cat /tmp/s3env/reserve-shift.envelope.json`
\set d `cat /tmp/s3env/reserve-shift.documents.json`
INSERT INTO fx VALUES ('reserve-shift', :'e', :'d');
\set e `cat /tmp/s3env/row-per-official.envelope.json`
\set d `cat /tmp/s3env/row-per-official.documents.json`
INSERT INTO fx VALUES ('row-per-official', :'e', :'d');
\set e `cat /tmp/s3env/numbered-columns.envelope.json`
\set d `cat /tmp/s3env/numbered-columns.documents.json`
INSERT INTO fx VALUES ('numbered-columns', :'e', :'d');
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid);
INSERT INTO ids VALUES ('admin', :'admin'), ('official', :'official');

-- Fingerprint of every csdm row except the audit trail, to prove refusals write nothing.
CREATE FUNCTION pg_temp.state() RETURNS text LANGUAGE plpgsql AS $$
DECLARE t record; h text := ''; x text;
BEGIN
 FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='csdm' AND tablename<>'audit_event' ORDER BY tablename LOOP
  EXECUTE format('SELECT coalesce(string_agg(to_jsonb(r)::text, E''\n'' ORDER BY to_jsonb(r)::text COLLATE "C"),'''') FROM csdm.%I r', t.tablename) INTO x;
  h := h || t.tablename || ':' || x;
 END LOOP;
 RETURN encode(sha256(convert_to(h,'UTF8')),'hex');
END $$;
CREATE FUNCTION pg_temp.as_user(u uuid) RETURNS void LANGUAGE sql AS $$
 SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub',u,'role','authenticated')::text END, false) $$;
CREATE FUNCTION pg_temp.expect_rejected(env jsonb, docs jsonb, code text, label text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE before text := pg_temp.state(); r jsonb; audits bigint := (SELECT count(*) FROM csdm.audit_event WHERE event_type='S3_BATCH_REJECTED');
BEGIN
 r := csdm.receive_batch(env, docs);
 IF r->>'status' <> 'REJECTED' OR r->>'code' <> code THEN RAISE EXCEPTION 'FAIL %: expected REJECTED %, got %', label, code, r; END IF;
 IF pg_temp.state() <> before THEN RAISE EXCEPTION 'FAIL %: a refusal changed csdm state', label; END IF;
 IF (SELECT count(*) FROM csdm.audit_event WHERE event_type='S3_BATCH_REJECTED') <> audits + 1 THEN RAISE EXCEPTION 'FAIL %: refusal not audited', label; END IF;
 RAISE NOTICE 'PASS R % refused as %', label, code;
END $$;

------------------------------------------------------------------------------
-- §6.1 duty_block time. Each probe runs in a subtransaction and is undone.
DO $$
DECLARE comp text := 'synthetic-cup'; ok boolean;
BEGIN
 BEGIN
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,local_time,timezone,starts_at,status)
  VALUES (comp,'t61-full','reserve_shift','2026-01-01','11:00','Asia/Almaty',timezone('Asia/Almaty','2026-01-01 11:00'::timestamp),'planned');
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,status) VALUES (comp,'t61-dateonly','reserve_shift','2026-01-01','planned');
  RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='undo';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 RAISE NOTICE 'PASS T61a a timed duty block keeps clock, zone and instant; an untimed one keeps the date alone';

 FOR ok IN SELECT unnest(ARRAY[false]) LOOP END LOOP;
 BEGIN
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,local_time,status) VALUES (comp,'t61-nozone','reserve_shift','2026-01-01','11:00','planned');
  RAISE EXCEPTION 'FAIL T61b clock without zone accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T61b the printed clock without a zone and instant is refused'; END;
 BEGIN
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,starts_at,status) VALUES (comp,'t61-instantonly','reserve_shift','2026-01-01','2026-01-01 05:00+00','planned');
  RAISE EXCEPTION 'FAIL T61c instant without clock accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T61c an instant without the printed clock is refused'; END;
 BEGIN
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,local_time,timezone,starts_at,status)
  VALUES (comp,'t61-drift','reserve_shift','2026-01-01','11:00','Asia/Almaty','2026-01-01 11:00+00','planned');
  RAISE EXCEPTION 'FAIL T61d instant disagreeing with the clock accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T61d an instant that disagrees with date, clock and zone is refused'; END;
 BEGIN
  INSERT INTO csdm.duty_block(competition_id,code,duty_kind,local_date,local_time,timezone,starts_at,status)
  VALUES (comp,'t61-zone','reserve_shift','2026-01-01','11:00','Mars/Olympus','2026-01-01 11:00+00','planned');
  RAISE EXCEPTION 'FAIL T61e unknown zone accepted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM NOT LIKE 'V06_INVALID_TIME%' THEN RAISE EXCEPTION 'FAIL T61e wrong error: %', SQLERRM; END IF;
  RAISE NOTICE 'PASS T61e an unknown zone is refused as V06_INVALID_TIME';
 END;
 IF EXISTS (SELECT 1 FROM csdm.duty_block) THEN RAISE EXCEPTION 'FAIL T61 probes left rows behind'; END IF;
END $$;

------------------------------------------------------------------------------
-- Refusals first, on a clean shadow: each writes nothing but its audit event.
SELECT pg_temp.as_user(NULL);
SELECT pg_temp.expect_rejected(env, docs, 'V12_AUTH_DENIED', 'no authenticated actor') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='official'));
SELECT pg_temp.expect_rejected(env, docs, 'V12_AUTH_DENIED', 'match official without schedule.manage') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
SELECT pg_temp.expect_rejected(jsonb_set(env,'{competition_id}','"no-such-cup"'), docs, 'V01_BAD_SCOPE', 'unknown competition') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{declared_scope,entity_kinds}','["duty_block"]'), docs, 'V01_BAD_SCOPE', 'candidate outside declared kinds') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(env - 'declared_scope' || '{"declared_scope":{"entity_kinds":["assignment"]}}', docs, 'V01_BAD_SCOPE', 'scope without dates or all_dates') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{base_revision}','99'), docs, 'V01_BAD_SCOPE', 'base revision ahead of the competition') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{coverage,observed}', to_jsonb((env->'coverage'->>'observed')::int + 1)), docs, 'V03_COVERAGE_MISMATCH', 'a source block nobody accounted for') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(env, jsonb_set(docs,'{0,sha256}', to_jsonb(repeat('0',64))), 'V14_SOURCE_CONFLICT', 'envelope digest differs from stored bytes') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(env, jsonb_set(docs,'{0,issuer}','"someone-else"'), 'V14_SOURCE_CONFLICT', 'issuer contradicts the upload record') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(env || '{"actor_id":"00000000-0000-0000-0000-000000000000"}', docs, 'CONTRACT_VIOLATION', 'an envelope that claims an actor') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{schema_version}','"2.0"'), docs, 'V02_UNKNOWN_FORMAT', 'unknown schema major') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{candidates,0,evidence,identity,0,sheet}','"Sheet1"'), docs, 'CONTRACT_VIOLATION', 'a locator of two shapes at once') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{candidates,0,evidence,identity,0,document}','"doc9"'), docs, 'CONTRACT_VIOLATION', 'a locator naming an undeclared source') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{candidates,1,candidate_id}', env->'candidates'->0->'candidate_id'), docs, 'V04_ID_AMBIGUOUS', 'duplicate candidate id') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(jsonb_set(env,'{candidates,0,fields,officials}','{"op":"ASSERT","value":null}'), docs, 'CONTRACT_VIOLATION', 'an ASSERT of nothing') FROM fx WHERE name='numeric-grid';
SELECT pg_temp.expect_rejected(env #- '{candidates,0,evidence,officials}', docs, 'CONTRACT_VIOLATION', 'a field without evidence') FROM fx WHERE name='numeric-grid';

DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM csdm.import_batch WHERE origin<>'migration') OR EXISTS (SELECT 1 FROM csdm.source_document)
 THEN RAISE EXCEPTION 'FAIL refusals left a batch or document behind'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.audit_event WHERE event_type='S3_BATCH_REJECTED' AND detail->>'code'='V12_AUTH_DENIED' AND actor_id IS DISTINCT FROM NULL
            AND actor_id <> (SELECT v FROM ids WHERE k='official'))
 THEN RAISE EXCEPTION 'FAIL refusal audited under the wrong actor'; END IF;
 RAISE NOTICE 'PASS R refusals leave only their audit events';
END $$;

------------------------------------------------------------------------------
-- Receipt. Acceptance 1: every candidate appears as a candidate row with its
-- assertion unaltered.
CREATE TEMP TABLE got(name text PRIMARY KEY, r jsonb);
INSERT INTO got SELECT name, csdm.receive_batch(env, docs) FROM fx;
DO $$
DECLARE g record; b uuid;
BEGIN
 FOR g IN SELECT got.name, got.r, fx.env, fx.docs FROM got JOIN fx USING (name) ORDER BY name LOOP
  IF g.r->>'status' <> 'NORMALIZED' OR (g.r->>'reused')::boolean THEN RAISE EXCEPTION 'FAIL receive %: %', g.name, g.r; END IF;
  b := (g.r->>'batch_id')::uuid;
  IF b::text = g.env->>'batch_id' THEN RAISE EXCEPTION 'FAIL % batch id taken from the envelope', g.name; END IF;
  IF (SELECT count(*) FROM csdm.candidate WHERE batch_id=b) <> jsonb_array_length(g.env->'candidates') THEN RAISE EXCEPTION 'FAIL % candidate count', g.name; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(g.env->'candidates') x
    FULL JOIN (SELECT * FROM csdm.candidate WHERE batch_id=b) c ON c.candidate_key = x->>'candidate_id'
    WHERE c.assertion IS DISTINCT FROM x OR c.entity_kind IS DISTINCT FROM x->>'entity_kind')
  THEN RAISE EXCEPTION 'FAIL % a candidate was altered on receipt', g.name; END IF;
  IF NOT EXISTS (SELECT 1 FROM csdm.import_batch WHERE id=b AND status='NORMALIZED' AND origin='document'
     AND actor_id=(SELECT v FROM ids WHERE k='admin') AND scope=g.env->'declared_scope' AND coverage_mode=g.env->>'coverage_mode'
     AND adapter_id=g.env->'adapter'->>'id' AND adapter_version=g.env->'adapter'->>'version' AND base_revision=(g.env->>'base_revision')::bigint)
  THEN RAISE EXCEPTION 'FAIL % batch row', g.name; END IF;
  IF NOT EXISTS (SELECT 1 FROM csdm.batch_document bd JOIN csdm.source_document sd ON sd.id=bd.document_id
     WHERE bd.batch_id=b AND sd.sha256=g.docs->0->>'sha256' AND sd.byte_count=(g.docs->0->>'byte_count')::bigint
       AND sd.issuer='synthetic-referee' AND bd.source_type=g.env->'source_documents'->0->>'source_type'
       AND bd.local_id=g.env->'source_documents'->0->>'local_id')
  THEN RAISE EXCEPTION 'FAIL % source document', g.name; END IF;
  IF (SELECT array_agg(detail->>'to' ORDER BY id) FROM csdm.audit_event WHERE batch_id=b AND event_type='S3_BATCH_STATUS') <> ARRAY['RECEIVED','NORMALIZED']
  THEN RAISE EXCEPTION 'FAIL % status changes not audited', g.name; END IF;
  RAISE NOTICE 'PASS A1 % received: % candidates unaltered, batch NORMALIZED, actor from context', g.name, jsonb_array_length(g.env->'candidates');
 END LOOP;
END $$;

-- §5 severities: the corpus codes arrive with the severity the spec assigns.
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM csdm.import_issue i JOIN got ON (got.r->>'batch_id')::uuid=i.batch_id
   WHERE got.name='row-per-official' AND i.code='RESOURCE_DOUBLE_BOOKED' AND i.severity='blocker' AND (i.detail->>'severity_mapped')::boolean)
 THEN RAISE EXCEPTION 'FAIL RESOURCE_DOUBLE_BOOKED is not a blocker'; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.import_issue i JOIN got ON (got.r->>'batch_id')::uuid=i.batch_id
   WHERE got.name='numbered-columns' AND i.code='DUTY_COLUMN_NOT_CLASSIFIED' AND i.severity='blocker')
 THEN RAISE EXCEPTION 'FAIL DUTY_COLUMN_NOT_CLASSIFIED is not a blocker'; END IF;
 IF csdm.adapter_issue_severity('NO_HEADER_ROW')<>'info' OR csdm.adapter_issue_severity('UNREADABLE_CELL')<>'warning'
 OR csdm.adapter_issue_severity('SOMETHING_NEW') IS NOT NULL THEN RAISE EXCEPTION 'FAIL severity table'; END IF;
 RAISE NOTICE 'PASS S5 adapter issues carry the severities of S3 section 5';
END $$;
-- An adapter code nobody has classified is not quietly downgraded.
DO $$
DECLARE r jsonb;
BEGIN
 SELECT csdm.receive_batch(jsonb_set(env || '{"issues":[{"code":"BRAND_NEW_CODE","message":"x"}]}', '{declared_scope,dates}', '["2026-01-02"]'), docs) INTO r FROM fx WHERE name='tie-above-time';
 IF r->>'status'<>'NORMALIZED' OR (r->'issues'->>'unmapped')::int<>1 OR (r->'issues'->>'blocker')::int<>1 THEN RAISE EXCEPTION 'FAIL unmapped code: %', r; END IF;
 IF NOT (r->'documents'->0->>'reused')::boolean THEN RAISE EXCEPTION 'FAIL same bytes stored twice'; END IF;
 RAISE NOTICE 'PASS S5 an unmapped adapter code arrives as a blocker, marked unmapped; the same bytes reuse the stored document';
END $$;

-- The same reading of the same document under the same scope, still open, is
-- the same draft — even though the adapter minted a new batch_id for it.
DO $$
DECLARE again jsonb; before bigint := (SELECT count(*) FROM csdm.import_batch);
BEGIN
 SELECT csdm.receive_batch(jsonb_set(env,'{batch_id}', to_jsonb(gen_random_uuid()::text)), docs) INTO again FROM fx WHERE name='numeric-grid';
 IF NOT (again->>'reused')::boolean OR again->>'batch_id' <> (SELECT got.r->>'batch_id' FROM got WHERE name='numeric-grid')
 OR (SELECT count(*) FROM csdm.import_batch) <> before THEN RAISE EXCEPTION 'FAIL duplicate draft: %', again; END IF;
 RAISE NOTICE 'PASS I re-receiving the same envelope returns the open draft, no duplicate batch';
END $$;

-- Receipt writes nothing canonical and moves no revision.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM csdm.competition_state WHERE revision_no<>1 OR write_mode<>'legacy')
 OR EXISTS (SELECT 1 FROM csdm.duty_block) OR EXISTS (SELECT 1 FROM csdm.resolution) OR EXISTS (SELECT 1 FROM csdm.import_plan)
 OR (SELECT count(*) FROM csdm.revision) <> (SELECT count(*) FROM csdm.competition_state)
 OR (SELECT count(*) FROM csdm.assignment) <> (SELECT count(umpire_id)+count(assistant_umpire_id) FROM public.team_matches)
 THEN RAISE EXCEPTION 'FAIL receipt touched canonical state'; END IF;
 RAISE NOTICE 'PASS N receipt writes no canonical row, no plan, no revision';
END $$;

-- No browser or service role can reach the engine.
DO $$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_function_privilege(r, 'csdm.receive_batch(jsonb,jsonb)', 'EXECUTE') OR has_schema_privilege(r, 'csdm', 'USAGE')
  THEN RAISE EXCEPTION 'FAIL % can reach receive_batch', r; END IF;
 END LOOP;
 RAISE NOTICE 'PASS G no grant to anon, authenticated or service_role';
END $$;

-- Outside the sandbox marker, the engine runs only when its switch is on.
DO $$ BEGIN
 IF (SELECT enabled FROM csdm.engine_gate) THEN RAISE EXCEPTION 'FAIL the engine was installed switched on'; END IF;
 PERFORM set_config('csdm.s3_isolated','off',true);
 BEGIN
  PERFORM csdm.receive_batch('{}','[]');
  RAISE EXCEPTION 'FAIL ran while switched off';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'ENGINE_DISABLED:%' THEN RAISE; END IF;
 END;
 PERFORM set_config('csdm.s3_isolated','on',true);
 RAISE NOTICE 'PASS X installed switched off: without the switch (or the sandbox marker) the engine refuses to run';
END $$;
SELECT 'S3 RECEIVE TESTS PASS';
