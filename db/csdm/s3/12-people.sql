-- S3 people beyond the app's officials list (owner decision of 29 December
-- 2026). A printed reference can now be settled as one of three kinds of
-- person, all inside csdm, none written to public:
--   * an official of the app (public.officials), as before;
--   * an umpire of the owner's umpire database (project Umpires, schema core),
--     copied here as a read-only registry by db/csdm/registry/sync-umpires.sh;
--   * a person kept exactly as printed (name, association, number), to be
--     sorted out later.
-- Every kind has a person_id in one bigint space, so assignments, conflicts,
-- plans, commits and reversals are unchanged: app officials keep their ids,
-- registry umpires are 1 000 000 000 + their core id, printed persons start
-- at 2 000 000 000.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR to_regprocedure('csdm_api.queue(uuid)') IS NULL
 THEN RAISE EXCEPTION 'S3 people require the S3 workbench reads on an explicit isolated restore or the release'; END IF;
 IF to_regclass('csdm.registry_person') IS NOT NULL THEN RAISE EXCEPTION 'S3 people already installed'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- The registry: a copy, replaced by the sync, never edited here.
CREATE TABLE csdm.registry_person (
 umpire_id integer PRIMARY KEY CHECK (umpire_id > 0 AND umpire_id < 1000000000),
 person_id bigint GENERATED ALWAYS AS (1000000000::bigint + umpire_id) STORED UNIQUE,
 family_name text NOT NULL, first_name text, association_code text, ittf_ump_id text,
 synced_at timestamptz NOT NULL DEFAULT now()
);
-- Which core event a competition is, set by a person (the sync never guesses).
CREATE TABLE csdm.registry_event_link (
 competition_id text PRIMARY KEY REFERENCES csdm.competition_state, event_id integer NOT NULL,
 linked_at timestamptz NOT NULL DEFAULT now(), reason text NOT NULL CHECK (reason ~ '\S')
);
-- The umpires the registry has assigned to a linked event.
CREATE TABLE csdm.registry_event_umpire (
 event_id integer NOT NULL, umpire_id integer NOT NULL REFERENCES csdm.registry_person, role_code text NOT NULL DEFAULT '',
 PRIMARY KEY (event_id, umpire_id, role_code)
);
CREATE TABLE csdm.registry_sync (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, synced_at timestamptz NOT NULL DEFAULT now(),
 persons int NOT NULL, event_umpires int NOT NULL, source text NOT NULL
);
CREATE SEQUENCE csdm.printed_person_seq START 2000000000 MINVALUE 2000000000;
CREATE TABLE csdm.printed_person (
 person_id bigint PRIMARY KEY DEFAULT nextval('csdm.printed_person_seq'),
 competition_id text NOT NULL REFERENCES csdm.competition_state, provider text NOT NULL, raw_key text NOT NULL,
 printed_name text NOT NULL CHECK (printed_name ~ '\S'), association_code text,
 created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), reason text NOT NULL CHECK (reason ~ '\S'),
 UNIQUE (competition_id, provider, raw_key)
);
ALTER SEQUENCE csdm.printed_person_seq OWNED BY csdm.printed_person.person_id;
ALTER TABLE csdm.registry_person ENABLE ROW LEVEL SECURITY;
ALTER TABLE csdm.registry_event_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE csdm.registry_event_umpire ENABLE ROW LEVEL SECURITY;
ALTER TABLE csdm.registry_sync ENABLE ROW LEVEL SECURITY;
ALTER TABLE csdm.printed_person ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.registry_person, csdm.registry_event_link, csdm.registry_event_umpire, csdm.registry_sync, csdm.printed_person
 FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE csdm.printed_person_seq FROM PUBLIC, anon, authenticated, service_role;

-- Everyone a printed reference can mean.
CREATE VIEW csdm.person AS
 SELECT f.id::bigint AS person_id, 'app'::text AS kind, f.name, f.association_code, NULL::integer AS umpire_id, NULL::text AS competition_id
 FROM public.officials f
 UNION ALL
 SELECT r.person_id, 'registry', btrim(upper(r.family_name) || ' ' || coalesce(r.first_name, '')), r.association_code, r.umpire_id, NULL
 FROM csdm.registry_person r
 UNION ALL
 SELECT p.person_id, 'printed', p.printed_name, p.association_code, NULL, p.competition_id
 FROM csdm.printed_person p;
