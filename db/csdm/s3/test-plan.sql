-- S3 sandbox tests: Plan. Runs in the same session after test-receive.sql and
-- test-resolve.sql and uses their fixture tables and batches.
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
CREATE TEMP TABLE canon_before_plan AS SELECT
 (SELECT count(*) FROM csdm.assignment) a, (SELECT count(*) FROM csdm.duty_block) d, (SELECT count(*) FROM csdm.resource) r,
 (SELECT count(*) FROM csdm.revision) rv, (SELECT sum(revision_no) FROM csdm.competition_state) rn;
CREATE FUNCTION pg_temp.receive(n text, patch jsonb) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
 SELECT csdm.receive_batch(env || patch, docs) INTO r FROM fx WHERE name = n;
 IF r->>'status' <> 'NORMALIZED' THEN RAISE EXCEPTION 'FAIL receive % %: %', n, patch, r; END IF;
 RETURN (r->>'batch_id')::uuid;
END $$;

-- A plan is built against the current revision only.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm.build_plan(pg_temp.batch('tie-above-time'), 0);
 IF r->>'code' <> 'V11_STALE_PLAN' OR EXISTS (SELECT 1 FROM csdm.import_plan) THEN RAISE EXCEPTION 'FAIL stale base accepted: %', r; END IF;
 RAISE NOTICE 'PASS P0 a plan against a revision that is not current is refused as V11_STALE_PLAN';
END $$;

-- The sandbox has three officials, so two crews of three at one time is
-- necessarily one person in two places (V08). That is the plan doing its job.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm.build_plan(pg_temp.batch('tie-above-time'), 1);
 IF r->>'status' <> 'WAITING_RESOLUTION' OR (r->'blockers'->>'V08_DUTY_CONFLICT')::int < 1 THEN RAISE EXCEPTION 'FAIL expected V08: %', r; END IF;
 RAISE NOTICE 'PASS V08 three officials cannot staff two crews of three at the same time';
END $$;

-- The plan for one crew: the existing table reused.
DO $$
DECLARE b uuid := pg_temp.batch('tie-above-time'); r jsonb; p record;
BEGIN
 PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'Table 2 crew is published separately');
 r := csdm.build_plan(b, 1);
 IF r->>'status' <> 'PREVIEW_READY' THEN RAISE EXCEPTION 'FAIL plan: %', r; END IF;
 SELECT * INTO p FROM csdm.import_plan WHERE id = (r->>'plan_id')::uuid;
 IF p.digest <> csdm.plan_digest(p.plan_payload) OR p.base_revision <> 1 OR p.expires_at <= now() THEN RAISE EXCEPTION 'FAIL plan row'; END IF;
 IF (r->'counts'->>'duty_blocks_created')::int <> 1 OR (r->'counts'->>'assignments_created')::int <> 3 OR (r->'counts'->>'resources_created')::int <> 0
 THEN RAISE EXCEPTION 'FAIL counts: %', r->'counts'; END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(p.plan_payload->'resources') x WHERE x->>'op' <> 'none' OR x->>'id' IS NULL)
 THEN RAISE EXCEPTION 'FAIL the legacy tables were not reused'; END IF;
 IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p.plan_payload->'duty_blocks') x WHERE x->>'code' = 'duty:2026-01-01:10:00:table-1'
    AND x->'after'->>'duty_kind' = 'table_crew' AND x->'after'->>'local_time' = '10:00:00' AND x->'after'->>'timezone' = 'UTC'
    AND x->'after'->>'starts_at' = '2026-01-01T10:00:00Z' AND x->'evidence'->>'local_time_source' = 'block')
 THEN RAISE EXCEPTION 'FAIL duty block: %', p.plan_payload->'duty_blocks'; END IF;
 IF (SELECT array_agg((x->>'role_code')||(x->>'role_slot') ORDER BY x->>'role_code') FROM jsonb_array_elements(p.plan_payload->'assignments') x
     WHERE x->>'duty_code' = 'duty:2026-01-01:10:00:table-1') <> ARRAY['AU1','RESERVE1','U1']
 THEN RAISE EXCEPTION 'FAIL crew roles'; END IF;
 IF (SELECT status FROM csdm.import_batch WHERE id = b) <> 'PREVIEW_READY' THEN RAISE EXCEPTION 'FAIL status'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V08_DUTY_CONFLICT') THEN RAISE EXCEPTION 'FAIL V08 left open'; END IF;
 RAISE NOTICE 'PASS P1 plan: 1 duty block on the existing table, 3 assignments U/AU/RESERVE, printed clock and zone, time source kept as evidence; the V08 closed';
