-- S3 sandbox tests: Resolve and Decide. Runs in the same session right after
-- test-receive.sql and uses its fixture tables (fx, got, ids).
\set ON_ERROR_STOP 1
SELECT pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
CREATE FUNCTION pg_temp.batch(n text) RETURNS uuid LANGUAGE sql AS $$ SELECT (r->>'batch_id')::uuid FROM got WHERE name = n $$;
CREATE FUNCTION pg_temp.open_keys(b uuid) RETURNS text[] LANGUAGE sql AS $$
 SELECT coalesce(array_agg(detail->>'key' ORDER BY detail->>'key'), '{}') FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->>'origin'='resolver' $$;
CREATE TEMP TABLE canon_before AS SELECT
 (SELECT count(*) FROM csdm.assignment) a, (SELECT count(*) FROM csdm.duty_block) d, (SELECT count(*) FROM csdm.resource) r,
 (SELECT count(*) FROM csdm.revision) rv, (SELECT sum(revision_no) FROM csdm.competition_state) rn;

-- Who may decide.
DO $$ BEGIN
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='official'));
 BEGIN PERFORM csdm.resolve_batch(pg_temp.batch('tie-above-time')); RAISE EXCEPTION 'FAIL official resolved a batch';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V12_AUTH_DENIED%' THEN RAISE; END IF; END;
 BEGIN PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"28","official_id":1,"reason":"x"}]'); RAISE EXCEPTION 'FAIL official approved an alias';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V12_AUTH_DENIED%' THEN RAISE; END IF; END;
 PERFORM pg_temp.as_user((SELECT v FROM ids WHERE k='admin'));
 RAISE NOTICE 'PASS D only an admin resolves or approves aliases';
END $$;

-- §6.3: the first import of a competition is a queue keyed by reference, not by cell.
DO $$
DECLARE r jsonb;
BEGIN
 r := csdm.resolve_batch(pg_temp.batch('tie-above-time'));
 IF r->>'status' <> 'WAITING_RESOLUTION' OR (r->>'references_to_approve')::int <> 6 OR (r->>'cells_waiting_on_references')::int <> 2
 THEN RAISE EXCEPTION 'FAIL first resolve: %', r; END IF;
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = pg_temp.batch('tie-above-time') AND resolved_at IS NULL AND code <> 'V05_REF_MISSING')
 THEN RAISE EXCEPTION 'FAIL unexpected issue on a clean crew document'; END IF;
 IF (SELECT count(*) FROM csdm.resolution) <> 0 THEN RAISE EXCEPTION 'FAIL the resolver recorded a decision'; END IF;
 r := csdm.resolve_batch(pg_temp.batch('reserve-shift'));
 IF r->>'status' <> 'WAITING_RESOLUTION' THEN RAISE EXCEPTION 'FAIL reserve-shift: %', r; END IF;
 RAISE NOTICE 'PASS Q1 first import is a queue: 6 references to approve for 2 cells, no decision recorded by the resolver';
END $$;

-- Re-running without change keeps the same issues, not duplicates.
DO $$
DECLARE before text[] := (SELECT array_agg(id::text ORDER BY id) FROM csdm.import_issue WHERE batch_id = pg_temp.batch('tie-above-time') AND resolved_at IS NULL);
BEGIN
 PERFORM csdm.resolve_batch(pg_temp.batch('tie-above-time'));
 IF (SELECT array_agg(id::text ORDER BY id) FROM csdm.import_issue WHERE batch_id = pg_temp.batch('tie-above-time') AND resolved_at IS NULL) <> before
 THEN RAISE EXCEPTION 'FAIL re-resolve churned the queue'; END IF;
 RAISE NOTICE 'PASS Q2 re-resolving an unchanged batch keeps the same queue rows';
END $$;

