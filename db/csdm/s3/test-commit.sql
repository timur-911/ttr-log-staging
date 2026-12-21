-- S3 sandbox tests: Approve and Commit. Runs in the same session after
-- test-receive.sql, test-resolve.sql and test-plan.sql.
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
CREATE FUNCTION pg_temp.plan_of(b uuid) RETURNS record LANGUAGE sql AS $$
 SELECT id, digest FROM csdm.import_plan WHERE batch_id = b ORDER BY created_at DESC LIMIT 1 $$;
CREATE FUNCTION pg_temp.ok_plan(b uuid, base bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
 r := csdm.build_plan(b, base);
 IF r->>'status' <> 'PREVIEW_READY' THEN RAISE EXCEPTION 'FAIL plan for %: %', b, r; END IF;
 RETURN r;
END $$;
CREATE FUNCTION pg_temp.rev() RETURNS bigint LANGUAGE sql AS $$ SELECT revision_no FROM csdm.competition_state WHERE competition_id = 'synthetic-cup' $$;
CREATE FUNCTION pg_temp.canon() RETURNS text LANGUAGE sql AS $$
 SELECT encode(sha256(convert_to(concat_ws('|',
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.id) FROM csdm.duty_block x),
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.id) FROM csdm.assignment x),
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.id) FROM csdm.resource x),
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.id) FROM csdm.entity_delta x),
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.competition_id, x.revision_no) FROM csdm.revision x),
  (SELECT string_agg(to_jsonb(x)::text, ',' ORDER BY x.competition_id) FROM csdm.competition_state x)), 'UTF8')), 'hex') $$;
CREATE TEMP TABLE keys(k text PRIMARY KEY, v uuid DEFAULT gen_random_uuid());
INSERT INTO keys(k) VALUES ('first'), ('second'), ('x'), ('y'), ('z'), ('again'), ('snap1'), ('snap2'), ('t15');
CREATE FUNCTION pg_temp.key(n text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM keys WHERE k = n $$;

-- Approval binds one digest.
DO $$
DECLARE b uuid := pg_temp.batch('tie-above-time'); p record; r jsonb;
BEGIN
 p := pg_temp.plan_of(b);
 r := csdm.approve_plan(p.id, repeat('0',64), '{}');
 IF r->>'code' <> 'V11_STALE_PLAN' OR EXISTS (SELECT 1 FROM csdm.approval) THEN RAISE EXCEPTION 'FAIL wrong digest approved: %', r; END IF;
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('first'));
 IF r->>'status' <> 'REFUSED' OR pg_temp.rev() <> 1 THEN RAISE EXCEPTION 'FAIL committed without approval: %', r; END IF;
 RAISE NOTICE 'PASS C0 a wrong digest is not approved; an unapproved plan is not committed';
END $$;

