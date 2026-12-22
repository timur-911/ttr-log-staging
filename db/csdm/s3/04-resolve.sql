-- S3 §1 "Resolve" and "Decide", §2.1, §6.2, §6.3.
-- Turns a NORMALIZED batch into a resolution queue: what each printed
-- reference, name, column heading and role means in this competition, and
-- which of those a person still has to decide. Nothing canonical is written,
-- nothing in public is written, no revision moves.
--
-- Resolution is recomputed from scratch on every run from the candidates, the
-- approved aliases, the approved column classifications and the per-batch
-- decisions. Nothing a run concludes is stored as a decision: only people make
-- decisions, and every one of them carries an actor and a reason.
--
-- Isolated restore ONLY. No grants.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm.receive_batch(jsonb,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'S3 resolve requires S3 receive on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- §6.2 owner decision: a column heading's meaning belongs to the competition
-- and to whoever issued the schedule, never to the sport, and never inferred.
CREATE TABLE csdm.duty_label_map (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 competition_id text NOT NULL REFERENCES csdm.competition_state,
 issuer text NOT NULL CHECK (btrim(issuer) <> ''),
 raw_label text NOT NULL CHECK (btrim(raw_label) <> ''),
 duty_kind text NOT NULL CHECK (duty_kind IN ('reserve_shift','call_area','racket_control','video_review')),
 approved_by uuid NOT NULL, reason text NOT NULL CHECK (btrim(reason) <> ''),
 approved_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (competition_id, issuer, raw_label)
);
ALTER TABLE csdm.duty_label_map ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.duty_label_map FROM PUBLIC, anon, authenticated, service_role;

-- One alias per printed key in force at a time; history stays as rows.
CREATE UNIQUE INDEX reference_alias_one_open ON csdm.reference_alias(competition_id, provider, raw_key)
 WHERE valid_from IS NULL AND valid_to IS NULL;

-- The person acting, from the authenticated context. RC12: schedule.manage and
-- reference.manage are both admin.
CREATE FUNCTION csdm.s3_actor() RETURNS uuid
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE a uuid := auth.uid();
BEGIN
 PERFORM csdm.s3_require_isolated();
 IF a IS NULL OR NOT public.ttr_is_admin() THEN RAISE EXCEPTION 'V12_AUTH_DENIED: this decision requires an admin'; END IF;
 RETURN a;
END $$;

CREATE FUNCTION csdm.norm_name(t text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$ SELECT upper(regexp_replace(btrim(t), '\s+', ' ', 'g')) $$;

-- The adapter's role vocabulary against role_definition. A translation of
-- codes, not an inference: RES is how the readers spell the reserve.
CREATE FUNCTION csdm.role_of(adapter_role text, duty_kind text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT CASE
  WHEN adapter_role = 'RES' THEN 'RESERVE'
  WHEN adapter_role IS NOT NULL THEN adapter_role
  WHEN duty_kind = 'call_area' THEN 'CALL_AREA'
  WHEN duty_kind = 'reserve_shift' THEN 'RESERVE'
  WHEN duty_kind = 'video_review' THEN 'TTR'
 END $$;

-- The latest decision a person made about one candidate in one batch.
CREATE FUNCTION csdm.candidate_decision(b uuid, k text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT choice FROM csdm.resolution WHERE batch_id = b AND candidate_key = k ORDER BY resolved_at DESC, id DESC LIMIT 1 $$;

-- Decide: one candidate. Choices in this cut:
--   {"action":"exclude"}                       leave it out of this batch
--   {"action":"classify","duty_kind":"..."}    say what an unclassified column is, for this batch
CREATE FUNCTION csdm.record_resolution(p_batch uuid, p_candidate text, p_choice jsonb, p_reason text) RETURNS uuid
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); comp text; st text; rid uuid;
BEGIN
 SELECT competition_id, status INTO comp, st FROM csdm.import_batch WHERE id = p_batch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown batch %', p_batch; END IF;
 IF st NOT IN ('NORMALIZED','WAITING_RESOLUTION','VALIDATING','PREVIEW_READY') THEN RAISE EXCEPTION 'batch is % and takes no more decisions', st; END IF;
 IF coalesce(btrim(p_reason),'') = '' THEN RAISE EXCEPTION 'a decision needs a reason'; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.candidate WHERE batch_id = p_batch AND candidate_key = p_candidate) THEN RAISE EXCEPTION 'unknown candidate %', p_candidate; END IF;
 IF NOT (p_choice = '{"action":"exclude"}'::jsonb
   OR (p_choice->>'action' = 'classify' AND (SELECT count(*) FROM jsonb_object_keys(p_choice)) = 2
       AND p_choice->>'duty_kind' IN ('reserve_shift','call_area','racket_control','video_review'))) THEN
  RAISE EXCEPTION 'unsupported choice %', p_choice;
 END IF;
 IF p_choice->>'action' = 'classify' AND NOT EXISTS (SELECT 1 FROM csdm.candidate WHERE batch_id = p_batch AND candidate_key = p_candidate
    AND assertion->'identity'->>'resource_kind' = 'duty' AND NOT assertion->'identity' ? 'duty_kind') THEN
  RAISE EXCEPTION 'candidate % is not in an unclassified column; the document already says what it is', p_candidate;
 END IF;
 INSERT INTO csdm.resolution(competition_id, batch_id, candidate_key, choice, actor_id, reason, resolved_at)
 VALUES (comp, p_batch, p_candidate, p_choice, actor, p_reason, clock_timestamp()) RETURNING id INTO rid;
 -- A decision after the preview changes what the plan was built from: the
 -- preview no longer stands, and the batch goes back to be planned again.
 IF st = 'PREVIEW_READY' THEN
  UPDATE csdm.import_batch SET status = 'VALIDATING' WHERE id = p_batch;
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (comp, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','PREVIEW_READY','to','VALIDATING','because','a decision changed the inputs'));
 END IF;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (comp, p_batch, actor, 'S3_RESOLUTION_RECORDED', jsonb_build_object('candidate', p_candidate, 'choice', p_choice, 'reason', p_reason, 'resolution_id', rid));
 RETURN rid;
END $$;

-- §6.2, both honest answers for an unclassified column, applied to every
-- candidate under that heading in the batch. Classifying also remembers the
-- meaning for this competition and issuer when the issuer is known.
CREATE FUNCTION csdm.decide_duty_column(p_batch uuid, p_label text, p_duty_kind text, p_reason text, p_remember boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); comp text; k text; n int := 0; issuers text[]; remembered boolean := false;
BEGIN
 SELECT competition_id INTO comp FROM csdm.import_batch WHERE id = p_batch;
 FOR k IN SELECT candidate_key FROM csdm.candidate WHERE batch_id = p_batch
   AND assertion->'identity'->>'resource_kind' = 'duty' AND NOT assertion->'identity' ? 'duty_kind'
   AND assertion->'identity'->>'resource_label' = p_label ORDER BY candidate_key LOOP
  PERFORM csdm.record_resolution(p_batch, k,
    CASE WHEN p_duty_kind IS NULL THEN '{"action":"exclude"}'::jsonb ELSE jsonb_build_object('action','classify','duty_kind',p_duty_kind) END, p_reason);
  n := n + 1;
 END LOOP;
 IF n = 0 THEN RAISE EXCEPTION 'no unclassified column headed % in this batch', p_label; END IF;
 IF p_duty_kind IS NOT NULL AND p_remember THEN
  SELECT array_agg(DISTINCT sd.issuer) INTO issuers FROM csdm.batch_document bd JOIN csdm.source_document sd ON sd.id = bd.document_id WHERE bd.batch_id = p_batch;
  IF cardinality(issuers) = 1 AND issuers[1] IS NOT NULL THEN
   INSERT INTO csdm.duty_label_map(competition_id, issuer, raw_label, duty_kind, approved_by, reason)
   VALUES (comp, issuers[1], p_label, p_duty_kind, actor, p_reason);
   INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
   VALUES (comp, p_batch, actor, 'S3_DUTY_LABEL_CLASSIFIED', jsonb_build_object('issuer', issuers[1], 'raw_label', p_label, 'duty_kind', p_duty_kind, 'reason', p_reason));
   remembered := true;
  END IF;
 END IF;
 RETURN jsonb_build_object('candidates', n, 'remembered', remembered);
END $$;

-- §2.1 / §6.3: a person says that a printed reference means an official, for
-- the whole competition. One approval resolves every cell that uses it.
-- Bulk form: [{raw_key, official_id, reason[, provider]}], all or nothing,
-- still one alias and one reason per reference.
CREATE FUNCTION csdm.approve_aliases(p_competition text, p_aliases jsonb) RETURNS int
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); a jsonb; n int := 0;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = p_competition) THEN RAISE EXCEPTION 'V01_BAD_SCOPE: unknown competition'; END IF;
 IF jsonb_typeof(p_aliases) IS DISTINCT FROM 'array' OR jsonb_array_length(p_aliases) = 0 THEN RAISE EXCEPTION 'nothing to approve'; END IF;
 FOR a IN SELECT * FROM jsonb_array_elements(p_aliases) LOOP
  IF NOT csdm.env_only_keys(a, ARRAY['raw_key','official_id','reason','provider']) OR NOT csdm.env_is_key(a->'raw_key')
  OR NOT csdm.env_is_uint(a->'official_id') OR coalesce(btrim(a->>'reason'),'') = '' THEN
   RAISE EXCEPTION 'alias needs raw_key, official_id and a reason: %', a;
  END IF;
  IF coalesce(a->>'provider','printed_ref') NOT IN ('printed_ref','printed_name') THEN RAISE EXCEPTION 'unknown provider %', a->>'provider'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.officials WHERE id = (a->>'official_id')::bigint) THEN
   RAISE EXCEPTION 'V05_REF_MISSING: official % does not exist', a->>'official_id';
  END IF;
  INSERT INTO csdm.reference_alias(competition_id, provider, raw_key, official_id, approved_by, reason)
  VALUES (p_competition, coalesce(a->>'provider','printed_ref'), a->>'raw_key', (a->>'official_id')::bigint, actor, a->>'reason');
  INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
  VALUES (p_competition, actor, 'S3_ALIAS_APPROVED', a || jsonb_build_object('provider', coalesce(a->>'provider','printed_ref')));
  n := n + 1;
 END LOOP;
 RETURN n;