-- Acceptance 2: approving one alias resolves every cell that uses it, in every batch.
DO $$
DECLARE closed record;
BEGIN
 IF csdm.approve_aliases('synthetic-cup','[{"raw_key":"28","official_id":1,"reason":"roster of the referee, confirmed by phone"}]') <> 1 THEN RAISE EXCEPTION 'FAIL approve'; END IF;
 PERFORM csdm.resolve_batch(pg_temp.batch('tie-above-time'));
 PERFORM csdm.resolve_batch(pg_temp.batch('reserve-shift'));
 IF 'ref:printed_ref:28' = ANY(pg_temp.open_keys(pg_temp.batch('tie-above-time'))) OR 'ref:printed_ref:28' = ANY(pg_temp.open_keys(pg_temp.batch('reserve-shift')))
 THEN RAISE EXCEPTION 'FAIL 28 still open'; END IF;
 SELECT * INTO closed FROM csdm.import_issue WHERE batch_id = pg_temp.batch('tie-above-time') AND detail->>'key' = 'ref:printed_ref:28';
 IF closed.resolved_at IS NULL OR closed.resolved_by <> (SELECT v FROM ids WHERE k='admin') OR closed.reason NOT LIKE 'resolved:%' THEN RAISE EXCEPTION 'FAIL closure not recorded'; END IF;
 IF cardinality(pg_temp.open_keys(pg_temp.batch('tie-above-time'))) <> 5 THEN RAISE EXCEPTION 'FAIL expected 5 left'; END IF;
 BEGIN
  PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"28","official_id":2,"reason":"second opinion"}]');
  RAISE EXCEPTION 'FAIL a second open alias for 28 accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"99","official_id":424242,"reason":"x"}]');
  RAISE EXCEPTION 'FAIL alias to a nonexistent official accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'V05_REF_MISSING%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"98","official_id":1}]');
  RAISE EXCEPTION 'FAIL alias without a reason accepted';
 EXCEPTION WHEN raise_exception THEN NULL; END;
 RAISE NOTICE 'PASS A2 one alias for 28 resolved it in every batch; one open alias per reference; aliases need a real official and a reason';
END $$;

-- The bulk path: the reviewed list, approved at once, each with its reason.
DO $$
DECLARE props jsonb; r jsonb;
BEGIN
 props := csdm.alias_proposals(pg_temp.batch('tie-above-time'));
 IF jsonb_array_length(props) <> 5 THEN RAISE EXCEPTION 'FAIL proposals: %', props; END IF;
 PERFORM csdm.approve_aliases('synthetic-cup', (SELECT jsonb_agg(jsonb_build_object('raw_key', p->>'raw_key',
     -- the fixture has three officials: each crew gets three different people
     'official_id', ('{"4":2,"10":3,"24":1,"3":2,"1":3}'::jsonb)->(p->>'raw_key'), 'reason', 'reviewed list')) FROM jsonb_array_elements(props) p));
 r := csdm.resolve_batch(pg_temp.batch('tie-above-time'));
 IF r->>'status' <> 'VALIDATING' OR r->'open' <> '{}'::jsonb THEN RAISE EXCEPTION 'FAIL after bulk: %', r; END IF;
 RAISE NOTICE 'PASS A3 bulk approval of the reviewed list empties the queue; batch moves to VALIDATING';
END $$;

-- §6.2: the unclassified heading, the role nobody defined, and both answers.
DO $$
DECLARE b uuid := pg_temp.batch('numbered-columns'); r jsonb; iss record;
BEGIN
 r := csdm.resolve_batch(b);
 SELECT * INTO iss FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED';
 IF iss IS NULL OR iss.detail->>'heading' <> 'FoP Rev.' OR iss.detail->>'issuer' <> 'synthetic-referee' OR iss.severity <> 'blocker'
 OR jsonb_array_length(iss.detail->'locators') < 1 OR jsonb_array_length(iss.detail->'references') < 1 THEN RAISE EXCEPTION 'FAIL column issue: %', to_jsonb(iss); END IF;
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED' AND detail->>'origin' = 'adapter')
 THEN RAISE EXCEPTION 'FAIL adapter notice left open beside the per-column issue'; END IF;
 IF EXISTS (SELECT 1 FROM unnest(pg_temp.open_keys(b)) k WHERE k LIKE 'role:%') THEN RAISE EXCEPTION 'FAIL a role is missing: %', pg_temp.open_keys(b); END IF;
 BEGIN
  PERFORM csdm.record_resolution(b, (SELECT candidate_key FROM csdm.candidate WHERE batch_id=b AND assertion->'identity'->>'resource_label'='CA' LIMIT 1),
    '{"action":"classify","duty_kind":"reserve_shift"}', 'x');
  RAISE EXCEPTION 'FAIL reclassified a column the document already classified';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'candidate % is not in an unclassified column%' THEN RAISE; END IF; END;
 r := csdm.decide_duty_column(b, 'FoP Rev.', 'reserve_shift', 'referee confirmed: Rev. is a misprint of Res., no TTR at this event');
 IF NOT (r->>'remembered')::boolean THEN RAISE EXCEPTION 'FAIL classification not remembered'; END IF;
 PERFORM csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED') THEN RAISE EXCEPTION 'FAIL column still open'; END IF;
 RAISE NOTICE 'PASS C1 an unclassified heading is one blocker with heading, issuer, places and officials; classifying it closes it and records the meaning; racket control carries RACKET_CONTROL';
END $$;