-- The first commit: one revision, rows, deltas, evidence, receipt.
DO $$
DECLARE b uuid := pg_temp.batch('tie-above-time'); p record; r jsonb; d uuid;
BEGIN
 p := pg_temp.plan_of(b);
 r := csdm.approve_plan(p.id, p.digest, '{}');
 IF r->>'status' <> 'APPROVED' THEN RAISE EXCEPTION 'FAIL approve: %', r; END IF;
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('first'));
 IF r->>'status' <> 'COMMITTED' OR (r->>'revision_no')::int <> 2 OR pg_temp.rev() <> 2 THEN RAISE EXCEPTION 'FAIL commit: %', r; END IF;
 SELECT id INTO d FROM csdm.duty_block WHERE code = 'duty:2026-01-01:10:00:table-1' AND local_time = '10:00' AND timezone = 'UTC'
  AND starts_at = '2026-01-01 10:00+00' AND duty_kind = 'table_crew' AND status = 'planned'
  AND resource_id = (SELECT id FROM csdm.resource WHERE code = 'legacy-table-1' AND competition_id = 'synthetic-cup');
 IF d IS NULL THEN RAISE EXCEPTION 'FAIL duty block row'; END IF;
 IF (SELECT array_agg(role_code||':'||official_id ORDER BY role_code) FROM csdm.assignment WHERE target_duty_id = d AND status = 'planned')
    <> ARRAY['AU:2','RESERVE:3','U:1'] THEN RAISE EXCEPTION 'FAIL crew rows'; END IF;
 IF (SELECT count(*) FROM csdm.entity_delta WHERE revision_no = 2 AND competition_id = 'synthetic-cup') <> 4 THEN RAISE EXCEPTION 'FAIL deltas'; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.field_evidence fe JOIN csdm.entity_delta ed ON ed.id = fe.delta_id JOIN csdm.evidence e ON e.id = fe.evidence_id
   WHERE ed.entity_id = d AND fe.field_path = '/local_time' AND e.source_kind = 'document' AND e.raw_value->>'local_time_source' = 'block' AND e.locator ? 'page')
 THEN RAISE EXCEPTION 'FAIL the printed time has no document evidence with its source'; END IF;
 IF (SELECT status FROM csdm.import_batch WHERE id = b) <> 'COMMITTED' OR NOT EXISTS (SELECT 1 FROM csdm.commit_receipt WHERE plan_id = p.id AND result = 'COMMITTED' AND revision_no = 2)
 THEN RAISE EXCEPTION 'FAIL receipt or status'; END IF;
 RAISE NOTICE 'PASS C1 commit: revision 2, a duty block on the existing table with clock, zone and instant, crew U/AU/RESERVE, 4 deltas, the printed time evidenced with its source';
END $$;

-- Acceptance 4: a plan commits once; retries return the first receipt.
DO $$
DECLARE b uuid := pg_temp.batch('tie-above-time'); p record; r1 jsonb; r2 jsonb; before text := pg_temp.canon();
BEGIN
 p := pg_temp.plan_of(b);
 r1 := csdm.commit_plan(p.id, p.digest, pg_temp.key('first'));
 r2 := csdm.commit_plan(p.id, p.digest, pg_temp.key('second'));
 IF NOT (r1->>'replayed')::boolean OR NOT (r2->>'replayed')::boolean OR r1->>'revision_no' <> '2' OR r2->>'revision_no' <> '2' OR pg_temp.canon() <> before
 THEN RAISE EXCEPTION 'FAIL second commit: % %', r1, r2; END IF;
 BEGIN
  PERFORM csdm.commit_plan((SELECT id FROM csdm.import_plan WHERE batch_id <> b LIMIT 1), p.digest, pg_temp.key('first'));
  RAISE EXCEPTION 'FAIL a key reused for another request';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'IDEMPOTENCY_CONFLICT%' THEN RAISE; END IF; END;
 RAISE NOTICE 'PASS A4 the same key or another key returns the first receipt; a key reused for a different request is a conflict';
END $$;

-- V08 against held duties: the hall reserve sheet now collides with the committed crew.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm.build_plan(pg_temp.batch('reserve-shift'), 2);
 IF r->>'status' <> 'WAITING_RESOLUTION' OR (r->'blockers'->>'V08_DUTY_CONFLICT')::int < 1 THEN RAISE EXCEPTION 'FAIL held V08: %', r; END IF;
 RAISE NOTICE 'PASS V08 a plan putting an official where a committed duty already holds them is blocked';
END $$;