END $$;

-- Acceptance 3: the digest is stable across rebuilds and changes when any input changes.
DO $$
DECLARE b uuid := pg_temp.batch('tie-above-time'); r1 jsonb; r2 jsonb; r3 jsonb; r4 jsonb;
BEGIN
 r1 := csdm.build_plan(b, 1);
 r2 := csdm.build_plan(b, 1);
 IF r1->>'digest' <> r2->>'digest' OR r1->>'plan_id' <> r2->>'plan_id' THEN RAISE EXCEPTION 'FAIL rebuild changed the plan'; END IF;
 UPDATE csdm.competition_state SET permission_epoch = permission_epoch + 1 WHERE competition_id = 'synthetic-cup';
 r3 := csdm.build_plan(b, 1);
 IF r3->>'digest' = r1->>'digest' THEN RAISE EXCEPTION 'FAIL a changed permission epoch kept the digest'; END IF;
 UPDATE csdm.competition_state SET permission_epoch = permission_epoch - 1 WHERE competition_id = 'synthetic-cup';
 r4 := csdm.build_plan(b, 1);
 IF r4->>'digest' <> r1->>'digest' OR r4->>'plan_id' = r3->>'plan_id' THEN RAISE EXCEPTION 'FAIL the same inputs again gave another digest'; END IF;
 RAISE NOTICE 'PASS A3 digest stable across rebuilds, different when an input changes, the same digest again when it changes back';
END $$;
-- …and when a person's decision changes what goes in.
DO $$
DECLARE b uuid := pg_temp.receive('tie-above-time', '{"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-12"]}}'); r1 jsonb; r2 jsonb;
BEGIN
 PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'Table 2 crew is published separately');
 r1 := csdm.build_plan(b, 1);
 PERFORM csdm.record_resolution(b, 'a1', '{"action":"exclude"}', 'Table 1 crew too');
 r2 := csdm.build_plan(b, 1);
 IF r1->>'status' <> 'PREVIEW_READY' OR r2->>'status' <> 'PREVIEW_READY' OR r2->>'digest' = r1->>'digest'
 OR (r2->'counts'->>'duty_blocks_created')::int <> 0 OR NOT (r2->>'no_change')::boolean THEN RAISE EXCEPTION 'FAIL exclusion: % %', r1, r2; END IF;
 RAISE NOTICE 'PASS A3 an exclusion changes the plan and its digest; a plan with nothing left says no_change';
END $$;

-- A batch still waiting on people is not planned.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm.build_plan(pg_temp.batch('reserve-shift'), 1);
 IF r->>'status' <> 'WAITING_RESOLUTION' OR EXISTS (SELECT 1 FROM csdm.import_plan WHERE batch_id = pg_temp.batch('reserve-shift'))
 THEN RAISE EXCEPTION 'FAIL planned with open references: %', r; END IF;
 PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"11","official_id":1,"reason":"hall reserve list"},{"raw_key":"33","official_id":2,"reason":"hall reserve list"}]');
 PERFORM csdm.record_resolution(pg_temp.batch('reserve-shift'), k, '{"action":"exclude"}', 'only the hall reserve is imported from this sheet') FROM unnest(ARRAY['a1','a2']) k;
 r := csdm.build_plan(pg_temp.batch('reserve-shift'), 1);
 IF r->>'status' <> 'PREVIEW_READY' OR (r->'counts'->>'resources_created')::int <> 1 THEN RAISE EXCEPTION 'FAIL reserve-shift plan: %', r; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.import_plan p, jsonb_array_elements(p.plan_payload->'resources') x
   WHERE p.id = (r->>'plan_id')::uuid AND x->>'code' = 'duty-reserve_shift-hall-1' AND x->>'kind' = 'reserve_area' AND x->>'op' = 'create')
 THEN RAISE EXCEPTION 'FAIL reserve area resource'; END IF;
 RAISE NOTICE 'PASS P2 open references hold the plan back; once approved, the hall reserve becomes a new reserve_area resource on the placeholder venue';