REVOKE ALL ON csdm.person FROM PUBLIC, anon, authenticated, service_role;

-- Names compared as a set of words: "M S Bindu", "BINDU M S" and "Bindu, M.S."
-- are the same key. Case, punctuation and order do not matter; spelling does.
CREATE FUNCTION csdm.name_key(t text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT coalesce(string_agg(w, ' ' ORDER BY w), '')
 FROM regexp_split_to_table(upper(coalesce(t, '')), '[^[:alnum:]]+') w WHERE w <> '' $$;

-- Who a printed name may be, best first: the app's officials, then umpires the
-- registry assigns to this competition, then any other umpire of the registry.
-- An association printed beside the name must agree when both are known.
CREATE FUNCTION csdm.person_suggestions(p_competition text, p_name text, p_association text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 WITH m AS (
  SELECT p.person_id, p.kind, p.name, p.association_code,
   CASE WHEN p.kind = 'app' THEN 0
        WHEN EXISTS (SELECT 1 FROM csdm.registry_event_link l JOIN csdm.registry_event_umpire u ON u.event_id = l.event_id
                     WHERE l.competition_id = p_competition AND u.umpire_id = p.umpire_id) THEN 1
        ELSE 2 END AS tier
  FROM csdm.person p
  WHERE p.kind <> 'printed' AND p_name IS NOT NULL AND csdm.name_key(p.name) = csdm.name_key(p_name)
    AND (p_association IS NULL OR p.association_code IS NULL OR p.association_code = p_association))
 SELECT coalesce(jsonb_agg(jsonb_build_object('official_id', person_id, 'kind', kind, 'name', name, 'association', association_code,
   'at_competition', tier = 1) ORDER BY tier, person_id), '[]') FROM m $$;

-- §2.1 / §6.3 as before, plus the two new kinds. An entry is either
-- {raw_key, official_id, reason[, provider]}, official_id being any person_id,
-- or {raw_key, as_printed: {name[, association]}, reason[, provider]}, which
-- keeps the person exactly as the document prints them.
CREATE OR REPLACE FUNCTION csdm.approve_aliases(p_competition text, p_aliases jsonb) RETURNS int
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); a jsonb; n int := 0; pid bigint; prov text;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = p_competition) THEN RAISE EXCEPTION 'V01_BAD_SCOPE: unknown competition'; END IF;
 IF jsonb_typeof(p_aliases) IS DISTINCT FROM 'array' OR jsonb_array_length(p_aliases) = 0 THEN RAISE EXCEPTION 'nothing to approve'; END IF;
 FOR a IN SELECT * FROM jsonb_array_elements(p_aliases) LOOP
  prov := coalesce(a->>'provider','printed_ref');
  IF NOT csdm.env_only_keys(a, ARRAY['raw_key','official_id','as_printed','reason','provider']) OR NOT csdm.env_is_key(a->'raw_key')
  OR num_nonnulls(a->'official_id', a->'as_printed') <> 1 OR (a ? 'official_id' AND NOT csdm.env_is_uint(a->'official_id'))
  OR coalesce(btrim(a->>'reason'),'') = '' THEN
   RAISE EXCEPTION 'alias needs raw_key, official_id or as_printed, and a reason: %', a;
  END IF;
  IF prov NOT IN ('printed_ref','printed_name') THEN RAISE EXCEPTION 'unknown provider %', a->>'provider'; END IF;
  IF a ? 'as_printed' THEN
   IF jsonb_typeof(a->'as_printed') IS DISTINCT FROM 'object' OR NOT csdm.env_only_keys(a->'as_printed', ARRAY['name','association'])
   OR coalesce(btrim(a->'as_printed'->>'name'),'') = '' THEN RAISE EXCEPTION 'as_printed needs the printed name: %', a; END IF;
   INSERT INTO csdm.printed_person(competition_id, provider, raw_key, printed_name, association_code, created_by, reason)
   VALUES (p_competition, prov, a->>'raw_key', btrim(a->'as_printed'->>'name'), nullif(btrim(a->'as_printed'->>'association'),''), actor, a->>'reason')
   ON CONFLICT (competition_id, provider, raw_key) DO NOTHING;
   SELECT person_id INTO pid FROM csdm.printed_person WHERE competition_id = p_competition AND provider = prov AND raw_key = a->>'raw_key';
  ELSE
   pid := (a->>'official_id')::bigint;
   IF NOT EXISTS (SELECT 1 FROM csdm.person WHERE person_id = pid AND (competition_id IS NULL OR competition_id = p_competition)) THEN
    RAISE EXCEPTION 'V05_REF_MISSING: official % does not exist', a->>'official_id';
   END IF;
  END IF;
  INSERT INTO csdm.reference_alias(competition_id, provider, raw_key, official_id, approved_by, reason)
  VALUES (p_competition, prov, a->>'raw_key', pid, actor, a->>'reason');
  INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
  VALUES (p_competition, actor, 'S3_ALIAS_APPROVED', a || jsonb_build_object('provider', prov, 'person_id', pid,
    'kind', (SELECT kind FROM csdm.person WHERE person_id = pid)));
  n := n + 1;
 END LOOP;
 RETURN n;