-- Acceptance 5: a moved revision or permission epoch refuses the commit and writes nothing.
DO $$
DECLARE bx uuid; by_ uuid; bz uuid; px record; py record; pz record; r jsonb; before text;
BEGIN
 bx := pg_temp.receive('tie-above-time', '{"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-13"]}}');
 by_ := pg_temp.receive('tie-above-time', '{"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-14"]}}');
 PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'one crew per test') FROM unnest(ARRAY[bx, by_]) b;
 PERFORM pg_temp.ok_plan(bx, 2); px := pg_temp.plan_of(bx); PERFORM csdm.approve_plan(px.id, px.digest, '{}');
 PERFORM pg_temp.ok_plan(by_, 2); py := pg_temp.plan_of(by_); PERFORM csdm.approve_plan(py.id, py.digest, '{}');
 r := csdm.commit_plan(py.id, py.digest, pg_temp.key('y'));
 IF r->>'status' <> 'COMMITTED' OR pg_temp.rev() <> 3 THEN RAISE EXCEPTION 'FAIL y: %', r; END IF;
 before := pg_temp.canon();
 r := csdm.commit_plan(px.id, px.digest, pg_temp.key('x'));
 IF r->>'status' <> 'REFUSED' OR r->>'code' <> 'V11_STALE_PLAN' OR pg_temp.canon() <> before OR EXISTS (SELECT 1 FROM csdm.commit_receipt WHERE plan_id = px.id)
 THEN RAISE EXCEPTION 'FAIL stale revision committed: %', r; END IF;
 -- rebuilt and re-approved, it goes through
 PERFORM pg_temp.ok_plan(bx, 3); px := pg_temp.plan_of(bx);
 IF csdm.approve_plan(px.id, px.digest, '{}')->>'status' <> 'APPROVED' THEN RAISE EXCEPTION 'FAIL re-approve'; END IF;
 bz := pg_temp.receive('tie-above-time', '{"declared_scope":{"entity_kinds":["assignment"],"dates":["2026-01-15"]}}');
 PERFORM csdm.record_resolution(bz, 'a2', '{"action":"exclude"}', 'one crew per test');
 PERFORM pg_temp.ok_plan(bz, 3); pz := pg_temp.plan_of(bz); PERFORM csdm.approve_plan(pz.id, pz.digest, '{}');
 UPDATE csdm.competition_state SET permission_epoch = permission_epoch + 1 WHERE competition_id = 'synthetic-cup';
 before := pg_temp.canon();
 r := csdm.commit_plan(pz.id, pz.digest, pg_temp.key('z'));
 IF r->>'code' <> 'V11_STALE_PLAN' OR pg_temp.canon() <> before THEN RAISE EXCEPTION 'FAIL stale epoch committed: %', r; END IF;
 UPDATE csdm.competition_state SET permission_epoch = permission_epoch - 1 WHERE competition_id = 'synthetic-cup';
 r := csdm.commit_plan(px.id, px.digest, pg_temp.key('x'));
 IF r->>'status' <> 'COMMITTED' OR pg_temp.rev() <> 4 THEN RAISE EXCEPTION 'FAIL rebuilt x: %', r; END IF;
 RAISE NOTICE 'PASS A5 a moved revision or permission epoch is V11_STALE_PLAN and writes nothing; rebuilt and re-approved, the plan commits';
END $$;

-- Acceptance 6 and 7: the same document again, same scope and decisions, is NO_CHANGE.
DO $$
DECLARE b uuid; p record; r jsonb; before text;
BEGIN
 b := pg_temp.receive('tie-above-time', '{"base_revision":4}');
 PERFORM csdm.record_resolution(b, 'a2', '{"action":"exclude"}', 'Table 2 crew is published separately');
 r := pg_temp.ok_plan(b, 4);
 IF NOT (r->>'no_change')::boolean OR (r->'counts'->>'assignments_unchanged')::int <> 3 THEN RAISE EXCEPTION 'FAIL re-import plan: %', r; END IF;
 p := pg_temp.plan_of(b); PERFORM csdm.approve_plan(p.id, p.digest, '{}');
 before := pg_temp.canon();
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('again'));
 IF r->>'status' <> 'NO_CHANGE' OR pg_temp.rev() <> 4 OR pg_temp.canon() <> before
 OR NOT EXISTS (SELECT 1 FROM csdm.commit_receipt WHERE plan_id = p.id AND result = 'NO_CHANGE' AND revision_no IS NULL)
 OR (SELECT status FROM csdm.import_batch WHERE id = b) <> 'NO_CHANGE' THEN RAISE EXCEPTION 'FAIL NO_CHANGE: %', r; END IF;
 RAISE NOTICE 'PASS A6 A7 re-importing the same document is NO_CHANGE: a receipt, no revision, nothing written';
END $$;

