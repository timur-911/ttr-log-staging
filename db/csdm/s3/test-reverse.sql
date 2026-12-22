-- S3 sandbox tests: reverse_revision (acceptance 9). Runs in the same session
-- after test-commit.sql, which leaves synthetic-cup at revision 6: revision 5
-- added a 15:00 Table 1 crew, revision 6 was a SNAPSHOT that cancelled both
-- Table 1 crews of 2026-01-01.
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
INSERT INTO keys(k) VALUES ('rev1'), ('rev2'), ('rev3');
CREATE FUNCTION pg_temp.table1_live() RETURNS bigint LANGUAGE sql AS $$
 SELECT count(*) FROM csdm.duty_block d WHERE d.local_date = '2026-01-01' AND d.status = 'planned'
  AND d.resource_id = (SELECT id FROM csdm.resource WHERE code = 'legacy-table-1' AND competition_id = 'synthetic-cup') $$;

-- What a reversal refuses outright.
DO $$
DECLARE before text := pg_temp.state();
BEGIN
 BEGIN PERFORM csdm.reverse_revision('synthetic-cup', 6, '  '); RAISE EXCEPTION 'FAIL a reversal without a reason';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM LIKE 'FAIL%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.reverse_revision('synthetic-cup', 1, 'undo the baseline'); RAISE EXCEPTION 'FAIL the S2 baseline reversed';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM LIKE 'FAIL%' THEN RAISE; END IF; END;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='official'));
 BEGIN PERFORM csdm.reverse_revision('synthetic-cup', 6, 'not mine to undo'); RAISE EXCEPTION 'FAIL a non-admin reversed';
 EXCEPTION WHEN raise_exception OR insufficient_privilege THEN IF SQLERRM LIKE 'FAIL%' THEN RAISE; END IF; END;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
 IF pg_temp.state() <> before THEN RAISE EXCEPTION 'FAIL a refused reversal wrote something'; END IF;
 RAISE NOTICE 'PASS R0 no reason, the S2 baseline, or a non-admin: refused, nothing written';
END $$;

-- Acceptance 9: reverse the SNAPSHOT. The cancelled crews come back with their
-- original values, through preview, acknowledgement and commit; both revisions stay.
DO $$
DECLARE r jsonb; b uuid; p record; w uuid; n_ops int; n_ent int; before6 jsonb;
BEGIN
 IF pg_temp.rev() <> 6 OR pg_temp.table1_live() <> 0 THEN RAISE EXCEPTION 'FAIL unexpected starting state'; END IF;
 SELECT jsonb_agg(to_jsonb(d) ORDER BY id) INTO before6 FROM csdm.entity_delta d WHERE competition_id = 'synthetic-cup' AND revision_no = 6;
 r := csdm.reverse_revision('synthetic-cup', 6, 'the sheet of 1 January was an early draft');
 IF r->>'status' <> 'PREVIEW_READY' THEN RAISE EXCEPTION 'FAIL reversal plan: %', r; END IF;
 b := (r->>'batch_id')::uuid; p := pg_temp.plan_of(b);
 SELECT count(*) FILTER (WHERE entity_kind IN ('duty_block','assignment')), count(*) INTO n_ops, n_ent
  FROM csdm.entity_delta WHERE competition_id = 'synthetic-cup' AND revision_no = 6;
 IF (r->'counts'->>'operations')::int <> n_ops OR (r->'counts'->>'excluded')::int <> n_ent - n_ops
 OR (SELECT origin FROM csdm.import_batch WHERE id = b) <> 'reversal'
 OR EXISTS (SELECT 1 FROM jsonb_array_elements(r->'excluded') x WHERE x->>'entity_kind' NOT IN ('resource','venue'))
 THEN RAISE EXCEPTION 'FAIL reversal plan contents: % (% ops, % deltas)', r, n_ops, n_ent; END IF;
 IF pg_temp.rev() <> 6 THEN RAISE EXCEPTION 'FAIL proposing a reversal committed something'; END IF;

 SELECT id INTO w FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V16_EXPLICIT_CANCELLATION';
 IF w IS NULL OR (SELECT detail->>'message' FROM csdm.import_issue WHERE id = w) NOT LIKE 'reversing revision 6:%' THEN RAISE EXCEPTION 'FAIL reversal warning'; END IF;
 IF csdm.approve_plan(p.id, p.digest, '{}')->>'code' <> 'WARNING_NOT_ACKNOWLEDGED' THEN RAISE EXCEPTION 'FAIL a reversal approved without acknowledgement'; END IF;
 r := csdm.approve_plan(p.id, p.digest, ARRAY[w]);
 IF r->>'status' <> 'APPROVED' THEN RAISE EXCEPTION 'FAIL approve reversal: %', r; END IF;
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('rev1'));
 IF r->>'status' <> 'COMMITTED' OR pg_temp.rev() <> 7 THEN RAISE EXCEPTION 'FAIL commit reversal: %', r; END IF;

 -- The two Table 1 crews are back, with the officials they had.
 IF pg_temp.table1_live() <> 2
 OR (SELECT count(*) FROM csdm.assignment a JOIN csdm.duty_block d ON d.id = a.target_duty_id
     WHERE d.status = 'planned' AND a.status = 'planned' AND d.local_date = '2026-01-01'
       AND d.resource_id = (SELECT id FROM csdm.resource WHERE code = 'legacy-table-1' AND competition_id = 'synthetic-cup')) <> 6
 OR EXISTS (SELECT 1 FROM csdm.entity_delta d6 JOIN csdm.entity_delta d7 ON d7.entity_id = d6.entity_id AND d7.revision_no = 7
            WHERE d6.revision_no = 6 AND d6.operation = 'cancel' AND (d7.after_state->>'status' IS DISTINCT FROM d6.before_state->>'status'))
 THEN RAISE EXCEPTION 'FAIL cancellations not reinstated with their original values'; END IF;
 -- Both revisions stay; revision 6 is untouched; revision 7 says why and who.
 IF (SELECT jsonb_agg(to_jsonb(d) ORDER BY id) FROM csdm.entity_delta d WHERE competition_id = 'synthetic-cup' AND revision_no = 6) <> before6
 OR (SELECT reason FROM csdm.revision WHERE competition_id = 'synthetic-cup' AND revision_no = 7) <> 'reversal of revision 6: the sheet of 1 January was an early draft'
 OR (SELECT count(*) FROM csdm.entity_delta WHERE competition_id = 'synthetic-cup' AND revision_no = 7) <> n_ops
 OR EXISTS (SELECT 1 FROM csdm.entity_delta d JOIN csdm.field_evidence fe ON fe.delta_id = d.id JOIN csdm.evidence e ON e.id = fe.evidence_id
            WHERE d.revision_no = 7 AND d.competition_id = 'synthetic-cup' AND (e.source_kind <> 'manual' OR e.reason IS NULL OR e.actor_id IS NULL))
 THEN RAISE EXCEPTION 'FAIL history after reversal'; END IF;
 RAISE NOTICE 'PASS A9 reversing the SNAPSHOT: % operations previewed, % resources named as left alone, the warning acknowledged; revision 7 reinstates 2 blocks and 6 crew with their original values and cancels the % rows revision 6 created; revision 6 unchanged; manual evidence with the reason', n_ops, n_ent - n_ops, n_ops - 8;
