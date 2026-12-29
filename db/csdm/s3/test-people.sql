-- S3 sandbox tests: people beyond the app's officials (12-people.sql). Runs in
-- the same session after test-reverse.sql, as the admin.
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));

DO $$ BEGIN
 IF csdm.name_key('M S Bindu') <> csdm.name_key('BINDU, M.S.') OR csdm.name_key('Zhou  Yi') <> csdm.name_key('YI ZHOU')
 OR csdm.name_key('ZHOU Yi') = csdm.name_key('ZHOU Yu') THEN RAISE EXCEPTION 'FAIL name_key'; END IF;
 RAISE NOTICE 'PASS N names compare as a set of words: case, punctuation and order do not matter, spelling does';
END $$;

-- A small registry: a namesake of app official 1, an umpire assigned to the
-- competition, and the same name again outside it.
INSERT INTO csdm.registry_person(umpire_id, family_name, first_name, association_code) VALUES
 (501, 'SYNTHETIC', 'Official U', 'AAA'), (502, 'REGISTRY', 'Ann', 'KAZ'), (503, 'REGISTRY', 'Ann', 'KAZ'), (504, 'OTHER', 'Bob', 'UZB');
INSERT INTO csdm.registry_event_link(competition_id, event_id, reason) VALUES ('synthetic-cup', 77, 'the same tournament');
INSERT INTO csdm.registry_event_umpire(event_id, umpire_id, role_code) VALUES (77, 503, 'IU');

DO $$
DECLARE s jsonb;
BEGIN
 s := csdm.person_suggestions('synthetic-cup', 'Synthetic Official U', 'AAA');
 IF jsonb_array_length(s) <> 2 OR (s->0->>'official_id')::bigint <> 1 OR s->0->>'kind' <> 'app' OR (s->1->>'official_id')::bigint <> 1000000501
 THEN RAISE EXCEPTION 'FAIL the app official first: %', s; END IF;
 s := csdm.person_suggestions('synthetic-cup', 'Ann Registry', NULL);
 IF jsonb_array_length(s) <> 2 OR (s->0->>'official_id')::bigint <> 1000000503 OR NOT (s->0->>'at_competition')::boolean
 THEN RAISE EXCEPTION 'FAIL the umpire assigned to the competition before a namesake: %', s; END IF;
 IF jsonb_array_length(csdm.person_suggestions('synthetic-cup', 'Ann Registry', 'UZB')) <> 0 THEN RAISE EXCEPTION 'FAIL a different association matched'; END IF;
 RAISE NOTICE 'PASS S suggestions: app officials, then umpires assigned to this competition, then the rest of the registry; associations must agree';
END $$;

