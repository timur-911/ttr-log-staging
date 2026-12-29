-- S3 tournaments of the engine's own (owner, 29 December 2026). The import
-- page could only offer the competitions of the app (public.competitions),
-- which the engine never writes. A past tournament, such as the 2025 Asian
-- Championships, is now added in csdm alone: csdm.competition, with its own
-- competition_state. Everything that read a competition's name, dates or time
-- zone from public.competitions reads csdm.competition_any instead (the app's
-- competitions and these together). public is not written.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR to_regclass('csdm.alias_printed_name') IS NULL
 THEN RAISE EXCEPTION 'S3 own tournaments require S3 printed spellings on an explicit isolated restore or the release'; END IF;
 IF to_regclass('csdm.competition') IS NOT NULL THEN RAISE EXCEPTION 'S3 own tournaments already installed'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

CREATE TABLE csdm.competition (
 competition_id text PRIMARY KEY REFERENCES csdm.competition_state CHECK (competition_id ~ '^[a-z0-9][a-z0-9-]{2,62}$'),
 name text NOT NULL CHECK (name ~ '\S' AND length(name) <= 200),
 starts_on date NOT NULL, ends_on date NOT NULL CHECK (ends_on >= starts_on AND ends_on - starts_on <= 60),
 timezone text NOT NULL, event_id integer,
 created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), reason text NOT NULL CHECK (reason ~ '\S')
);
ALTER TABLE csdm.competition ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.competition FROM PUBLIC, anon, authenticated, service_role;

CREATE VIEW csdm.competition_any AS
 SELECT c.id, c.name, c.starts_on, c.ends_on, c.timezone, 'app'::text AS source FROM public.competitions c
 UNION ALL
 SELECT s.competition_id, s.name, s.starts_on, s.ends_on, s.timezone, 'engine' FROM csdm.competition s
 WHERE NOT EXISTS (SELECT 1 FROM public.competitions c WHERE c.id = s.competition_id);
REVOKE ALL ON csdm.competition_any FROM PUBLIC, anon, authenticated, service_role;

-- A tournament of the engine's own. The id is made from the name and the
-- year; a name the app or the engine already holds is refused.
CREATE FUNCTION csdm.add_competition(p_name text, p_starts date, p_ends date, p_timezone text, p_reason text, p_event integer DEFAULT NULL) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); cid text;
BEGIN
 IF coalesce(btrim(p_name),'') = '' OR coalesce(btrim(p_reason),'') = '' THEN RAISE EXCEPTION 'V01_BAD_SCOPE: a name and a reason are required'; END IF;
 IF p_starts IS NULL OR p_ends IS NULL OR p_ends < p_starts OR p_ends - p_starts > 60 THEN RAISE EXCEPTION 'V01_BAD_SCOPE: dates: the last day on or after the first, at most 60 days'; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_timezone) OR p_timezone !~ '/' THEN RAISE EXCEPTION 'V01_BAD_SCOPE: unknown time zone %', p_timezone; END IF;
 cid := left(btrim(regexp_replace(lower(p_name), '[^a-z0-9]+', '-', 'g'), '-'), 50);
 IF cid !~ ('-' || extract(year FROM p_starts)::text || '$') THEN cid := cid || '-' || extract(year FROM p_starts)::text; END IF;
 IF length(cid) < 3 THEN RAISE EXCEPTION 'V01_BAD_SCOPE: the name must contain letters or digits'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.competition_any WHERE id = cid) OR EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = cid) THEN
  RAISE EXCEPTION 'V01_BAD_SCOPE: a tournament % already exists', cid; END IF;
 INSERT INTO csdm.competition_state(competition_id) VALUES (cid);
 INSERT INTO csdm.competition(competition_id, name, starts_on, ends_on, timezone, event_id, created_by, reason)
 VALUES (cid, btrim(p_name), p_starts, p_ends, p_timezone, p_event, actor, p_reason);
 IF p_event IS NOT NULL THEN
  INSERT INTO csdm.registry_event_link(competition_id, event_id, reason) VALUES (cid, p_event, p_reason);
 END IF;
 INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
 VALUES (cid, actor, 'S3_COMPETITION_ADDED', jsonb_build_object('name', btrim(p_name), 'starts_on', p_starts, 'ends_on', p_ends, 'timezone', p_timezone, 'event_id', p_event, 'reason', p_reason));
 RETURN cid;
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
 SELECT timezone INTO tz FROM csdm.competition_any WHERE id = bt.competition_id;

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
    IF (csdm.name_key(off.name) <> csdm.name_key(o->>'raw_name')
        OR (o ? 'association' AND off.association_code IS NOT NULL AND off.association_code IS DISTINCT FROM o->>'association'))
    AND NOT csdm.alias_name_accepted(bt.competition_id, prov, v_raw, o->>'raw_name', o->>'association') THEN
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

CREATE OR REPLACE FUNCTION csdm.build_plan(p_batch uuid, p_base_revision bigint) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
 actor uuid := csdm.s3_actor(); bt record; cs record; res jsonb; tz text; venue uuid; venue_code text;
 c record; o jsonb; dec jsonb; v_kind text; dt date; tm time; is_table boolean; rcode text; dcode text; role text;
 slot int; off bigint; prov text; v_raw text; cur record; r record; payload jsonb; dig text; plan uuid;
 n_res int; res_id uuid; snap_n int; snap jsonb; warn_ids uuid[]; summary jsonb; loc jsonb; scope_dates date[];