-- Acceptance 8, end to end on real commits, and acceptance 10.
DO $$
DECLARE s uuid; t uuid; p record; p2 record; r jsonb; w uuid; blocker uuid; ack jsonb;
BEGIN
 -- A SNAPSHOT of 2026-01-01 that asserts only Table 2 would cancel the Table 1 crew committed above.
 s := pg_temp.receive('tie-above-time', '{"coverage_mode":"SNAPSHOT","base_revision":4}');
 PERFORM csdm.record_resolution(s, 'a1', '{"action":"exclude"}', 'this sheet only states Table 2');
 r := pg_temp.ok_plan(s, 4); p := pg_temp.plan_of(s);
 SELECT id INTO w FROM csdm.import_issue WHERE batch_id = s AND resolved_at IS NULL AND code = 'V16_EXPLICIT_CANCELLATION';
 IF (r->'counts'->>'duty_blocks_cancelled')::int <> 1 OR w IS NULL
 OR (SELECT detail->>'message' FROM csdm.import_issue WHERE id = w) NOT LIKE '1 duties on 2026-01-01 would be cancelled; they were asserted by "tie-above-time.pdf"%'
 THEN RAISE EXCEPTION 'FAIL snapshot warning: %', r; END IF;

 -- A10: the warning must be acknowledged; a blocker cannot be.
 r := csdm.approve_plan(p.id, p.digest, '{}');
 IF r->>'code' <> 'WARNING_NOT_ACKNOWLEDGED' THEN RAISE EXCEPTION 'FAIL unacknowledged warning approved: %', r; END IF;
 SELECT id INTO blocker FROM csdm.import_issue WHERE severity = 'blocker' AND resolved_at IS NULL LIMIT 1;
 r := csdm.approve_plan(p.id, p.digest, ARRAY[w, blocker]);
 IF r->>'code' <> 'BLOCKER_NOT_ACKNOWLEDGEABLE' THEN RAISE EXCEPTION 'FAIL a blocker acknowledged: %', r; END IF;
 r := csdm.approve_plan(p.id, p.digest, ARRAY[w]);
 IF r->>'status' <> 'APPROVED' OR (SELECT acknowledged_issue_ids FROM csdm.approval WHERE id = (r->>'approval_id')::uuid) <> ARRAY[w] THEN RAISE EXCEPTION 'FAIL ack: %', r; END IF;
 SELECT detail->'acknowledged'->0 INTO ack FROM csdm.audit_event WHERE event_type = 'S3_PLAN_APPROVED' AND detail->>'plan_id' = p.id::text;
 IF (ack->>'count')::int <> 1 OR ack->'scope'->'dates' <> '["2026-01-01"]' THEN RAISE EXCEPTION 'FAIL acknowledgement record: %', ack; END IF;
 RAISE NOTICE 'PASS A10 the cancellation warning must be acknowledged, a blocker cannot be; the acknowledgement records count 1 and the scope';

 -- Another document adds a second Table 1 crew at 15:00 the same day: the count the person acknowledged is no longer true.
 t := pg_temp.receive('tie-above-time', jsonb_build_object('base_revision', 4, 'candidates',
   jsonb_set((SELECT env->'candidates' FROM fx WHERE name='tie-above-time'), '{0,identity,local_time}', '"15:00"')));
 PERFORM csdm.record_resolution(t, 'a2', '{"action":"exclude"}', 'one crew per test');
 PERFORM pg_temp.ok_plan(t, 4); p2 := pg_temp.plan_of(t); PERFORM csdm.approve_plan(p2.id, p2.digest, '{}');
 IF csdm.commit_plan(p2.id, p2.digest, pg_temp.key('t15'))->>'status' <> 'COMMITTED' THEN RAISE EXCEPTION 'FAIL 15:00 crew'; END IF;
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('snap1'));
 IF r->>'code' <> 'V11_STALE_PLAN' THEN RAISE EXCEPTION 'FAIL an approval of 1 cancellation committed after the count changed: %', r; END IF;
 -- rebuilt: the warning now says 2, the digest differs, and it needs a new acknowledgement
 r := pg_temp.ok_plan(s, 5); p2 := pg_temp.plan_of(s);
 IF p2.digest = p.digest OR (r->'counts'->>'duty_blocks_cancelled')::int <> 2
 OR (SELECT (detail->>'count')::int FROM csdm.import_issue WHERE id = w) <> 2 THEN RAISE EXCEPTION 'FAIL rebuilt snapshot: %', r; END IF;
 IF csdm.commit_plan(p2.id, p2.digest, pg_temp.key('snap2'))->>'status' <> 'REFUSED' THEN RAISE EXCEPTION 'FAIL the old approval carried over'; END IF;
 r := csdm.approve_plan(p2.id, p2.digest, ARRAY[w]);
 r := csdm.commit_plan(p2.id, p2.digest, pg_temp.key('snap2'));
 IF r->>'status' <> 'COMMITTED' OR pg_temp.rev() <> 6 THEN RAISE EXCEPTION 'FAIL snapshot commit: %', r; END IF;
 IF (SELECT count(*) FROM csdm.duty_block WHERE local_date = '2026-01-01' AND resource_id = (SELECT id FROM csdm.resource WHERE code = 'legacy-table-1' AND competition_id='synthetic-cup') AND status = 'cancelled') <> 2
 OR (SELECT count(*) FROM csdm.assignment a JOIN csdm.duty_block d ON d.id = a.target_duty_id WHERE d.status = 'cancelled' AND a.status <> 'cancelled') <> 0
 OR (SELECT count(*) FROM csdm.entity_delta WHERE revision_no = 6 AND competition_id = 'synthetic-cup' AND operation = 'cancel' AND before_state->>'status' = 'planned') <> 8
 THEN RAISE EXCEPTION 'FAIL cancellations not written as approved'; END IF;
 RAISE NOTICE 'PASS A8 SNAPSHOT end to end: the warning names count, scope and source; a changed count makes the approval stale; re-approved, 2 blocks and 6 assignments are cancelled with their before state, nothing deleted';
