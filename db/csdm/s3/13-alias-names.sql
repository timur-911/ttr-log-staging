-- S3 printed spellings (owner's first real import, 29 December 2026). An
-- admin settles a printed number knowing the name printed beside it; when
-- the person chosen is written differently elsewhere ("M S Bindu" printed,
-- MOHANA SASIDHARAN Bindu in the umpire database) that is the admin's
-- decision, not a conflict between sources. So:
--   * every approval records the names printed under the number as accepted
--     spellings for that alias; the resolver raises V14 only for a name not
--     accepted (a later document printing someone else under the number);
--   * accept_alias_name: "this is the same person" for an open V14;
--   * replace_alias: "choose someone else", the old alias kept in
--     alias_withdrawn, never lost.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR to_regclass('csdm.registry_person') IS NULL
 THEN RAISE EXCEPTION 'S3 printed spellings require S3 people on an explicit isolated restore or the release'; END IF;
 IF to_regclass('csdm.alias_printed_name') IS NOT NULL THEN RAISE EXCEPTION 'S3 printed spellings already installed'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

CREATE TABLE csdm.alias_printed_name (
 alias_id uuid NOT NULL REFERENCES csdm.reference_alias ON DELETE CASCADE,
 name_key text NOT NULL CHECK (name_key <> ''), association_code text NOT NULL DEFAULT '',
 printed_name text NOT NULL, accepted_by uuid NOT NULL, accepted_at timestamptz NOT NULL DEFAULT now(), reason text NOT NULL CHECK (reason ~ '\S'),
 PRIMARY KEY (alias_id, name_key, association_code)
);
CREATE TABLE csdm.alias_withdrawn (
 alias_id uuid PRIMARY KEY, competition_id text NOT NULL REFERENCES csdm.competition_state, provider text NOT NULL, raw_key text NOT NULL,
 official_id bigint, approved_by uuid NOT NULL, approval_reason text NOT NULL, accepted_names jsonb NOT NULL DEFAULT '[]',
 withdrawn_by uuid NOT NULL, withdrawn_at timestamptz NOT NULL DEFAULT now(), reason text NOT NULL CHECK (reason ~ '\S')
);
ALTER TABLE csdm.alias_printed_name ENABLE ROW LEVEL SECURITY;
ALTER TABLE csdm.alias_withdrawn ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.alias_printed_name, csdm.alias_withdrawn FROM PUBLIC, anon, authenticated, service_role;

-- The names printed under a number in the open queue of the competition:
-- what the admin saw when settling it.
CREATE FUNCTION csdm.printed_under(p_comp text, p_provider text, p_raw text) RETURNS TABLE(name text, association text)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT DISTINCT p->>'name', coalesce(p->>'association','') FROM csdm.import_issue i CROSS JOIN LATERAL jsonb_array_elements(coalesce(i.detail->'printed','[]')) p
 WHERE i.competition_id = p_comp AND i.resolved_at IS NULL AND i.code IN ('V05_REF_MISSING','ROSTER_REF_CONFLICT')
   AND i.detail->>'key' = 'ref:'||p_provider||':'||p_raw AND coalesce(p->>'name','') ~ '\S'
 UNION
 SELECT DISTINCT i.detail->>'printed_name', coalesce(i.detail->>'printed_association','') FROM csdm.import_issue i
 WHERE i.competition_id = p_comp AND i.resolved_at IS NULL AND i.code = 'V14_SOURCE_CONFLICT'
   AND i.detail->>'key' = 'conflict:'||p_provider||':'||p_raw AND coalesce(i.detail->>'printed_name','') ~ '\S' $$;

-- Every new alias accepts the names its approver saw printed.
CREATE FUNCTION csdm.alias_record_printed() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
 INSERT INTO csdm.alias_printed_name(alias_id, name_key, association_code, printed_name, accepted_by, reason)
 SELECT NEW.id, csdm.name_key(u.name), u.association, u.name, NEW.approved_by, 'printed under the number when it was approved'
 FROM csdm.printed_under(NEW.competition_id, NEW.provider, NEW.raw_key) u WHERE csdm.name_key(u.name) <> ''
 ON CONFLICT DO NOTHING;
 RETURN NULL;
END $$;
CREATE TRIGGER alias_record_printed AFTER INSERT ON csdm.reference_alias FOR EACH ROW EXECUTE FUNCTION csdm.alias_record_printed();

CREATE FUNCTION csdm.alias_name_accepted(p_comp text, p_provider text, p_raw text, p_name text, p_association text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT EXISTS (SELECT 1 FROM csdm.reference_alias a JOIN csdm.alias_printed_name n ON n.alias_id = a.id
  WHERE a.competition_id = p_comp AND a.provider = p_provider AND a.raw_key = p_raw
    AND n.name_key = csdm.name_key(p_name) AND n.association_code = coalesce(p_association, '')) $$;

-- "The same person": the spelling printed in the open conflict is accepted for the alias in force.
CREATE FUNCTION csdm.accept_alias_name(p_comp text, p_raw text, p_reason text, p_provider text DEFAULT 'printed_ref') RETURNS int
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); al uuid; n int;
BEGIN
 IF coalesce(btrim(p_reason),'') = '' THEN RAISE EXCEPTION 'a reason is required'; END IF;
 SELECT id INTO al FROM csdm.reference_alias WHERE competition_id = p_comp AND provider = p_provider AND raw_key = p_raw AND valid_from IS NULL AND valid_to IS NULL;
 IF al IS NULL THEN RAISE EXCEPTION 'V05_REF_MISSING: no approved alias for % in force', p_raw; END IF;
 INSERT INTO csdm.alias_printed_name(alias_id, name_key, association_code, printed_name, accepted_by, reason)
 SELECT al, csdm.name_key(u.name), u.association, u.name, actor, p_reason
 FROM csdm.printed_under(p_comp, p_provider, p_raw) u WHERE csdm.name_key(u.name) <> ''
 ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS n = ROW_COUNT;
 IF n = 0 THEN RAISE EXCEPTION 'V14_SOURCE_CONFLICT: no open printed spelling to accept for %', p_raw; END IF;
 INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
 VALUES (p_comp, actor, 'S3_ALIAS_NAME_ACCEPTED', jsonb_build_object('raw_key', p_raw, 'provider', p_provider, 'alias_id', al, 'names', n, 'reason', p_reason));
 RETURN n;
END $$;

-- "Someone else": the alias in force is withdrawn (kept, with its accepted
-- names) and the new answer approved in the same transaction.
CREATE FUNCTION csdm.replace_alias(p_comp text, p_raw text, p_answer jsonb, p_reason text, p_provider text DEFAULT 'printed_ref') RETURNS int
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); a csdm.reference_alias;
BEGIN
 IF coalesce(btrim(p_reason),'') = '' THEN RAISE EXCEPTION 'a reason is required'; END IF;
 IF jsonb_typeof(p_answer) IS DISTINCT FROM 'object' OR NOT csdm.env_only_keys(p_answer, ARRAY['official_id','as_printed']) THEN
  RAISE EXCEPTION 'the new answer is {official_id} or {as_printed}: %', p_answer; END IF;
 SELECT * INTO a FROM csdm.reference_alias WHERE competition_id = p_comp AND provider = p_provider AND raw_key = p_raw AND valid_from IS NULL AND valid_to IS NULL FOR UPDATE;
 IF a.id IS NULL THEN RAISE EXCEPTION 'V05_REF_MISSING: no approved alias for % in force', p_raw; END IF;
 IF p_answer ? 'official_id' AND (p_answer->>'official_id')::bigint IS NOT DISTINCT FROM a.official_id THEN RAISE EXCEPTION 'the new answer is the alias in force'; END IF;
 INSERT INTO csdm.alias_withdrawn(alias_id, competition_id, provider, raw_key, official_id, approved_by, approval_reason, accepted_names, withdrawn_by, reason)
 VALUES (a.id, a.competition_id, a.provider, a.raw_key, a.official_id, a.approved_by, a.reason,
   (SELECT coalesce(jsonb_agg(jsonb_build_object('name', printed_name, 'association', association_code, 'by', accepted_by, 'at', accepted_at)), '[]') FROM csdm.alias_printed_name WHERE alias_id = a.id),
   actor, p_reason);
 DELETE FROM csdm.reference_alias WHERE id = a.id;
 INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
 VALUES (p_comp, actor, 'S3_ALIAS_WITHDRAWN', jsonb_build_object('raw_key', p_raw, 'provider', p_provider, 'alias_id', a.id, 'official_id', a.official_id, 'reason', p_reason));
 RETURN csdm.approve_aliases(p_comp, jsonb_build_array(p_answer || jsonb_build_object('raw_key', p_raw, 'provider', p_provider, 'reason', p_reason)));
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