END $$;

CREATE OR REPLACE FUNCTION csdm.resolve_batch(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
 actor uuid := csdm.s3_actor(); bt record; c record; o jsonb; dec jsonb; kind text; role text; dt date;
 v_issuer text; prov text; v_raw text; hits int; off_id bigint; off record; scope_dates date[]; label text;
 qq record; final text; summary jsonb; loc jsonb; tz text;
BEGIN
 SELECT * INTO bt FROM csdm.import_batch WHERE id = p_batch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown batch %', p_batch; END IF;
 IF bt.status NOT IN ('NORMALIZED','WAITING_RESOLUTION','VALIDATING') THEN RAISE EXCEPTION 'batch is % and cannot be resolved', bt.status; END IF;
 UPDATE csdm.import_batch SET status = 'RESOLVING' WHERE id = p_batch;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (bt.competition_id, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('from', bt.status, 'to', 'RESOLVING'));

 SELECT array_agg(x::date ORDER BY x) INTO scope_dates FROM jsonb_array_elements_text(bt.scope->'dates') x;
 SELECT timezone INTO tz FROM public.competitions WHERE id = bt.competition_id;

 IF to_regclass('pg_temp.s3_queue') IS NULL THEN
  CREATE TEMP TABLE s3_queue(key text PRIMARY KEY, code text, severity text, candidates text[], detail jsonb) ON COMMIT DROP;
 END IF;
 TRUNCATE s3_queue;

 FOR c IN SELECT candidate_key, assertion FROM csdm.candidate WHERE batch_id = p_batch ORDER BY candidate_key LOOP
  dec := csdm.candidate_decision(p_batch, c.candidate_key);
  CONTINUE WHEN dec = '{"action":"exclude"}'::jsonb;
  loc := c.assertion->'evidence'->'identity'->0;
  SELECT sd.issuer INTO v_issuer FROM csdm.batch_document bd JOIN csdm.source_document sd ON sd.id = bd.document_id
   WHERE bd.batch_id = p_batch AND bd.local_id = loc->>'document';

  -- Which day. A candidate that does not name its date takes the declared
  -- date only when the operator declared exactly one.
  IF c.assertion->'identity' ? 'local_date' THEN dt := (c.assertion->'identity'->>'local_date')::date;
  ELSIF cardinality(scope_dates) = 1 THEN dt := scope_dates[1];
  ELSE
   dt := NULL;
   INSERT INTO s3_queue VALUES ('date:'||c.candidate_key, 'V06_INVALID_TIME', 'blocker', ARRAY[c.candidate_key],
    jsonb_build_object('message', 'the candidate states no date and the declared scope is not a single date', 'locator', loc));
  END IF;
  IF c.assertion->'identity' ? 'local_time' AND tz IS NULL THEN
   INSERT INTO s3_queue VALUES ('zone', 'V06_INVALID_TIME', 'blocker', ARRAY[]::text[], jsonb_build_object('message','the competition has no time zone'))
   ON CONFLICT (key) DO NOTHING;
  END IF;

  -- What the column is (§6.2): the document, else this batch's decision,
  -- else the competition's remembered classification for this issuer.
  kind := c.assertion->'identity'->>'duty_kind';
  label := c.assertion->'identity'->>'resource_label';
  IF c.assertion->'identity'->>'resource_kind' = 'duty' AND kind IS NULL THEN
   kind := CASE WHEN dec->>'action' = 'classify' THEN dec->>'duty_kind' END;
   IF kind IS NULL AND v_issuer IS NOT NULL THEN
    SELECT m.duty_kind INTO kind FROM csdm.duty_label_map m WHERE m.competition_id = bt.competition_id AND m.issuer = v_issuer AND m.raw_label = label;
   END IF;
   IF kind IS NULL THEN
    INSERT INTO s3_queue VALUES ('label:'||coalesce(v_issuer,'?')||':'||label, 'DUTY_COLUMN_NOT_CLASSIFIED', 'blocker', ARRAY[c.candidate_key],
     jsonb_build_object('heading', label, 'issuer', v_issuer, 'competition', bt.competition_id, 'locators', jsonb_build_array(loc),
       'references', (SELECT jsonb_agg(x->'reference') FROM jsonb_array_elements(c.assertion->'fields'->'officials'->'value') x),
       'answers', jsonb_build_array('classify: reserve_shift | call_area | racket_control | video_review', 'exclude the column from this batch'),
       'remembered', v_issuer IS NOT NULL))
    ON CONFLICT (key) DO UPDATE SET candidates = s3_queue.candidates || EXCLUDED.candidates,
     detail = jsonb_set(jsonb_set(s3_queue.detail, '{locators}', (s3_queue.detail->'locators') || (EXCLUDED.detail->'locators')),
       '{references}', coalesce(s3_queue.detail->'references','[]') || coalesce(EXCLUDED.detail->'references','[]'));
   END IF;
  END IF;

  -- Who (§2.1): through an approved alias only. A name in the document is
  -- evidence for the alias, never a resolution by itself.
  FOR o IN SELECT * FROM jsonb_array_elements(coalesce(c.assertion->'fields'->'officials'->'value','[]')) LOOP
   role := csdm.role_of(o->>'role_code', kind);
   -- In a column nobody has classified, the missing role is the column's
   -- question, already asked above; it is not asked a second time per person.
   IF c.assertion->'identity'->>'resource_kind' = 'duty' AND kind IS NULL AND o->>'role_code' IS NULL THEN NULL;
   ELSIF role IS NULL OR NOT EXISTS (SELECT 1 FROM csdm.role_definition WHERE role_code = role) THEN
    INSERT INTO s3_queue VALUES ('role:'||coalesce(role, 'none:'||coalesce(kind, c.assertion->'identity'->>'resource_kind')), 'V05_REF_MISSING', 'blocker', ARRAY[c.candidate_key],
     jsonb_build_object('message', CASE WHEN role IS NULL THEN 'no role is stated or follows from the duty' ELSE 'role '||role||' is not defined' END,
       'duty_kind', kind, 'adapter_role', o->>'role_code'))
    ON CONFLICT (key) DO UPDATE SET candidates = s3_queue.candidates || EXCLUDED.candidates;
   END IF;

   IF o ? 'reference' THEN prov := 'printed_ref'; v_raw := o->>'reference';
   ELSIF o ? 'raw_name' THEN prov := 'printed_name'; v_raw := csdm.norm_name(o->>'raw_name') || coalesce(' ('||(o->>'association')||')','');
   ELSE CONTINUE; END IF;

   SELECT count(*), min(official_id) INTO hits, off_id FROM csdm.reference_alias
    WHERE competition_id = bt.competition_id AND provider = prov AND raw_key = v_raw
      AND (dt IS NULL OR ((valid_from IS NULL OR valid_from <= dt) AND (valid_to IS NULL OR valid_to >= dt)));
   IF hits = 0 THEN
    INSERT INTO s3_queue VALUES ('ref:'||prov||':'||v_raw, 'V05_REF_MISSING', 'blocker', ARRAY[c.candidate_key],
     jsonb_build_object('provider', prov, 'raw_key', v_raw,
       'printed', CASE WHEN o ? 'raw_name' THEN jsonb_build_array(jsonb_build_object('name', o->>'raw_name', 'association', o->>'association')) ELSE '[]' END))
    ON CONFLICT (key) DO UPDATE SET candidates = s3_queue.candidates || EXCLUDED.candidates,
     detail = jsonb_set(s3_queue.detail, '{printed}', (SELECT coalesce(jsonb_agg(DISTINCT p),'[]') FROM jsonb_array_elements((s3_queue.detail->'printed') || (EXCLUDED.detail->'printed')) p));
   ELSIF hits > 1 THEN
    INSERT INTO s3_queue VALUES ('ref:'||prov||':'||v_raw, 'V04_ID_AMBIGUOUS', 'blocker', ARRAY[c.candidate_key],
     jsonb_build_object('provider', prov, 'raw_key', v_raw, 'message', 'more than one approved alias is in force for this date'))
    ON CONFLICT (key) DO UPDATE SET candidates = s3_queue.candidates || EXCLUDED.candidates;
   ELSIF o ? 'raw_name' THEN
    -- The document names the person beside the number; it must be the
    -- person the alias says. Two sources disagreeing is not ours to settle.
    SELECT * INTO off FROM csdm.person WHERE person_id = off_id;
    IF csdm.name_key(off.name) <> csdm.name_key(o->>'raw_name')
    OR (o ? 'association' AND off.association_code IS NOT NULL AND off.association_code IS DISTINCT FROM o->>'association') THEN
     INSERT INTO s3_queue VALUES ('conflict:'||prov||':'||v_raw, 'V14_SOURCE_CONFLICT', 'blocker', ARRAY[c.candidate_key],
      jsonb_build_object('raw_key', v_raw, 'alias_official_id', off_id, 'alias_official', off.name, 'alias_association', off.association_code,
        'printed_name', o->>'raw_name', 'printed_association', o->>'association'))
     ON CONFLICT (key) DO UPDATE SET candidates = s3_queue.candidates || EXCLUDED.candidates;
    END IF;
   END IF;
  END LOOP;
 END LOOP;

 -- §6.3 evidence for the bulk path: where the document printed a name, the
 -- officials it matches exactly. One printed person matching one official is
 -- a suggestion; two different printed people under one number is a conflict.
 FOR qq IN SELECT * FROM s3_queue WHERE key LIKE 'ref:%' AND code = 'V05_REF_MISSING' LOOP
  IF jsonb_array_length(qq.detail->'printed') > 1 THEN
   UPDATE s3_queue SET code = 'ROSTER_REF_CONFLICT', detail = detail || '{"message":"the batch prints different people under this reference"}' WHERE key = qq.key;
  ELSIF jsonb_array_length(qq.detail->'printed') = 1 THEN
   UPDATE s3_queue SET detail = detail || jsonb_build_object('suggestions', csdm.person_suggestions(bt.competition_id,
     qq.detail->'printed'->0->>'name', qq.detail->'printed'->0->>'association'))
   WHERE key = qq.key;
  END IF;
 END LOOP;
 UPDATE s3_queue SET candidates = ARRAY(SELECT DISTINCT u FROM unnest(candidates) u ORDER BY u),
  detail = detail || jsonb_build_object('origin', 'resolver', 'key', key, 'cells', cardinality(candidates))
 WHERE true;  -- every row; the API's connections load safeupdate, which refuses an UPDATE without WHERE

 -- Bring the stored queue in line: same key, same row; gone, closed with why.
 UPDATE csdm.import_issue i SET code = q.code, severity = q.severity,
  detail = q.detail || jsonb_build_object('candidates', to_jsonb(q.candidates))
 FROM s3_queue q WHERE i.batch_id = p_batch AND i.resolved_at IS NULL AND i.detail->>'origin' = 'resolver' AND i.detail->>'key' = q.key;
 INSERT INTO csdm.import_issue(competition_id, batch_id, candidate_key, code, severity, detail)
 SELECT bt.competition_id, p_batch, CASE WHEN cardinality(q.candidates) = 1 THEN q.candidates[1] END, q.code, q.severity,
        q.detail || jsonb_build_object('candidates', to_jsonb(q.candidates))
 FROM s3_queue q WHERE NOT EXISTS (SELECT 1 FROM csdm.import_issue i WHERE i.batch_id = p_batch AND i.resolved_at IS NULL
   AND i.detail->>'origin' = 'resolver' AND i.detail->>'key' = q.key);
 UPDATE csdm.import_issue i SET resolved_at = now(), resolved_by = actor, reason = 'resolved: no longer arises from the current aliases, classifications and decisions'
 WHERE i.batch_id = p_batch AND i.resolved_at IS NULL AND i.detail->>'origin' = 'resolver'
   AND NOT EXISTS (SELECT 1 FROM s3_queue q WHERE q.key = i.detail->>'key');
 -- The adapter's column notice is restated per heading above, with the
 -- candidates attached; the per-heading issue is the one a person answers.
 UPDATE csdm.import_issue SET resolved_at = now(), resolved_by = actor, reason = 'restated per column by the resolver'
 WHERE batch_id = p_batch AND resolved_at IS NULL AND code = 'DUTY_COLUMN_NOT_CLASSIFIED' AND detail->>'origin' = 'adapter';

 -- Blockers the plan found (slot and duty conflicts) are the plan's to
 -- re-derive on rebuild; resolution is done when its own questions are.
 final := CASE WHEN EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'blocker'
                            AND detail->>'origin' IS DISTINCT FROM 'plan')
               THEN 'WAITING_RESOLUTION' ELSE 'VALIDATING' END;
 UPDATE csdm.import_batch SET status = final WHERE id = p_batch;
 SELECT jsonb_build_object('status', final, 'batch_id', p_batch,
   'excluded', (SELECT count(*) FROM csdm.candidate k WHERE k.batch_id = p_batch AND csdm.candidate_decision(p_batch, k.candidate_key) = '{"action":"exclude"}'),
   'open', coalesce((SELECT jsonb_object_agg(code, n) FROM (SELECT code, count(*) n FROM csdm.import_issue
      WHERE batch_id = p_batch AND resolved_at IS NULL AND detail->>'origin' IS DISTINCT FROM 'plan' GROUP BY code) z), '{}'),
   'references_to_approve', (SELECT count(*) FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND detail->>'key' LIKE 'ref:%'),
   'cells_waiting_on_references', (SELECT count(DISTINCT u) FROM csdm.import_issue, jsonb_array_elements_text(detail->'candidates') u
      WHERE batch_id = p_batch AND resolved_at IS NULL AND detail->>'key' LIKE 'ref:%'))
 INTO summary;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (bt.competition_id, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('from', 'RESOLVING', 'to', final, 'summary', summary));
 RETURN summary;