-- The remembered classification answers the next batch from the same issuer,
-- and only that issuer.
DO $$
DECLARE r jsonb; b uuid;
BEGIN
 SELECT csdm.receive_batch(jsonb_set(env,'{declared_scope,dates}','["2026-01-03"]'), docs) INTO r FROM fx WHERE name='numbered-columns';
 b := (r->>'batch_id')::uuid;
 PERFORM csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED') THEN RAISE EXCEPTION 'FAIL the remembered meaning was not applied'; END IF;
 -- the same heading from a different referee, in a different document
 SELECT csdm.receive_batch(jsonb_set(jsonb_set(env,'{declared_scope,dates}','["2026-01-04"]'),'{source_documents,0,sha256}', to_jsonb(repeat('e',64))) #- '{source_documents,0,issuer}',
  jsonb_set(jsonb_set(jsonb_set(docs,'{0,issuer}','"another-referee"'),'{0,sha256}', to_jsonb(repeat('e',64))),'{0,object_key}','"sandbox/other.pdf"')) INTO r
 FROM fx WHERE name='numbered-columns';
 IF r->>'status' <> 'NORMALIZED' THEN RAISE EXCEPTION 'FAIL other issuer receive: %', r; END IF;
 b := (r->>'batch_id')::uuid;
 PERFORM csdm.resolve_batch(b);
 IF NOT EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED' AND detail->>'issuer'='another-referee')
 THEN RAISE EXCEPTION 'FAIL another issuer inherited the meaning'; END IF;
 -- the other honest answer: leave the column out of this batch
 r := csdm.decide_duty_column(b, 'FoP Rev.', NULL, 'nobody has asked this referee yet');
 PERFORM csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED') THEN RAISE EXCEPTION 'FAIL excluded column still open'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.duty_label_map WHERE issuer = 'another-referee') THEN RAISE EXCEPTION 'FAIL an exclusion was remembered as a meaning'; END IF;
 RAISE NOTICE 'PASS C2 the remembered meaning answers the same issuer only; excluding a column closes it for this batch and remembers nothing';
END $$;

-- §2.1: the printed name is evidence for the alias, and it is checked against it.
DO $$
DECLARE r jsonb; b uuid; s jsonb;
BEGIN
 -- A document that prints an existing official beside a new number: suggested, not resolved.
 SELECT csdm.receive_batch(jsonb_set(jsonb_set(env,'{declared_scope,dates}','["2026-01-05"]'),
   '{candidates,3,fields,officials,value,0}', '{"reference":"77","raw_name":"synthetic  official au","association":"BBB"}'), docs) INTO r FROM fx WHERE name='numeric-grid';
 b := (r->>'batch_id')::uuid;
 PERFORM csdm.resolve_batch(b);
 SELECT detail->'suggestions' INTO s FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->>'key' = 'ref:printed_ref:77';
 IF s IS NULL OR jsonb_array_length(s) <> 1 OR (s->0->>'official_id')::int <> 2 THEN RAISE EXCEPTION 'FAIL suggestion: %', s; END IF;
 IF EXISTS (SELECT 1 FROM csdm.reference_alias WHERE raw_key = '77') THEN RAISE EXCEPTION 'FAIL a name match became an alias'; END IF;

 -- An alias that says 13 is official 1 against a document that prints someone else under 13.
 PERFORM csdm.approve_aliases('synthetic-cup','[{"raw_key":"13","official_id":1,"reason":"from an earlier roster"}]');
 b := pg_temp.batch('row-per-official');
 PERFORM csdm.resolve_batch(b);
 IF NOT 'conflict:printed_ref:13' = ANY(pg_temp.open_keys(b)) THEN RAISE EXCEPTION 'FAIL no conflict for 13: %', pg_temp.open_keys(b); END IF;
 IF (SELECT code FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->>'key'='conflict:printed_ref:13') <> 'V14_SOURCE_CONFLICT' THEN RAISE EXCEPTION 'FAIL code'; END IF;
 RAISE NOTICE 'PASS N1 an exact printed name is a suggestion, never an alias; a printed name that contradicts an approved alias is a V14 blocker';
END $$;

-- Two different people printed under one number in one batch.
DO $$
DECLARE r jsonb; b uuid;
BEGIN
 SELECT csdm.receive_batch(jsonb_set(jsonb_set(jsonb_set(env,'{declared_scope,dates}','["2026-01-06"]'),
   '{candidates,0,fields,officials,value,0,reference}','"55"'), '{candidates,1,fields,officials,value,0,reference}','"55"'), docs) INTO r FROM fx WHERE name='row-per-official';
 b := (r->>'batch_id')::uuid;
 PERFORM csdm.resolve_batch(b);
 IF (SELECT code FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->>'key'='ref:printed_ref:55') <> 'ROSTER_REF_CONFLICT'
 THEN RAISE EXCEPTION 'FAIL two people under 55 not flagged'; END IF;
 RAISE NOTICE 'PASS N2 two different printed people under one reference is ROSTER_REF_CONFLICT';