CREATE FUNCTION csdm_api.accept_alias_name(competition text, raw_key text, reason text, provider text DEFAULT 'printed_ref') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN jsonb_build_object('status','ACCEPTED','count', csdm.accept_alias_name(competition, raw_key, reason, provider));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('accept_alias_name', SQLSTATE, SQLERRM); END $$;
CREATE FUNCTION csdm_api.replace_alias(competition text, raw_key text, answer jsonb, reason text, provider text DEFAULT 'printed_ref') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN jsonb_build_object('status','REPLACED','count', csdm.replace_alias(competition, raw_key, answer, reason, provider));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('replace_alias', SQLSTATE, SQLERRM); END $$;
REVOKE ALL ON FUNCTION csdm_api.accept_alias_name(text,text,text,text), csdm_api.replace_alias(text,text,jsonb,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.accept_alias_name(text,text,text,text), csdm_api.replace_alias(text,text,jsonb,text,text) TO authenticated;
REVOKE ALL ON FUNCTION csdm.printed_under(text,text,text), csdm.alias_record_printed(), csdm.alias_name_accepted(text,text,text,text,text),
 csdm.accept_alias_name(text,text,text,text), csdm.replace_alias(text,text,jsonb,text,text), csdm.resolve_batch(uuid)
 FROM PUBLIC, anon, authenticated, service_role;

-- Aliases approved before this migration accept no spelling yet: their open
-- conflicts stay open until a person says "same person" or chooses again.
COMMIT;