-- Settle a whole waiting batch with people who are not app officials.
DO $$
DECLARE b uuid; k text[]; r jsonb; n bigint; v_um text; rev bigint; ids bigint[];
BEGIN
 -- A fresh document of the cup, every printed number new (9xx), one name printed.
 SELECT csdm.receive_batch(regexp_replace((jsonb_set(jsonb_set(env,'{declared_scope,dates}','["2026-01-20"]'),
   '{candidates,0,fields,officials,value,0,raw_name}', '"Ann  Registry"') #- '{candidates,0,fields,officials,value,0,association}')::text, '"reference": "([0-9]+)"', '"reference": "9\1"', 'g')::jsonb, docs)
 INTO r FROM fx WHERE name='numeric-grid';
 b := (r->>'batch_id')::uuid;
 r := csdm.resolve_batch(b);
 SELECT array_agg(DISTINCT i.detail->>'raw_key' ORDER BY i.detail->>'raw_key') INTO k FROM csdm.import_issue i
 WHERE i.batch_id = b AND i.resolved_at IS NULL AND i.code = 'V05_REF_MISSING';
 IF r->>'status' <> 'WAITING_RESOLUTION' OR cardinality(k) < 3 OR EXISTS (SELECT 1 FROM unnest(k) x WHERE x NOT LIKE '9%')
 OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code <> 'V05_REF_MISSING')
 THEN RAISE EXCEPTION 'FAIL fresh batch: % %', r, k; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL
                AND (detail->'suggestions'->0->>'official_id')::bigint = 1000000503) THEN RAISE EXCEPTION 'FAIL the registry umpire was not suggested'; END IF;
 -- Refused: someone who does not exist, both kinds at once, a printed person with no name.
 BEGIN PERFORM csdm.approve_aliases('synthetic-cup', jsonb_build_array(jsonb_build_object('raw_key',k[1],'official_id',1000009999,'reason','x')));
  RAISE EXCEPTION 'FAIL approved an unknown person'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V05_REF_MISSING%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.approve_aliases('synthetic-cup', jsonb_build_array(jsonb_build_object('raw_key',k[1],'official_id',1000000503,'as_printed',jsonb_build_object('name','X'),'reason','x')));
  RAISE EXCEPTION 'FAIL approved two kinds at once'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'alias needs%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.approve_aliases('synthetic-cup', jsonb_build_array(jsonb_build_object('raw_key',k[1],'as_printed',jsonb_build_object('name',' '),'reason','x')));
  RAISE EXCEPTION 'FAIL kept a printed person with no name'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'as_printed needs%' THEN RAISE; END IF; END;
 IF EXISTS (SELECT 1 FROM csdm.printed_person) THEN RAISE EXCEPTION 'FAIL a refused approval left a printed person'; END IF;
 -- One umpire of the registry, the rest as printed.
 SELECT detail->>'raw_key' INTO v_um FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->'suggestions' <> '[]';
 n := csdm.approve_aliases('synthetic-cup', jsonb_build_array(jsonb_build_object('raw_key',v_um,'official_id',1000000503,'reason','registry, assigned to the event'))
   || (SELECT jsonb_agg(jsonb_build_object('raw_key', i.detail->>'raw_key', 'as_printed', jsonb_strip_nulls(jsonb_build_object(
          'name', coalesce(i.detail->'printed'->0->>'name', 'Printed No '||(i.detail->>'raw_key')), 'association', i.detail->'printed'->0->>'association')),
          'reason', 'not in any list yet'))
       FROM csdm.import_issue i WHERE i.batch_id = b AND i.resolved_at IS NULL AND i.detail->>'raw_key' <> v_um));
 IF n <> cardinality(k) OR (SELECT count(*) FROM csdm.printed_person) <> cardinality(k) - 1
 OR EXISTS (SELECT 1 FROM csdm.printed_person WHERE person_id < 2000000000) THEN RAISE EXCEPTION 'FAIL approvals % of %, printed %: %', n, k, (SELECT count(*) FROM csdm.printed_person), v_um; END IF;
 IF (SELECT count(*) FROM csdm.audit_event WHERE event_type = 'S3_ALIAS_APPROVED' AND detail->>'kind' IN ('registry','printed')) <> cardinality(k)
 THEN RAISE EXCEPTION 'FAIL approvals are not audited with their kind'; END IF;
 -- A printed person of this competition is not offered to another one.
 IF EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id <> 'synthetic-cup') THEN
  BEGIN PERFORM csdm.approve_aliases((SELECT competition_id FROM csdm.competition_state WHERE competition_id <> 'synthetic-cup' LIMIT 1),
    jsonb_build_array(jsonb_build_object('raw_key','zz','official_id',(SELECT min(person_id) FROM csdm.printed_person),'reason','x')));
   RAISE EXCEPTION 'FAIL a printed person crossed competitions'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V05_REF_MISSING%' THEN RAISE; END IF; END;
 END IF;
 r := csdm.resolve_batch(b);
 IF r->>'status' = 'WAITING_RESOLUTION' OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL)
 THEN RAISE EXCEPTION 'FAIL the batch still waits: %', r; END IF;
 SELECT revision_no INTO rev FROM csdm.competition_state WHERE competition_id = 'synthetic-cup';
 r := csdm.build_plan(b, rev);
 -- The plan's own working set of crew assignments, before any later check.
 EXECUTE 'SELECT array_agg(DISTINCT official_id) FROM s3_p_asg' INTO ids;
 IF NOT (1000000503 = ANY(ids)) OR NOT EXISTS (SELECT 1 FROM unnest(ids) i WHERE i >= 2000000000) THEN RAISE EXCEPTION 'FAIL the plan does not assign them: % %', r, ids; END IF;
 RAISE NOTICE 'PASS E a batch waiting on % references is settled with a registry umpire and people kept as printed, and its plan assigns them', cardinality(k);