END $$;

-- An adapter blocker is never acknowledged away: it closes only once a person
-- has excluded the lines it is about.
DO $$
DECLARE b uuid := pg_temp.batch('row-per-official'); iss uuid;
BEGIN
 SELECT id INTO iss FROM csdm.import_issue WHERE batch_id = b AND code = 'RESOURCE_DOUBLE_BOOKED' AND resolved_at IS NULL;
 BEGIN PERFORM csdm.close_adapter_blocker(iss, ARRAY['a4'], 'the second crew is the misprint');
  RAISE EXCEPTION 'FAIL closed without an exclusion';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'candidate a4 has not been excluded%' THEN RAISE; END IF; END;
 PERFORM csdm.record_resolution(b, 'a4', '{"action":"exclude"}', 'referee: the 19:30 second crew on Table 1 is a misprint');
 PERFORM csdm.close_adapter_blocker(iss, ARRAY['a4'], 'the second crew is the misprint');
 PERFORM csdm.resolve_batch(b);
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND detail->>'candidates' LIKE '%"a4"%')
 THEN RAISE EXCEPTION 'FAIL an excluded candidate still raises issues'; END IF;
 RAISE NOTICE 'PASS B1 a double-booked table closes only after the misprinted line is excluded; excluded candidates raise nothing';
END $$;

-- A candidate with no date of its own under a two-date scope cannot be placed.
DO $$
DECLARE r jsonb; b uuid;
BEGIN
 SELECT csdm.receive_batch(jsonb_set(env,'{declared_scope,dates}','["2026-01-07","2026-01-08"]'), docs) INTO r FROM fx WHERE name='tie-above-time';
 b := (r->>'batch_id')::uuid;
 PERFORM csdm.resolve_batch(b);
 IF (SELECT count(*) FROM csdm.import_issue WHERE batch_id = b AND resolved_at IS NULL AND code='V06_INVALID_TIME') <> 2 THEN RAISE EXCEPTION 'FAIL dates'; END IF;
 RAISE NOTICE 'PASS T1 a candidate without its own date under a multi-date scope is a V06 blocker, not a guess';
END $$;

-- Owner decisions of 21 December: the roles a duty-block crew needs exist.
DO $$ BEGIN
 IF (SELECT scope FROM csdm.role_definition WHERE role_code='RACKET_CONTROL') IS DISTINCT FROM 'duty'
 OR EXISTS (SELECT 1 FROM csdm.role_definition WHERE role_code IN ('U','AU') AND scope <> 'both')
 OR csdm.role_of(NULL,'racket_control') <> 'RACKET_CONTROL' OR csdm.role_of('RES','reserve_shift') <> 'RESERVE'
 THEN RAISE EXCEPTION 'FAIL role reference data'; END IF;
 IF csdm.role_of(NULL, 'something_else') IS NOT NULL THEN RAISE EXCEPTION 'FAIL an unknown duty got a role'; END IF;
 RAISE NOTICE 'PASS O RACKET_CONTROL is a duty role; U and AU may stand on a contest or a duty block; an unknown duty still gets no role';
END $$;

-- Resolution writes no canonical row, no plan and no revision.
DO $$ BEGIN
 IF (SELECT row(a,d,r,rv,rn) FROM canon_before) IS DISTINCT FROM
    (SELECT row((SELECT count(*) FROM csdm.assignment),(SELECT count(*) FROM csdm.duty_block),(SELECT count(*) FROM csdm.resource),
                (SELECT count(*) FROM csdm.revision),(SELECT sum(revision_no) FROM csdm.competition_state)))
 OR EXISTS (SELECT 1 FROM csdm.import_plan) THEN RAISE EXCEPTION 'FAIL resolution touched canonical state'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.resolution WHERE actor_id IS NULL OR btrim(reason) = '') OR EXISTS (SELECT 1 FROM csdm.reference_alias WHERE approved_by IS NULL)
 THEN RAISE EXCEPTION 'FAIL a decision without actor or reason'; END IF;
 IF (SELECT relrowsecurity FROM pg_class WHERE oid = 'csdm.duty_label_map'::regclass) IS NOT TRUE
 OR has_table_privilege('authenticated','csdm.duty_label_map','SELECT') OR has_function_privilege('authenticated','csdm.resolve_batch(uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL grants or RLS'; END IF;
 RAISE NOTICE 'PASS N3 resolution writes nothing canonical; every decision has an actor and a reason; no grants';
END $$;
SELECT 'S3 RESOLVE TESTS PASS';