END $$;

-- Acceptance 11: every committed row has a delta with before and after, every
-- field its evidence, and the revision chain has no gaps.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM csdm.entity_key k LEFT JOIN csdm.entity_delta d USING (competition_id, entity_kind, entity_id) WHERE d.id IS NULL)
 OR EXISTS (SELECT 1 FROM csdm.entity_delta d CROSS JOIN LATERAL jsonb_object_keys(d.after_state) f(field)
            WHERE NOT EXISTS (SELECT 1 FROM csdm.field_evidence e WHERE e.delta_id = d.id AND e.field_path = '/'||f.field))
 OR EXISTS (SELECT 1 FROM csdm.duty_block x WHERE NOT EXISTS (SELECT 1 FROM csdm.entity_key k WHERE k.entity_kind='duty_block' AND k.entity_id = x.id))
 OR EXISTS (SELECT 1 FROM csdm.assignment x WHERE NOT EXISTS (SELECT 1 FROM csdm.entity_key k WHERE k.entity_kind='assignment' AND k.entity_id = x.id))
 OR EXISTS (SELECT 1 FROM csdm.entity_delta WHERE operation <> 'create' AND before_state IS NULL)
 THEN RAISE EXCEPTION 'FAIL a committed row without delta or evidence'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.competition_state s WHERE (SELECT count(*) FROM csdm.revision r WHERE r.competition_id = s.competition_id) <> s.revision_no
            OR (SELECT max(revision_no) FROM csdm.revision r WHERE r.competition_id = s.competition_id) <> s.revision_no)
 OR EXISTS (SELECT 1 FROM csdm.commit_receipt c LEFT JOIN csdm.revision r USING (competition_id, revision_no) WHERE c.result = 'COMMITTED' AND r.plan_id IS DISTINCT FROM c.plan_id)
 OR (SELECT write_mode FROM csdm.competition_state WHERE competition_id = 'synthetic-cup') <> 'legacy'
 THEN RAISE EXCEPTION 'FAIL revision chain or receipts'; END IF;
 IF has_function_privilege('authenticated','csdm.commit_plan(uuid,text,uuid)','EXECUTE') OR has_function_privilege('authenticated','csdm.approve_plan(uuid,text,uuid[])','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL grant'; END IF;
 RAISE NOTICE 'PASS A11 every committed row has a delta and field evidence; revisions 1..% have no gaps; receipts match revisions; still write_mode legacy; no grants', pg_temp.rev();
END $$;
SELECT 'S3 COMMIT TESTS PASS';