END $$;

-- An adapter blocker the resolver cannot re-derive (a double-booked table, a
-- roster conflict) is closed only by naming the candidates a person has
-- already excluded for it. It is never acknowledged away.
CREATE FUNCTION csdm.close_adapter_blocker(p_issue uuid, p_excluded text[], p_reason text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); i record; k text;
BEGIN
 SELECT * INTO i FROM csdm.import_issue WHERE id = p_issue FOR UPDATE;
 IF NOT FOUND OR i.resolved_at IS NOT NULL OR i.severity <> 'blocker' OR i.detail->>'origin' <> 'adapter' THEN
  RAISE EXCEPTION 'not an open adapter blocker';
 END IF;
 IF coalesce(btrim(p_reason),'') = '' OR coalesce(cardinality(p_excluded),0) = 0 THEN RAISE EXCEPTION 'name the excluded candidates and give a reason'; END IF;
 FOREACH k IN ARRAY p_excluded LOOP
  IF csdm.candidate_decision(i.batch_id, k) IS DISTINCT FROM '{"action":"exclude"}'::jsonb THEN
   RAISE EXCEPTION 'candidate % has not been excluded', k;
  END IF;
 END LOOP;
 UPDATE csdm.import_issue SET resolved_at = now(), resolved_by = actor,
  reason = p_reason, detail = detail || jsonb_build_object('closed_by_excluding', to_jsonb(p_excluded))
 WHERE id = p_issue;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (i.competition_id, i.batch_id, actor, 'S3_ADAPTER_BLOCKER_CLOSED', jsonb_build_object('issue', p_issue, 'code', i.code, 'excluded', to_jsonb(p_excluded), 'reason', p_reason));