END $$;

-- V07: two crews for one table at one time, caught by the plan even when the adapter did not say so.
DO $$
DECLARE b uuid; r jsonb;
BEGIN
 SELECT pg_temp.receive('tie-above-time', jsonb_build_object('declared_scope','{"entity_kinds":["assignment"],"dates":["2026-01-11"]}'::jsonb,
   'candidates', jsonb_set(jsonb_set(env->'candidates','{1,identity,resource_number}','"1"'),'{1,identity,resource_label}','"Table 1"'))) INTO b FROM fx WHERE name='tie-above-time';
 r := csdm.build_plan(b, 1);
 IF r->>'status' <> 'WAITING_RESOLUTION' OR (r->'blockers'->>'V07_SLOT_CONFLICT')::int <> 1 THEN RAISE EXCEPTION 'FAIL V07: %', r; END IF;
 RAISE NOTICE 'PASS V07 two crews on one table at one time block the plan';
END $$;

-- V08: one official in two places at once.
DO $$
DECLARE b uuid; r jsonb;
BEGIN
 SELECT pg_temp.receive('tie-above-time', jsonb_build_object('declared_scope','{"entity_kinds":["assignment"],"dates":["2026-01-09"]}'::jsonb,
   'candidates', jsonb_set(env->'candidates','{1,fields,officials,value,0,reference}','"28"'))) INTO b FROM fx WHERE name='tie-above-time';
 r := csdm.build_plan(b, 1);
 IF r->>'status' <> 'WAITING_RESOLUTION' OR NOT EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL
    AND code = 'V08_DUTY_CONFLICT' AND detail->>'official_id' = '1') THEN RAISE EXCEPTION 'FAIL V08 for official 1: %', r; END IF;
 -- excluding one of the two cells removes the conflict on rebuild, and the issue closes
 PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'misprint: 28 is on Table 1');
 r := csdm.build_plan(b, 1);
 IF r->>'status' <> 'PREVIEW_READY' OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V08_DUTY_CONFLICT')
 THEN RAISE EXCEPTION 'FAIL V08 did not clear: %', r; END IF;
 RAISE NOTICE 'PASS V08 one official in two places blocks the plan; excluding the misprint clears it on rebuild';
END $$;

