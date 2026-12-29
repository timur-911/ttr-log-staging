-- S3 sandbox tests: tournaments of the engine's own (14-competitions.sql).
-- Runs in the same session after test-people.sql, as the admin.
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
CREATE TEMP TABLE pub_before AS SELECT (SELECT count(*) FROM public.competitions) n, (SELECT md5(string_agg(c::text, '|' ORDER BY id)) FROM public.competitions c) h;

DO $$
DECLARE cid text; r jsonb;
BEGIN
 cid := csdm.add_competition('ITTF-ATTU Asian Championships Bhubaneswar', '2025-10-11', '2025-10-19', 'Asia/Kolkata', 'past tournament, schedules kept by the owner');
 IF cid <> 'ittf-attu-asian-championships-bhubaneswar-2025' THEN RAISE EXCEPTION 'FAIL id %', cid; END IF;
 IF (SELECT revision_no FROM csdm.competition_state WHERE competition_id = cid) <> 0 THEN RAISE EXCEPTION 'FAIL state'; END IF;
 BEGIN PERFORM csdm.add_competition('ITTF-ATTU Asian Championships Bhubaneswar 2025', '2025-10-11', '2025-10-19', 'Asia/Kolkata', 'again');
  RAISE EXCEPTION 'FAIL a second tournament with the same id'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V01_BAD_SCOPE%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.add_competition('Synthetic', '2025-10-11', '2025-10-12', 'Mars/Olympus', 'x');
  RAISE EXCEPTION 'FAIL an unknown zone'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V01_BAD_SCOPE: unknown time zone%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.add_competition('Synthetic', '2025-10-12', '2025-10-11', 'Asia/Almaty', 'x');
  RAISE EXCEPTION 'FAIL reversed dates'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V01_BAD_SCOPE: dates:%' THEN RAISE; END IF; END;
 r := csdm_api.competitions();
 IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'id' = cid AND x->>'source' = 'engine' AND x->>'timezone' = 'Asia/Kolkata')
 OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'id' = 'synthetic-cup' AND x->>'source' = 'app') THEN RAISE EXCEPTION 'FAIL list %', r; END IF;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='official'));
 IF csdm_api.add_competition('X tournament', '2025-01-01', '2025-01-02', 'Asia/Almaty', 'x')->>'code' <> 'V12_AUTH_DENIED'
 OR csdm_api.competitions()->>'code' <> 'V12_AUTH_DENIED' THEN RAISE EXCEPTION 'FAIL a non-admin'; END IF;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
 RAISE NOTICE 'PASS C1 an admin adds a past tournament in the engine alone: id from name and year, zone and dates checked, no duplicate; listed with the app''s; admin only';
END $$;

-- The whole path on it: receive, settle, plan, approve, save; times in its own zone.
DO $$
DECLARE cid text := 'ittf-attu-asian-championships-bhubaneswar-2025'; b uuid; r jsonb; p record;
BEGIN
 SELECT csdm.receive_batch(jsonb_set(jsonb_set(env, '{competition_id}', to_jsonb(cid)), '{declared_scope,dates}', '["2025-10-11"]'),
   (SELECT jsonb_agg(d || jsonb_build_object('object_key', 'bhubaneswar/' || (d->>'object_key'))) FROM jsonb_array_elements(docs) d)) INTO r FROM fx WHERE name='numeric-grid';
 b := (r->>'batch_id')::uuid;
 IF b IS NULL THEN RAISE EXCEPTION 'FAIL receive %', r; END IF;
 PERFORM csdm.resolve_batch(b);
 PERFORM csdm.approve_aliases(cid, (SELECT jsonb_agg(jsonb_build_object('raw_key', detail->>'raw_key', 'as_printed',
   jsonb_build_object('name', coalesce(detail->'printed'->0->>'name', 'No '||(detail->>'raw_key'))), 'reason', 'roster of the day'))
   FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V05_REF_MISSING'));
 r := csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND severity = 'blocker') THEN RAISE EXCEPTION 'FAIL still open: %', r; END IF;
 r := csdm.build_plan(b, 0);
 SELECT id, digest INTO p FROM csdm.import_plan WHERE batch_id = b ORDER BY created_at DESC LIMIT 1;
 IF p.id IS NULL THEN RAISE EXCEPTION 'FAIL plan: %', r; END IF;
 PERFORM csdm.approve_plan(p.id, p.digest, coalesce((SELECT array_agg(id) FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND severity = 'warning'), '{}'));
 r := csdm.commit_plan(p.id, p.digest, gen_random_uuid());
 IF (SELECT revision_no FROM csdm.competition_state WHERE competition_id = cid) <> 1 THEN RAISE EXCEPTION 'FAIL commit: %', r; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.duty_block WHERE competition_id = cid AND timezone = 'Asia/Kolkata' AND local_date = '2025-10-11')
 OR EXISTS (SELECT 1 FROM csdm.duty_block WHERE competition_id = cid AND timezone IS DISTINCT FROM 'Asia/Kolkata') THEN RAISE EXCEPTION 'FAIL zone of the duties'; END IF;
 IF jsonb_typeof(csdm_api.retention_plan()) <> 'object' THEN RAISE EXCEPTION 'FAIL retention plan'; END IF;
 IF (SELECT n FROM pub_before) <> (SELECT count(*) FROM public.competitions)
 OR (SELECT h FROM pub_before) <> (SELECT md5(string_agg(c::text, '|' ORDER BY id)) FROM public.competitions c) THEN RAISE EXCEPTION 'FAIL public changed'; END IF;
 RAISE NOTICE 'PASS C2 a schedule of the engine''s own tournament is received, settled, planned and saved as its revision 1, in its own time zone; public.competitions unchanged';
END $$;
SELECT 'S3 COMPETITIONS TESTS PASS';