END $$;

-- Resolve: recompute the queue.
CREATE FUNCTION csdm.resolve_batch(p_batch uuid) RETURNS jsonb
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
    SELECT * INTO off FROM public.officials WHERE id = off_id;
    IF csdm.norm_name(off.name) <> csdm.norm_name(o->>'raw_name')
    OR (o ? 'association' AND off.association_code IS DISTINCT FROM o->>'association') THEN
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
   UPDATE s3_queue SET detail = detail || jsonb_build_object('suggestions', (
     SELECT coalesce(jsonb_agg(jsonb_build_object('official_id', f.id, 'name', f.name, 'association', f.association_code) ORDER BY f.id), '[]')
     FROM public.officials f WHERE csdm.norm_name(f.name) = csdm.norm_name(qq.detail->'printed'->0->>'name')
       AND (qq.detail->'printed'->0->>'association' IS NULL OR f.association_code = qq.detail->'printed'->0->>'association')))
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

-- §6.3: the aliases a batch implies, each with its evidence, for a person to
-- approve as a reviewed list.
CREATE FUNCTION csdm.alias_proposals(p_batch uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'issue_id', id, 'code', code, 'provider', detail->>'provider', 'raw_key', detail->>'raw_key',
   'printed', detail->'printed', 'suggestions', coalesce(detail->'suggestions','[]'), 'cells', (detail->>'cells')::int)
   ORDER BY (detail->>'cells')::int DESC, detail->>'raw_key'), '[]')
 FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND detail->>'key' LIKE 'ref:%' $$;

REVOKE ALL ON FUNCTION csdm.s3_actor(), csdm.norm_name(text), csdm.role_of(text,text), csdm.candidate_decision(uuid,text),
 csdm.record_resolution(uuid,text,jsonb,text), csdm.decide_duty_column(uuid,text,text,text,boolean),
 csdm.approve_aliases(text,jsonb), csdm.close_adapter_blocker(uuid,text[],text), csdm.resolve_batch(uuid), csdm.alias_proposals(uuid)
 FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