END $$;

-- The workbench read: names for any id, a search, and the default list.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm_api.people('synthetic-cup', NULL, ARRAY[1, 1000000503, (SELECT min(person_id) FROM csdm.printed_person)]);
 IF jsonb_typeof(r) <> 'array' OR jsonb_array_length(r) <> 3 THEN RAISE EXCEPTION 'FAIL names by id: %', r; END IF;
 r := csdm_api.people('synthetic-cup', 'registry');
 IF jsonb_array_length(r) <> 2 THEN RAISE EXCEPTION 'FAIL search: %', r; END IF;
 r := csdm_api.people('synthetic-cup');
 IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE (x->>'id')::bigint = 1000000503)
 OR EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE (x->>'id')::bigint IN (1000000501, 1000000502, 1000000504))
 THEN RAISE EXCEPTION 'FAIL default list: %', r; END IF;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='official'));
 r := csdm_api.people('synthetic-cup', 'registry');
 IF r->>'code' IS DISTINCT FROM 'V12_AUTH_DENIED' THEN RAISE EXCEPTION 'FAIL a non-admin read the registry: %', r; END IF;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
 IF has_table_privilege('authenticated', 'csdm.registry_person', 'SELECT') OR has_table_privilege('authenticated', 'csdm.printed_person', 'SELECT')
 OR has_function_privilege('anon', 'csdm_api.people(text,text,bigint[])', 'EXECUTE') THEN RAISE EXCEPTION 'FAIL grants'; END IF;
 RAISE NOTICE 'PASS W the workbench reads names by id, searches, lists officials and the umpires of the competition; admin only, no grants on the tables';
END $$;