-- §4 and acceptance 8 (first half): under SNAPSHOT, duties another document
-- asserted are named with their source. The earlier commit is simulated here
-- with the exact rows a commit writes, inside a subtransaction that is undone.
DO $$
DECLARE prior uuid := pg_temp.batch('reserve-shift'); res uuid; d uuid; b uuid; r jsonb; w record; asg uuid;
BEGIN
 BEGIN
  UPDATE csdm.competition_state SET revision_no = 2 WHERE competition_id = 'synthetic-cup';
  INSERT INTO csdm.revision(competition_id, revision_no, parent_revision_no, batch_id, reason) VALUES ('synthetic-cup', 2, 1, prior, 'simulated earlier commit');
  SELECT id INTO res FROM csdm.resource WHERE competition_id = 'synthetic-cup' AND table_number = 2;
  INSERT INTO csdm.duty_block(competition_id, code, duty_kind, local_date, local_time, timezone, starts_at, resource_id, status)
  SELECT 'synthetic-cup', x, 'table_crew', '2026-01-01', t, 'UTC', timezone('UTC', '2026-01-01'::date + t), res, 'planned'
  FROM (VALUES ('duty:2026-01-01:12:00:table-2', '12:00'::time), ('duty:2026-01-01:13:00:table-2', '13:00'::time)) v(x, t);
  INSERT INTO csdm.entity_key SELECT 'synthetic-cup', 'duty_block', id FROM csdm.duty_block WHERE code LIKE 'duty:2026-01-01:1_:00:table-2';
  INSERT INTO csdm.entity_delta(competition_id, revision_no, entity_kind, entity_id, operation, after_state)
  SELECT 'synthetic-cup', 2, 'duty_block', id, 'create', jsonb_build_object('code', code) FROM csdm.duty_block WHERE code LIKE 'duty:2026-01-01:1_:00:table-2';
  INSERT INTO csdm.assignment(competition_id, official_id, role_code, target_duty_id, status)
  SELECT 'synthetic-cup', 3, 'U', id, 'planned' FROM csdm.duty_block WHERE code = 'duty:2026-01-01:12:00:table-2';

  b := pg_temp.receive('tie-above-time', '{"coverage_mode":"SNAPSHOT","base_revision":2,"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-01"]}}');
  PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'one crew per test');
  r := csdm.build_plan(b, 2);
  IF r->>'status' <> 'PREVIEW_READY' OR (r->'counts'->>'duty_blocks_cancelled')::int <> 2 OR (r->'counts'->>'assignments_cancelled')::int <> 1
  THEN RAISE EXCEPTION 'FAIL snapshot plan: %', r; END IF;
  SELECT * INTO w FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V16_EXPLICIT_CANCELLATION';
  IF w.severity <> 'warning' OR (w.detail->>'count')::int <> 2 OR w.detail->'scope'->'dates' <> '["2026-01-01"]'
  OR w.detail->>'message' NOT LIKE '2 duties on 2026-01-01 would be cancelled; they were asserted by "reserve-shift.pdf", received on 20__-__-__'
  THEN RAISE EXCEPTION 'FAIL warning: %', to_jsonb(w); END IF;
  IF NOT EXISTS (SELECT 1 FROM csdm.import_plan p, jsonb_array_elements(p.plan_payload->'warnings') x WHERE p.id = (r->>'plan_id')::uuid AND (x->>'id')::uuid = w.id)
  THEN RAISE EXCEPTION 'FAIL the warning is not in the plan for acknowledgement'; END IF;
  RAISE NOTICE 'PASS A8a SNAPSHOT names what it would cancel: "%"', w.detail->>'message';
  -- the same document under PATCH proposes no cancellation at all
  b := pg_temp.receive('tie-above-time', '{"base_revision":2,"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-01"]}}');
  PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'one crew per test');
  r := csdm.build_plan(b, 2);
  IF (r->'counts'->>'duty_blocks_cancelled')::int <> 0 OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND code = 'V16_EXPLICIT_CANCELLATION')
  THEN RAISE EXCEPTION 'FAIL PATCH proposed a cancellation: %', r; END IF;
  RAISE NOTICE 'PASS A8b the same document under PATCH cancels nothing';
  RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'undo the simulated commit';
 EXCEPTION WHEN no_data_found THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM csdm.duty_block) OR (SELECT revision_no FROM csdm.competition_state WHERE competition_id='synthetic-cup') <> 1
 THEN RAISE EXCEPTION 'FAIL the simulation was not undone'; END IF;
END $$;

-- Planning writes nothing canonical.
DO $$ BEGIN
 IF (SELECT row(a,d,r,rv,rn) FROM canon_before_plan) IS DISTINCT FROM
    (SELECT row((SELECT count(*) FROM csdm.assignment),(SELECT count(*) FROM csdm.duty_block),(SELECT count(*) FROM csdm.resource),
                (SELECT count(*) FROM csdm.revision),(SELECT sum(revision_no) FROM csdm.competition_state)))
 OR EXISTS (SELECT 1 FROM csdm.approval) OR EXISTS (SELECT 1 FROM csdm.commit_receipt)
 THEN RAISE EXCEPTION 'FAIL planning touched canonical state'; END IF;
 IF has_function_privilege('authenticated','csdm.build_plan(uuid,bigint)','EXECUTE') THEN RAISE EXCEPTION 'FAIL grant'; END IF;
 RAISE NOTICE 'PASS P3 planning writes no canonical row, approval, receipt or revision; no grants';
END $$;
SELECT 'S3 PLAN TESTS PASS';