END $$;

-- What a later revision touched is not undone, and the reversal says so.
DO $$
DECLARE r jsonb; p record; before text;
BEGIN
 r := csdm.reverse_revision('synthetic-cup', 5, 'the 15:00 crew was never published');
 IF (r->'counts'->>'operations')::int <> 0
 OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'excluded') x WHERE x->>'entity_kind' = 'duty_block' AND x->>'why' = 'changed again by revision 6')
 OR NOT (r->>'no_change')::boolean
 THEN RAISE EXCEPTION 'FAIL entities touched later were not excluded and named: %', r; END IF;
 p := pg_temp.plan_of((r->>'batch_id')::uuid);
 PERFORM csdm.approve_plan(p.id, p.digest, '{}');
 before := pg_temp.canon();
 r := csdm.commit_plan(p.id, p.digest, pg_temp.key('rev2'));
 IF r->>'status' <> 'NO_CHANGE' OR pg_temp.canon() <> before THEN RAISE EXCEPTION 'FAIL an all-excluded reversal wrote: %', r; END IF;
 RAISE NOTICE 'PASS A9 reversing revision 5 names every entity revision 6 changed again and writes nothing (NO_CHANGE)';
END $$;

-- The per-entity guard: if a row moved under an approved reversal, the commit
-- refuses and writes nothing (the change is made and rolled back here).
DO $$
DECLARE r jsonb; p record; before text; w uuid;
BEGIN
 r := csdm.reverse_revision('synthetic-cup', 7, 'reinstated by mistake');
 p := pg_temp.plan_of((r->>'batch_id')::uuid);
 SELECT id INTO w FROM csdm.import_issue WHERE batch_id = (r->>'batch_id')::uuid AND resolved_at IS NULL AND code = 'V16_EXPLICIT_CANCELLATION';
 PERFORM csdm.approve_plan(p.id, p.digest, ARRAY[w]);
 before := pg_temp.canon();
 BEGIN
  UPDATE csdm.assignment SET status = 'confirmed'
   WHERE id = (SELECT (x->>'id')::uuid FROM jsonb_array_elements((SELECT plan_payload->'operations' FROM csdm.import_plan WHERE id = p.id)) x
               WHERE x->>'entity_kind' = 'assignment' LIMIT 1);
  PERFORM csdm.commit_plan(p.id, p.digest, pg_temp.key('rev3'));
  RAISE EXCEPTION 'FAIL committed over a row that moved';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'V11_STALE_PLAN:%changed since the reversal was planned' THEN RAISE; END IF;
 END;
 IF pg_temp.canon() <> before OR pg_temp.rev() <> 7 THEN RAISE EXCEPTION 'FAIL the refused reversal left a trace'; END IF;
 RAISE NOTICE 'PASS A9 a reversal whose row moved after approval is refused V11 and writes nothing';
END $$;

-- Acceptance 11 again, now that reversals are in the history.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM csdm.entity_delta d CROSS JOIN LATERAL jsonb_object_keys(d.after_state) f(field)
            WHERE NOT EXISTS (SELECT 1 FROM csdm.field_evidence e WHERE e.delta_id = d.id AND e.field_path = '/'||f.field))
 OR EXISTS (SELECT 1 FROM csdm.competition_state s WHERE (SELECT count(*) FROM csdm.revision r WHERE r.competition_id = s.competition_id) <> s.revision_no)
 OR has_function_privilege('authenticated','csdm.reverse_revision(text,bigint,text)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL evidence, chain or grant after reversal'; END IF;
 RAISE NOTICE 'PASS A11 after reversal: every field evidenced, chain 1..% without gaps, no grants', pg_temp.rev();
END $$;
SELECT 'S3 REVERSE TESTS PASS';