-- Printed spellings (13-alias-names.sql): the admin's choice is not a conflict;
-- a different person printed later under the same number is.
CREATE FUNCTION pg_temp.spelled(d text, who text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
 SELECT csdm.receive_batch(regexp_replace((jsonb_set(jsonb_set(env,'{declared_scope,dates}', to_jsonb(ARRAY[d])),
   '{candidates,0,fields,officials,value,0,raw_name}', to_jsonb(who)) #- '{candidates,0,fields,officials,value,0,association}')::text,
   '"reference": "([0-9]+)"', '"reference": "8\1"', 'g')::jsonb, docs) INTO r FROM fx WHERE name='numeric-grid';
 RETURN (r->>'batch_id')::uuid;
END $$;
DO $$
DECLARE b uuid; k text; r jsonb; n int;
BEGIN
 b := pg_temp.spelled('2026-01-21', 'A. Registri');
 PERFORM csdm.resolve_batch(b);
 SELECT detail->>'raw_key' INTO k FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V05_REF_MISSING' AND detail->'printed' <> '[]';
 -- The admin knows "A. Registri" is the umpire written REGISTRY Ann; everyone else kept as printed.
 PERFORM csdm.approve_aliases('synthetic-cup', jsonb_build_array(jsonb_build_object('raw_key', k, 'official_id', 1000000503, 'reason', 'known spelling'))
   || (SELECT jsonb_agg(jsonb_build_object('raw_key', detail->>'raw_key', 'as_printed', jsonb_build_object('name', 'No '||(detail->>'raw_key')), 'reason', 'later'))
       FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V05_REF_MISSING' AND detail->>'raw_key' <> k));
 r := csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL) THEN RAISE EXCEPTION 'FAIL the approved spelling is a conflict: %', r; END IF;
 IF NOT csdm.alias_name_accepted('synthetic-cup', 'printed_ref', k, 'Registri A', NULL) THEN RAISE EXCEPTION 'FAIL spelling not recorded'; END IF;
 RAISE NOTICE 'PASS T1 a number settled knowing the printed name: that spelling is accepted, no conflict';

 -- Another document prints someone else under the number: V14, then "same person".
 b := pg_temp.spelled('2026-01-22', 'Anna Registrova');
 PERFORM csdm.resolve_batch(b);
 IF NOT EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'V14_SOURCE_CONFLICT' AND detail->>'raw_key' = k)
 THEN RAISE EXCEPTION 'FAIL a different printed name is no conflict'; END IF;
 BEGIN PERFORM csdm.accept_alias_name('synthetic-cup', k, ' '); RAISE EXCEPTION 'FAIL accepted without a reason';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'a reason%' THEN RAISE; END IF; END;
 n := csdm.accept_alias_name('synthetic-cup', k, 'married name, same umpire');
 r := csdm.resolve_batch(b);
 IF n <> 1 OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL) THEN RAISE EXCEPTION 'FAIL same person: % %', n, r; END IF;
 BEGIN PERFORM csdm.accept_alias_name('synthetic-cup', k, 'again'); RAISE EXCEPTION 'FAIL accepted with nothing open';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V14_SOURCE_CONFLICT%' THEN RAISE; END IF; END;
 RAISE NOTICE 'PASS T2 a different name printed later is a V14; "same person" accepts it, with a reason, and the batch clears';

 -- And again someone else: "choose someone else" withdraws the alias, kept, and approves the new answer.
 b := pg_temp.spelled('2026-01-23', 'Zed Unknown');
 PERFORM csdm.resolve_batch(b);
 BEGIN PERFORM csdm.replace_alias('synthetic-cup', k, '{"official_id":1000000503}', 'same'); RAISE EXCEPTION 'FAIL replaced with itself';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'the new answer is the alias%' THEN RAISE; END IF; END;
 n := csdm.replace_alias('synthetic-cup', k, '{"as_printed":{"name":"Zed Unknown"}}', 'the number was reassigned');
 r := csdm.resolve_batch(b);
 IF n <> 1 OR EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL) THEN RAISE EXCEPTION 'FAIL replace: % %', n, r; END IF;
 IF (SELECT official_id FROM csdm.alias_withdrawn WHERE raw_key = k) <> 1000000503
 OR jsonb_array_length((SELECT accepted_names FROM csdm.alias_withdrawn WHERE raw_key = k)) <> 2
 OR (SELECT official_id FROM csdm.reference_alias WHERE competition_id = 'synthetic-cup' AND raw_key = k) < 2000000000
 OR NOT EXISTS (SELECT 1 FROM csdm.audit_event WHERE event_type = 'S3_ALIAS_WITHDRAWN' AND detail->>'raw_key' = k)
 THEN RAISE EXCEPTION 'FAIL the withdrawn alias was not kept'; END IF;
 IF has_table_privilege('authenticated', 'csdm.alias_withdrawn', 'SELECT') OR has_function_privilege('anon', 'csdm_api.replace_alias(text,text,jsonb,text,text)', 'EXECUTE')
 OR has_function_privilege('authenticated', 'csdm.replace_alias(text,text,jsonb,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'FAIL grants'; END IF;
 RAISE NOTICE 'PASS T3 "someone else" withdraws the alias (kept with its accepted spellings, audited) and approves the new answer; admin only';
END $$;
SELECT 'S3 PEOPLE TESTS PASS';