BEGIN
 SELECT * INTO bt FROM csdm.import_batch WHERE id = p_batch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown batch %', p_batch; END IF;
 -- A reversal has no candidates; its plan is built from the revision it undoes (08-reverse.sql).
 IF bt.origin = 'reversal' THEN RETURN csdm.build_reversal_plan(p_batch, p_base_revision); END IF;
 IF bt.status NOT IN ('VALIDATING','PREVIEW_READY','WAITING_RESOLUTION','NORMALIZED','STALE') THEN RAISE EXCEPTION 'batch is % and cannot be planned', bt.status; END IF;
 SELECT * INTO cs FROM csdm.competition_state WHERE competition_id = bt.competition_id;
 -- A plan is a diff against one state; it is built against the current one.
 IF p_base_revision IS DISTINCT FROM cs.revision_no THEN
  RETURN jsonb_build_object('status', bt.status, 'code', 'V11_STALE_PLAN', 'message',
    format('base revision %s is not the competition''s current revision %s', p_base_revision, cs.revision_no));
 END IF;

 -- Resolution first, against the aliases and decisions as they are now.
 IF bt.status IN ('PREVIEW_READY','STALE') THEN UPDATE csdm.import_batch SET status = 'VALIDATING' WHERE id = p_batch; END IF;
 res := csdm.resolve_batch(p_batch);
 IF res->>'status' <> 'VALIDATING' THEN RETURN res; END IF;

 SELECT timezone INTO tz FROM csdm.competition_any WHERE id = bt.competition_id;
 SELECT id, code INTO venue, venue_code FROM csdm.venue WHERE competition_id = bt.competition_id AND is_placeholder ORDER BY code LIMIT 1;
 SELECT array_agg(x::date ORDER BY x) INTO scope_dates FROM jsonb_array_elements_text(bt.scope->'dates') x;

 IF to_regclass('pg_temp.s3_p_issue') IS NULL THEN
 CREATE TEMP TABLE s3_p_issue(key text PRIMARY KEY, code text, severity text, candidates text[], detail jsonb) ON COMMIT DROP;
 CREATE TEMP TABLE s3_p_res(code text PRIMARY KEY, op text, id uuid, kind text, label text, table_number int) ON COMMIT DROP;
 CREATE TEMP TABLE s3_p_duty(code text PRIMARY KEY, op text, id uuid, candidate text, after jsonb, before jsonb, evidence jsonb) ON COMMIT DROP;
 CREATE TEMP TABLE s3_p_asg(duty_code text, role_code text, role_slot int, op text, official_id bigint, replaces jsonb, candidate text, reference text,
   PRIMARY KEY (duty_code, role_code, role_slot)) ON COMMIT DROP;
 END IF;
 TRUNCATE s3_p_issue, s3_p_res, s3_p_duty, s3_p_asg;

 IF tz IS NULL THEN
  INSERT INTO s3_p_issue VALUES ('zone','V06_INVALID_TIME','blocker','{}','{"message":"the competition has no time zone"}');
 END IF;
 IF venue IS NULL THEN venue_code := 'placeholder'; END IF;

 FOR c IN SELECT candidate_key, entity_kind, assertion FROM csdm.candidate WHERE batch_id = p_batch ORDER BY candidate_key LOOP
  dec := csdm.candidate_decision(p_batch, c.candidate_key);
  CONTINUE WHEN dec = '{"action":"exclude"}'::jsonb;
  IF c.entity_kind <> 'assignment' THEN
   INSERT INTO s3_p_issue VALUES ('kind:'||c.entity_kind, 'V02_UNKNOWN_FORMAT', 'blocker', ARRAY[c.candidate_key],
     jsonb_build_object('message', 'the engine does not yet write '||c.entity_kind||' candidates'))
   ON CONFLICT (key) DO UPDATE SET candidates = s3_p_issue.candidates || EXCLUDED.candidates;
   CONTINUE;
  END IF;
  is_table := c.assertion->'identity'->>'resource_kind' = 'resource' AND c.assertion->'identity' ? 'resource_number';
  v_kind := coalesce(c.assertion->'identity'->>'duty_kind', CASE WHEN dec->>'action' = 'classify' THEN dec->>'duty_kind' END);
  IF NOT is_table AND v_kind IS NULL THEN
   SELECT m.duty_kind INTO v_kind FROM csdm.duty_label_map m JOIN csdm.source_document sd ON sd.issuer = m.issuer
    JOIN csdm.batch_document bd ON bd.document_id = sd.id AND bd.batch_id = p_batch AND bd.local_id = c.assertion->'evidence'->'identity'->0->>'document'
    WHERE m.competition_id = bt.competition_id AND m.raw_label = c.assertion->'identity'->>'resource_label';
  END IF;
  dt := coalesce((c.assertion->'identity'->>'local_date')::date, CASE WHEN cardinality(scope_dates) = 1 THEN scope_dates[1] END);
  tm := (c.assertion->'identity'->>'local_time')::time;
  rcode := csdm.resource_code_of(c.assertion->'identity', v_kind);
  dcode := 'duty:'||dt||':'||coalesce(to_char(tm,'HH24:MI'),'untimed')||':'||rcode;
  loc := c.assertion->'evidence'->'identity'->0;

  -- The resource: an existing one with that table number or code, else a new
  -- one on the competition's placeholder venue (§2.3).
  IF NOT EXISTS (SELECT 1 FROM s3_p_res WHERE code = rcode) THEN
   IF is_table THEN
    SELECT count(*), min(id::text)::uuid INTO n_res, res_id FROM csdm.resource
     WHERE competition_id = bt.competition_id AND kind = 'table' AND table_number = (c.assertion->'identity'->>'resource_number')::int;
   ELSE
    SELECT count(*), min(id::text)::uuid INTO n_res, res_id FROM csdm.resource WHERE competition_id = bt.competition_id AND code = rcode;
   END IF;
   IF n_res > 1 THEN
    INSERT INTO s3_p_issue VALUES ('resource:'||rcode, 'V04_ID_AMBIGUOUS', 'blocker', ARRAY[c.candidate_key],
      jsonb_build_object('message','more than one resource matches '||rcode)) ON CONFLICT (key) DO NOTHING;
   END IF;
   INSERT INTO s3_p_res VALUES (rcode, CASE WHEN n_res = 0 THEN 'create' ELSE 'none' END, CASE WHEN n_res = 1 THEN res_id END,
     csdm.resource_kind_of(v_kind, is_table), coalesce(c.assertion->'identity'->>'resource_label', rcode),
     CASE WHEN is_table THEN (c.assertion->'identity'->>'resource_number')::int END);
  END IF;

  -- The duty block (§2.2): who stands at this resource at this time. Two cells
  -- for one block is a document contradicting itself.
  IF EXISTS (SELECT 1 FROM s3_p_duty WHERE code = dcode) THEN
   INSERT INTO s3_p_issue VALUES ('slot:'||dcode, 'V07_SLOT_CONFLICT', 'blocker',
     ARRAY[(SELECT candidate FROM s3_p_duty WHERE code = dcode), c.candidate_key],
     jsonb_build_object('message', 'two crews for one resource at one time', 'duty', dcode))
   ON CONFLICT (key) DO UPDATE SET candidates = s3_p_issue.candidates || EXCLUDED.candidates;
   CONTINUE;
  END IF;
  INSERT INTO s3_p_duty(code, candidate, after, evidence) VALUES (dcode, c.candidate_key,
   jsonb_build_object('duty_kind', CASE WHEN is_table THEN 'table_crew' ELSE v_kind END, 'local_date', dt,
     'local_time', to_char(tm,'HH24:MI:SS'), 'timezone', CASE WHEN tm IS NOT NULL THEN tz END,
     'starts_at', CASE WHEN tm IS NOT NULL AND tz IS NOT NULL THEN to_char(timezone(tz, dt + tm) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"') END,
     'resource_code', rcode, 'status', 'planned'),
   -- §6.4: how the time was learned stays with the evidence of the time field.
   jsonb_build_object('identity', c.assertion->'evidence'->'identity', 'officials', c.assertion->'evidence'->'officials',
     'local_time_source', c.assertion->'identity'->'local_time_source'));

  -- The crew: one assignment per official, slot by order within the role.
  FOR o IN SELECT * FROM jsonb_array_elements(coalesce(c.assertion->'fields'->'officials'->'value','[]')) LOOP
   role := csdm.role_of(o->>'role_code', v_kind);
   IF o ? 'reference' THEN prov := 'printed_ref'; v_raw := o->>'reference';
   ELSIF o ? 'raw_name' THEN prov := 'printed_name'; v_raw := csdm.norm_name(o->>'raw_name') || coalesce(' ('||(o->>'association')||')','');
   ELSE v_raw := NULL; END IF;
   off := CASE WHEN v_raw IS NOT NULL THEN csdm.alias_official(bt.competition_id, prov, v_raw, dt) END;
   IF off IS NULL OR role IS NULL THEN
    INSERT INTO s3_p_issue VALUES ('who:'||c.candidate_key, 'V05_REF_MISSING', 'blocker', ARRAY[c.candidate_key],
      jsonb_build_object('message','an official of this cell cannot be identified or has no role')) ON CONFLICT (key) DO NOTHING;
    CONTINUE;
   END IF;
   SELECT coalesce(max(role_slot),0) + 1 INTO slot FROM s3_p_asg WHERE duty_code = dcode AND role_code = role;
   IF EXISTS (SELECT 1 FROM s3_p_asg WHERE duty_code = dcode AND official_id = off) THEN
    INSERT INTO s3_p_issue VALUES ('twice:'||dcode||':'||off, 'V19_ROLE_CARDINALITY', 'blocker', ARRAY[c.candidate_key],
      jsonb_build_object('message','the same official appears twice in one crew', 'official_id', off)) ON CONFLICT (key) DO NOTHING;
   END IF;
   INSERT INTO s3_p_asg(duty_code, role_code, role_slot, official_id, candidate, reference) VALUES (dcode, role, slot, off, c.candidate_key, v_raw);
  END LOOP;
 END LOOP;

 -- Against the current state: create, update, replace, or nothing.
 FOR r IN SELECT * FROM s3_p_duty LOOP
  SELECT d.*, re.code AS resource_code INTO cur FROM csdm.duty_block d LEFT JOIN csdm.resource re ON re.id = d.resource_id
   WHERE d.competition_id = bt.competition_id AND d.code = r.code;
  IF NOT FOUND THEN
   UPDATE s3_p_duty SET op = 'create' WHERE code = r.code;
  ELSE
   UPDATE s3_p_duty SET id = cur.id, before = jsonb_build_object('duty_kind', cur.duty_kind, 'local_date', cur.local_date,
     'local_time', to_char(cur.local_time,'HH24:MI:SS'), 'timezone', cur.timezone,
     'starts_at', to_char(cur.starts_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),
     -- the same resource under the plan's own key, so that a reused legacy table compares equal
     'resource_code', coalesce((SELECT x.code FROM s3_p_res x WHERE x.id = cur.resource_id), cur.resource_code), 'status', cur.status)
   WHERE code = r.code;
   UPDATE s3_p_duty SET op = CASE WHEN before = after THEN 'none' ELSE 'update' END WHERE code = r.code;
  END IF;
 END LOOP;
 FOR r IN SELECT a.*, d.id AS duty_id FROM s3_p_asg a JOIN s3_p_duty d ON d.code = a.duty_code LOOP
  SELECT * INTO cur FROM csdm.assignment WHERE competition_id = bt.competition_id AND target_duty_id = r.duty_id
   AND role_code = r.role_code AND role_slot = r.role_slot AND status IN ('planned','confirmed');
  IF r.duty_id IS NULL OR NOT FOUND THEN
   UPDATE s3_p_asg SET op = 'create' WHERE duty_code = r.duty_code AND role_code = r.role_code AND role_slot = r.role_slot;
  ELSIF cur.official_id = r.official_id THEN
   UPDATE s3_p_asg SET op = 'none' WHERE duty_code = r.duty_code AND role_code = r.role_code AND role_slot = r.role_slot;
  ELSE
   UPDATE s3_p_asg SET op = 'replace', replaces = jsonb_build_object('id', cur.id, 'official_id', cur.official_id, 'status', cur.status)
   WHERE duty_code = r.duty_code AND role_code = r.role_code AND role_slot = r.role_slot;
  END IF;
 END LOOP;

 -- V08: one official in two places at once. Within the plan, and against
 -- duty blocks already held that this plan does not touch.
 INSERT INTO s3_p_issue
 SELECT 'busy:'||a.official_id||':'||(d.after->>'local_date')||':'||(d.after->>'local_time'), 'V08_DUTY_CONFLICT', 'blocker',
        array_agg(DISTINCT a.candidate ORDER BY a.candidate),
        jsonb_build_object('official_id', a.official_id, 'local_date', d.after->>'local_date', 'local_time', d.after->>'local_time',
          'duties', jsonb_agg(DISTINCT a.duty_code))
 FROM s3_p_asg a JOIN s3_p_duty d ON d.code = a.duty_code
 WHERE d.after->>'local_time' IS NOT NULL
 GROUP BY a.official_id, d.after->>'local_date', d.after->>'local_time' HAVING count(DISTINCT a.duty_code) > 1
 ON CONFLICT (key) DO NOTHING;
 -- §4 SNAPSHOT: within the declared dates, a duty block an earlier document
 -- asserted and this one does not is a proposed cancellation. Each is named
 -- with the document that asserted it.
 snap_n := 0; snap := '[]';
 IF bt.coverage_mode = 'SNAPSHOT' THEN
  WITH gone AS (
   SELECT db.id, db.code, db.local_date,
    (SELECT jsonb_build_object('document', sd.original_name, 'received_at', to_char(sd.received_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'revision', ed.revision_no)
     FROM csdm.entity_delta ed JOIN csdm.revision rv ON rv.competition_id = ed.competition_id AND rv.revision_no = ed.revision_no
     JOIN csdm.batch_document bd ON bd.batch_id = rv.batch_id JOIN csdm.source_document sd ON sd.id = bd.document_id
     WHERE ed.competition_id = db.competition_id AND ed.entity_kind = 'duty_block' AND ed.entity_id = db.id AND ed.operation = 'create'
     ORDER BY sd.original_name LIMIT 1) AS source,
    (SELECT jsonb_agg(jsonb_build_object('id', x.id, 'official_id', x.official_id, 'role_code', x.role_code, 'role_slot', x.role_slot, 'status', x.status) ORDER BY x.role_code, x.role_slot)
     FROM csdm.assignment x WHERE x.target_duty_id = db.id AND x.status IN ('planned','confirmed')) AS crew
   FROM csdm.duty_block db
   WHERE db.competition_id = bt.competition_id AND db.status <> 'cancelled' AND db.code LIKE 'duty:%'
     AND (bt.scope ? 'all_dates' OR db.local_date = ANY(scope_dates))
     AND db.code NOT IN (SELECT code FROM s3_p_duty))
  SELECT count(*), coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'local_date', local_date, 'source', source, 'crew', coalesce(crew,'[]')) ORDER BY code), '[]')
  INTO snap_n, snap FROM gone;
  IF snap_n > 0 THEN
   INSERT INTO s3_p_issue VALUES ('snapshot-cancel', 'V16_EXPLICIT_CANCELLATION', 'warning', '{}',
    jsonb_build_object('count', snap_n, 'scope', bt.scope,
      'message', (SELECT string_agg(format('%s duties on %s would be cancelled; they were asserted by "%s", received on %s', n, d, doc, rcv), '. ' ORDER BY d, doc)
                  FROM (SELECT x->>'local_date' d, x->'source'->>'document' doc, left(x->'source'->>'received_at',10) rcv, count(*) n
                        FROM jsonb_array_elements(snap) x GROUP BY 1,2,3) z),
      'duties', snap));
  END IF;
 END IF;

 -- V08 against duty blocks already held, except those this plan cancels.
 INSERT INTO s3_p_issue
 SELECT 'busy-held:'||a.official_id||':'||db.code, 'V08_DUTY_CONFLICT', 'blocker', array_agg(DISTINCT a.candidate),
        jsonb_build_object('official_id', a.official_id, 'held_duty', db.code, 'planned_duty', min(a.duty_code))
 FROM s3_p_asg a JOIN s3_p_duty d ON d.code = a.duty_code
 JOIN csdm.duty_block db ON db.competition_id = bt.competition_id AND db.status <> 'cancelled' AND db.local_date = (d.after->>'local_date')::date
   AND db.local_time = (d.after->>'local_time')::time AND db.code NOT IN (SELECT code FROM s3_p_duty)
   -- a block this plan cancels no longer holds anyone
   AND db.id NOT IN (SELECT (z->>'id')::uuid FROM jsonb_array_elements(snap) z)
 JOIN csdm.assignment x ON x.target_duty_id = db.id AND x.official_id = a.official_id AND x.status IN ('planned','confirmed')
 GROUP BY a.official_id, db.code ON CONFLICT (key) DO NOTHING;

 -- Sync the plan's own issues: same key, same row; gone, closed.
 UPDATE s3_p_issue SET detail = detail || jsonb_build_object('origin','plan','key',key,'candidates',to_jsonb(candidates))
 WHERE true;  -- every row; safeupdate refuses an UPDATE without WHERE
 UPDATE csdm.import_issue i SET code = q.code, severity = q.severity, detail = q.detail
 FROM s3_p_issue q WHERE i.batch_id = p_batch AND i.resolved_at IS NULL AND i.detail->>'origin' = 'plan' AND i.detail->>'key' = q.key;
 INSERT INTO csdm.import_issue(competition_id, batch_id, candidate_key, code, severity, detail)
 SELECT bt.competition_id, p_batch, CASE WHEN cardinality(q.candidates) = 1 THEN q.candidates[1] END, q.code, q.severity, q.detail
 FROM s3_p_issue q WHERE NOT EXISTS (SELECT 1 FROM csdm.import_issue i WHERE i.batch_id = p_batch AND i.resolved_at IS NULL
   AND i.detail->>'origin' = 'plan' AND i.detail->>'key' = q.key);
 UPDATE csdm.import_issue i SET resolved_at = now(), resolved_by = actor, reason = 'resolved: no longer arises when the plan is rebuilt'
 WHERE i.batch_id = p_batch AND i.resolved_at IS NULL AND i.detail->>'origin' = 'plan' AND NOT EXISTS (SELECT 1 FROM s3_p_issue q WHERE q.key = i.detail->>'key');

 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'blocker') THEN
  UPDATE csdm.import_batch SET status = 'WAITING_RESOLUTION' WHERE id = p_batch;
  summary := jsonb_build_object('status','WAITING_RESOLUTION','batch_id',p_batch,'blockers',
    (SELECT jsonb_object_agg(code, n) FROM (SELECT code, count(*) n FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'blocker' GROUP BY code) z));
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (bt.competition_id, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','VALIDATING','to','WAITING_RESOLUTION','summary',summary));
  RETURN summary;
 END IF;

 SELECT coalesce(array_agg(id ORDER BY id), '{}') INTO warn_ids FROM csdm.import_issue
  WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'warning';

 payload := jsonb_build_object(
  'batch_id', p_batch, 'competition_id', bt.competition_id, 'base_revision', cs.revision_no, 'permission_epoch', cs.permission_epoch,
  'coverage_mode', bt.coverage_mode, 'scope', bt.scope, 'venue', jsonb_build_object('id', venue, 'code', venue_code, 'create', venue IS NULL),
  'resources', (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.code), '[]') FROM s3_p_res x),
  'duty_blocks', (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.code), '[]') FROM s3_p_duty x),
  'assignments', (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.duty_code, x.role_code, x.role_slot), '[]') FROM s3_p_asg x),
  'cancellations', snap,
  'warnings', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'detail', detail - 'candidates') ORDER BY id), '[]')
               FROM csdm.import_issue WHERE id = ANY(warn_ids)),
  'counts', jsonb_build_object(
    'resources_created', (SELECT count(*) FROM s3_p_res WHERE op = 'create'),
    'duty_blocks_created', (SELECT count(*) FROM s3_p_duty WHERE op = 'create'),
    'duty_blocks_updated', (SELECT count(*) FROM s3_p_duty WHERE op = 'update'),
    'duty_blocks_unchanged', (SELECT count(*) FROM s3_p_duty WHERE op = 'none'),
    'duty_blocks_cancelled', snap_n,
    'assignments_created', (SELECT count(*) FROM s3_p_asg WHERE op = 'create'),
    'assignments_replaced', (SELECT count(*) FROM s3_p_asg WHERE op = 'replace'),
    'assignments_unchanged', (SELECT count(*) FROM s3_p_asg WHERE op = 'none'),
    'assignments_cancelled', (SELECT coalesce(sum(jsonb_array_length(x->'crew')),0) FROM jsonb_array_elements(snap) x)));
 dig := csdm.plan_digest(payload);

 -- The same inputs give the same plan: hand back the live one, if it is the
 -- batch's latest. After a different plan, the same digest is a new row, so
 -- "latest" always means what the person last saw.
 SELECT id INTO plan FROM (SELECT id, digest, expires_at FROM csdm.import_plan WHERE batch_id = p_batch ORDER BY created_at DESC, id DESC LIMIT 1) l
  WHERE l.digest = dig AND l.expires_at > now();
 IF plan IS NULL THEN
  INSERT INTO csdm.import_plan(competition_id, batch_id, base_revision, digest, plan_payload, permission_epoch, created_at, expires_at)
  VALUES (bt.competition_id, p_batch, cs.revision_no, dig, payload, cs.permission_epoch, clock_timestamp(), clock_timestamp() + interval '24 hours')
  RETURNING id INTO plan;
 END IF;
 UPDATE csdm.import_batch SET status = 'PREVIEW_READY' WHERE id = p_batch;
 summary := jsonb_build_object('status','PREVIEW_READY','batch_id',p_batch,'plan_id',plan,'digest',dig,'counts',payload->'counts',
   'warnings', jsonb_array_length(payload->'warnings'), 'no_change',
   (payload->'counts'->>'resources_created')::int + (payload->'counts'->>'duty_blocks_created')::int + (payload->'counts'->>'duty_blocks_updated')::int
   + (payload->'counts'->>'duty_blocks_cancelled')::int + (payload->'counts'->>'assignments_created')::int + (payload->'counts'->>'assignments_replaced')::int = 0);
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (bt.competition_id, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','VALIDATING','to','PREVIEW_READY','plan_id',plan,'digest',dig));
 RETURN summary;
END $$;

CREATE OR REPLACE FUNCTION csdm.commit_plan(p_plan uuid, p_digest text, p_key uuid) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
 actor uuid := csdm.s3_actor(); p record; cs record; bt record; ap record; rc record; req text; rev bigint; venue uuid;
 x jsonb; y jsonb; rid uuid; did uuid; aid uuid; cur record; doc uuid; dmap jsonb := '{}'; rmap jsonb := '{}';
 n_changes int; resp jsonb; cand jsonb; after jsonb; loc jsonb; why text;
BEGIN
 SELECT * INTO p FROM csdm.import_plan WHERE id = p_plan;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown plan %', p_plan; END IF;
 req := encode(sha256(convert_to(jsonb_build_object('plan_id', p_plan, 'digest', p_digest)::text, 'UTF8')), 'hex');

 -- §3: the lock, taken here only, for the length of the write.
 SELECT * INTO cs FROM csdm.competition_state WHERE competition_id = p.competition_id FOR UPDATE;

 -- Idempotency, inside the lock so two retries cannot both pass it.
 SELECT * INTO rc FROM csdm.commit_receipt WHERE competition_id = p.competition_id AND idempotency_key = p_key;
 IF FOUND THEN
  IF rc.request_digest <> req THEN RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: this key was used for a different request'; END IF;
  RETURN rc.response || jsonb_build_object('replayed', true);
 END IF;
 SELECT * INTO rc FROM csdm.commit_receipt WHERE competition_id = p.competition_id AND plan_id = p_plan;
 IF FOUND THEN RETURN rc.response || jsonb_build_object('replayed', true); END IF;

 -- The world must be the one the person approved.
 why := CASE
  WHEN p_digest IS DISTINCT FROM p.digest THEN 'digest does not match the plan'
  WHEN cs.revision_no <> p.base_revision THEN format('the competition is at revision %s, the plan was built at %s', cs.revision_no, p.base_revision)
  WHEN cs.permission_epoch <> p.permission_epoch THEN 'permissions changed since the plan was built'
  WHEN p.expires_at <= now() THEN 'plan expired' END;
 SELECT * INTO bt FROM csdm.import_batch WHERE id = p.batch_id FOR UPDATE;
 SELECT * INTO ap FROM csdm.approval WHERE plan_id = p_plan AND expires_at > now() ORDER BY approved_at DESC LIMIT 1;
 IF why IS NULL AND (ap.id IS NULL OR bt.status <> 'APPROVED') THEN why := 'the plan has no standing approval'; END IF;
 IF why IS NULL AND EXISTS (SELECT 1 FROM csdm.import_plan WHERE batch_id = p.batch_id AND created_at > p.created_at AND digest <> p.digest) THEN
  why := 'a newer plan exists for this batch';
 END IF;
 IF why IS NOT NULL THEN
  -- When the world moved, the approval no longer describes it: the batch is
  -- STALE and must be planned and approved again. A missing approval is not
  -- staleness; the batch keeps its place.
  IF why <> 'the plan has no standing approval' AND bt.status IN ('APPROVED','PREVIEW_READY') THEN
   UPDATE csdm.import_batch SET status = 'STALE' WHERE id = p.batch_id;
   INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
   VALUES (p.competition_id, p.batch_id, actor, 'S3_BATCH_STATUS', jsonb_build_object('from', bt.status, 'to', 'STALE', 'because', why));
  END IF;
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (p.competition_id, p.batch_id, actor, 'S3_COMMIT_REFUSED', jsonb_build_object('plan_id', p_plan, 'code', 'V11_STALE_PLAN', 'message', why));
  RETURN jsonb_build_object('status','REFUSED','code','V11_STALE_PLAN','message',why);
 END IF;
 UPDATE csdm.import_batch SET status = 'COMMITTING' WHERE id = p.batch_id;

 n_changes := CASE WHEN p.plan_payload->>'kind' = 'reversal' THEN jsonb_array_length(p.plan_payload->'operations') ELSE
     (p.plan_payload->'counts'->>'resources_created')::int + (p.plan_payload->'counts'->>'duty_blocks_created')::int
   + (p.plan_payload->'counts'->>'duty_blocks_updated')::int + (p.plan_payload->'counts'->>'duty_blocks_cancelled')::int
   + (p.plan_payload->'counts'->>'assignments_created')::int + (p.plan_payload->'counts'->>'assignments_replaced')::int
   + (p.plan_payload->'counts'->>'assignments_cancelled')::int END;

 -- An empty diff is NO_CHANGE: a receipt, no revision.
 IF n_changes = 0 THEN
  resp := jsonb_build_object('status','NO_CHANGE','plan_id',p_plan,'revision_no',cs.revision_no,'batch_id',p.batch_id);
  INSERT INTO csdm.commit_receipt(competition_id, idempotency_key, request_digest, plan_id, approval_id, revision_no, result, response)
  VALUES (p.competition_id, p_key, req, p_plan, ap.id, NULL, 'NO_CHANGE', resp);
  UPDATE csdm.import_batch SET status = 'NO_CHANGE' WHERE id = p.batch_id;
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (p.competition_id, p.batch_id, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','APPROVED','to','NO_CHANGE','plan_id',p_plan));
  RETURN resp;
 END IF;

 rev := cs.revision_no + 1;
 INSERT INTO csdm.revision(competition_id, revision_no, parent_revision_no, plan_id, batch_id, actor_id, reason)
 VALUES (p.competition_id, rev, cs.revision_no, p_plan, p.batch_id, actor, CASE WHEN p.plan_payload->>'kind' = 'reversal'
   THEN format('reversal of revision %s: %s', p.plan_payload->>'reverses_revision', p.plan_payload->>'reason')
   ELSE 'import of '||(SELECT string_agg(sd.original_name, ', ' ORDER BY sd.original_name) FROM csdm.batch_document bd
     JOIN csdm.source_document sd ON sd.id = bd.document_id WHERE bd.batch_id = p.batch_id) END);

 -- A reversal writes its own operations (08-reverse.sql) and nothing else.
 IF p.plan_payload->>'kind' = 'reversal' THEN
  PERFORM csdm.s3_apply_reversal(p_plan, rev, actor);
 ELSE

 -- The venue: the competition's placeholder, created if it has none.
 venue := (p.plan_payload->'venue'->>'id')::uuid;
 IF venue IS NULL THEN
  INSERT INTO csdm.venue(competition_id, code, label, timezone, is_placeholder)
  VALUES (p.competition_id, 'placeholder', 'Venue not named by any document', (SELECT timezone FROM csdm.competition_any WHERE id = p.competition_id), true)
  RETURNING id INTO venue;
  PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'venue', venue, 'create', NULL,
    jsonb_build_object('code','placeholder','is_placeholder',true), '{}', NULL, NULL, NULL, NULL, 'no schedule names its venue (S3 §2.3)');
 END IF;

 -- Resources.
 FOR x IN SELECT * FROM jsonb_array_elements(p.plan_payload->'resources') LOOP
  IF x->>'op' = 'create' THEN
   INSERT INTO csdm.resource(competition_id, venue_id, code, label, kind, table_number)
   VALUES (p.competition_id, venue, x->>'code', x->>'label', x->>'kind', (x->>'table_number')::int) RETURNING id INTO rid;
   PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'resource', rid, 'create', NULL,
     jsonb_build_object('code', x->>'code', 'label', x->>'label', 'kind', x->>'kind', 'table_number', (x->>'table_number')::int),
     '{}', NULL, NULL, NULL, NULL, 'resource named by a column heading (S3 §2.3)');
  ELSE rid := (x->>'id')::uuid; END IF;
  rmap := rmap || jsonb_build_object(x->>'code', rid);
 END LOOP;

 -- Duty blocks: what the document printed, with where it printed it.
 FOR x IN SELECT * FROM jsonb_array_elements(p.plan_payload->'duty_blocks') LOOP
  after := (x->'after') - 'resource_code' || jsonb_build_object('code', x->>'code', 'resource_id', rmap->>(x->'after'->>'resource_code'));
  loc := x->'evidence'->'identity'->0;
  SELECT bd.document_id INTO doc FROM csdm.batch_document bd WHERE bd.batch_id = p.batch_id AND bd.local_id = loc->>'document';
  IF x->>'op' = 'create' THEN
   IF EXISTS (SELECT 1 FROM csdm.duty_block WHERE competition_id = p.competition_id AND code = x->>'code') THEN
    RAISE EXCEPTION 'V11_STALE_PLAN: duty block % appeared since the plan was built', x->>'code';
   END IF;
   INSERT INTO csdm.duty_block(competition_id, code, duty_kind, local_date, local_time, timezone, starts_at, resource_id, status)
   VALUES (p.competition_id, x->>'code', after->>'duty_kind', (after->>'local_date')::date, (after->>'local_time')::time, after->>'timezone',
           (after->>'starts_at')::timestamptz, (after->>'resource_id')::uuid, 'planned') RETURNING id INTO did;
   PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'duty_block', did, 'create', NULL, after,
     ARRAY['duty_kind','local_date','local_time','resource_id'], doc, x->>'candidate', loc,
     jsonb_build_object('local_time_source', x->'evidence'->'local_time_source'), 'zone from the competition; instant from date, clock and zone; code from the plan');
  ELSIF x->>'op' = 'update' THEN
   did := (x->>'id')::uuid;
   SELECT * INTO cur FROM csdm.duty_block WHERE id = did FOR UPDATE;
   UPDATE csdm.duty_block SET duty_kind = after->>'duty_kind', local_date = (after->>'local_date')::date, local_time = (after->>'local_time')::time,
     timezone = after->>'timezone', starts_at = (after->>'starts_at')::timestamptz, resource_id = (after->>'resource_id')::uuid, status = 'planned'
   WHERE id = did;
   PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'duty_block', did, 'update',
     (x->'before') || jsonb_build_object('code', cur.code, 'resource_id', cur.resource_id), after,
     ARRAY['duty_kind','local_date','local_time','resource_id'], doc, x->>'candidate', loc,
     jsonb_build_object('local_time_source', x->'evidence'->'local_time_source'), 'zone from the competition; instant from date, clock and zone');
  ELSE did := (x->>'id')::uuid; END IF;
  dmap := dmap || jsonb_build_object(x->>'code', jsonb_build_object('id', did, 'document', doc, 'locator', x->'evidence'->'officials'->0, 'candidate', x->>'candidate'));
 END LOOP;

 -- Assignments: create, or replace (the old one kept as replaced).
 FOR x IN SELECT * FROM jsonb_array_elements(p.plan_payload->'assignments') WHERE value->>'op' IN ('create','replace') LOOP
  y := dmap->(x->>'duty_code');
  IF x->>'op' = 'replace' THEN
   SELECT * INTO cur FROM csdm.assignment WHERE id = (x->'replaces'->>'id')::uuid FOR UPDATE;
   IF cur.status NOT IN ('planned','confirmed') OR cur.official_id <> (x->'replaces'->>'official_id')::bigint THEN
    RAISE EXCEPTION 'V11_STALE_PLAN: assignment % changed since the plan was built', cur.id;
   END IF;
   UPDATE csdm.assignment SET status = 'replaced' WHERE id = cur.id;
   PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'assignment', cur.id, 'update',
     jsonb_build_object('status', cur.status, 'official_id', cur.official_id), jsonb_build_object('status', 'replaced', 'official_id', cur.official_id),
     '{}', NULL, x->>'candidate', NULL, NULL, 'replaced by the crew this document states for the same role and slot');
  END IF;
  INSERT INTO csdm.assignment(competition_id, official_id, role_code, target_duty_id, role_slot, status)
  VALUES (p.competition_id, (x->>'official_id')::bigint, x->>'role_code', (y->>'id')::uuid, (x->>'role_slot')::int, 'planned') RETURNING id INTO aid;
  PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'assignment', aid, 'create', NULL,
    jsonb_build_object('official_id', (x->>'official_id')::bigint, 'role_code', x->>'role_code', 'role_slot', (x->>'role_slot')::int,
      'target_duty_id', y->>'id', 'status', 'planned'),
    ARRAY['official_id','role_code','role_slot'], (y->>'document')::uuid, x->>'candidate', y->'locator',
    jsonb_build_object('reference', x->>'reference', 'resolved_through', 'approved alias'), 'target duty block and initial status');
 END LOOP;

 -- SNAPSHOT cancellations, as approved: the block and its crew. Nothing deleted.
 FOR x IN SELECT * FROM jsonb_array_elements(p.plan_payload->'cancellations') LOOP
  SELECT * INTO cur FROM csdm.duty_block WHERE id = (x->>'id')::uuid FOR UPDATE;
  IF cur.status = 'cancelled' THEN RAISE EXCEPTION 'V11_STALE_PLAN: duty block % already cancelled', cur.code; END IF;
  UPDATE csdm.duty_block SET status = 'cancelled' WHERE id = cur.id;
  PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'duty_block', cur.id, 'cancel',
    jsonb_build_object('status', cur.status), jsonb_build_object('status', 'cancelled'), '{}', NULL, NULL, NULL, NULL,
    'absent from a SNAPSHOT document whose declared scope covers it; cancellation acknowledged at approval');
  FOR y IN SELECT * FROM jsonb_array_elements(x->'crew') LOOP
   UPDATE csdm.assignment SET status = 'cancelled' WHERE id = (y->>'id')::uuid AND status IN ('planned','confirmed');
   IF NOT FOUND THEN RAISE EXCEPTION 'V11_STALE_PLAN: assignment % changed since the plan was built', y->>'id'; END IF;
   PERFORM csdm.s3_write_delta(p.competition_id, rev, p.batch_id, 'assignment', (y->>'id')::uuid, 'cancel',
     jsonb_build_object('status', y->>'status'), jsonb_build_object('status', 'cancelled'), '{}', NULL, NULL, NULL, NULL,
     'crew of a duty block cancelled by a SNAPSHOT document');
  END LOOP;
 END LOOP;

 END IF;

 UPDATE csdm.competition_state SET revision_no = rev WHERE competition_id = p.competition_id;
 resp := jsonb_build_object('status','COMMITTED','plan_id',p_plan,'revision_no',rev,'batch_id',p.batch_id,'counts',p.plan_payload->'counts');
 INSERT INTO csdm.commit_receipt(competition_id, idempotency_key, request_digest, plan_id, approval_id, revision_no, result, response)
 VALUES (p.competition_id, p_key, req, p_plan, ap.id, rev, 'COMMITTED', resp);
 UPDATE csdm.import_batch SET status = 'COMMITTED' WHERE id = p.batch_id;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (p.competition_id, p.batch_id, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','APPROVED','to','COMMITTED','plan_id',p_plan,'revision_no',rev));
 RETURN resp;
END $$;

CREATE OR REPLACE FUNCTION csdm_api.retention_plan(p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE admins text[];
BEGIN
 SELECT array_agg(DISTINCT u.email ORDER BY u.email) INTO admins
 FROM public.profiles p JOIN auth.users u ON u.id = p.user_id WHERE p.role = 'admin' AND u.email IS NOT NULL;
 RETURN jsonb_build_object('now', p_now, 'recipients', coalesce(to_jsonb(admins), '[]'),
  'notify', (SELECT coalesce(jsonb_agg(jsonb_build_object('competition_id', c.id, 'name', c.name, 'ends_on', c.ends_on, 'timezone', c.timezone,
        'due_at', csdm.retention_due(c.ends_on, c.timezone), 'files', l.files) ORDER BY c.id), '[]')
     FROM csdm.competition_any c JOIN LATERAL (SELECT count(DISTINCT object_key) AS files FROM csdm.upload WHERE competition_id = c.id) l ON l.files > 0
     WHERE p_now >= csdm.retention_due(c.ends_on, c.timezone) - interval '1 day'
       AND NOT EXISTS (SELECT 1 FROM csdm.retention_notice n WHERE n.competition_id = c.id AND n.deleted_at IS NULL)),
  'delete', (SELECT coalesce(jsonb_agg(jsonb_build_object('competition_id', n.competition_id, 'notice_id', n.id,
        'object_keys', (SELECT jsonb_agg(DISTINCT object_key) FROM csdm.upload WHERE competition_id = n.competition_id)) ORDER BY n.competition_id), '[]')
     FROM csdm.retention_notice n
     WHERE n.deleted_at IS NULL AND p_now >= greatest(n.due_at, n.notified_at + interval '1 day')
       AND EXISTS (SELECT 1 FROM csdm.upload WHERE competition_id = n.competition_id)));
END $$;

CREATE OR REPLACE FUNCTION csdm_api.retention_notified(p_competition text, p_recipients text[], p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE c record; id uuid;
BEGIN
 SELECT * INTO c FROM csdm.competition_any c2 WHERE c2.id = p_competition;
 INSERT INTO csdm.retention_notice(competition_id, due_at, notified_at, recipients)
 VALUES (p_competition, csdm.retention_due(c.ends_on, c.timezone), p_now, p_recipients)
 ON CONFLICT (competition_id) WHERE deleted_at IS NULL DO NOTHING RETURNING retention_notice.id INTO id;
 IF id IS NOT NULL THEN
  INSERT INTO csdm.audit_event(competition_id, event_type, detail)
  VALUES (p_competition, 'S3_RETENTION_NOTIFIED', jsonb_build_object('notice_id', id, 'recipients', cardinality(p_recipients), 'due_at', csdm.retention_due(c.ends_on, c.timezone)));
 END IF;
 RETURN jsonb_build_object('notice_id', id);
END $$;

CREATE FUNCTION csdm_api.competitions() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
 PERFORM csdm_api.gate();
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'starts_on', c.starts_on, 'ends_on', c.ends_on,
   'timezone', c.timezone, 'source', c.source) ORDER BY c.starts_on DESC, c.id), '[]') FROM csdm.competition_any c);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('competitions', SQLSTATE, SQLERRM); END $$;
CREATE FUNCTION csdm_api.add_competition(name text, starts_on date, ends_on date, timezone text, reason text, event_id integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN jsonb_build_object('status','ADDED','id', csdm.add_competition(name, starts_on, ends_on, timezone, reason, event_id));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('add_competition', SQLSTATE, SQLERRM); END $$;
REVOKE ALL ON FUNCTION csdm_api.competitions(), csdm_api.add_competition(text,date,date,text,text,integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.competitions(), csdm_api.add_competition(text,date,date,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION csdm.add_competition(text,date,date,text,text,integer) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