END $$;

-- The workbench: who a person_id is, and a search of everyone, for the
-- choices a suggestion does not cover. Admin only, read only.
CREATE FUNCTION csdm_api.people(competition text, query text DEFAULT NULL, ids bigint[] DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
 PERFORM csdm_api.gate();
 IF ids IS NULL AND coalesce(length(btrim(query)), 0) < 2 THEN
  -- No search: the app's officials and the umpires assigned to this competition.
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', p.person_id, 'kind', p.kind, 'name', p.name, 'association', p.association_code,
            'at_competition', p.kind = 'registry') ORDER BY p.kind, p.name), '[]')
          FROM csdm.person p
          WHERE p.kind = 'app' OR (p.kind = 'registry' AND EXISTS (SELECT 1 FROM csdm.registry_event_link l JOIN csdm.registry_event_umpire u
            ON u.event_id = l.event_id WHERE l.competition_id = competition AND u.umpire_id = p.umpire_id)));
 END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', p.person_id, 'kind', p.kind, 'name', p.name, 'association', p.association_code)
           ORDER BY p.kind, p.name), '[]')
         FROM (SELECT * FROM csdm.person p
               WHERE (p.competition_id IS NULL OR p.competition_id = people.competition)
                 AND (CASE WHEN ids IS NOT NULL THEN p.person_id = ANY(ids)
                      ELSE strpos(csdm.name_key(p.name), csdm.name_key(query)) > 0 OR upper(p.name) LIKE '%' || upper(btrim(query)) || '%' END)
               ORDER BY p.kind, p.name LIMIT 50) p);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('people', SQLSTATE, SQLERRM); END $$;
REVOKE ALL ON FUNCTION csdm_api.people(text,text,bigint[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.people(text,text,bigint[]) TO authenticated;

REVOKE ALL ON FUNCTION csdm.name_key(text), csdm.person_suggestions(text,text,text), csdm.approve_aliases(text,jsonb), csdm.resolve_batch(uuid)
 FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
