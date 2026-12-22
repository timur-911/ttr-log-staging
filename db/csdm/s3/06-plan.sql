-- S3 §1 "Plan", §2.2, §2.3, §4, §6.4: csdm.build_plan(batch, base_revision).
-- Builds the immutable, digested proposal a person will approve: which
-- resources and duty blocks a batch creates or changes, which officials it
-- assigns to them, and — under SNAPSHOT — what it would cancel and where that
-- came from. It writes only import_plan, import_issue and audit_event. Nothing
-- canonical, nothing in public, no revision.
--
-- The plan names new entities by deterministic codes, never by fresh UUIDs, so
-- the same inputs give the same plan and the same digest; commit mints the ids.
--
-- Isolated restore ONLY. No grants.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm.resolve_batch(uuid)') IS NULL
 OR NOT EXISTS (SELECT 1 FROM csdm.role_definition WHERE role_code = 'RACKET_CONTROL')
 THEN RAISE EXCEPTION 'S3 plan requires S3 resolve and roles on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- The official an approved alias gives for a printed key on a date; NULL when
-- none or more than one is in force (the resolver has said which).
CREATE FUNCTION csdm.alias_official(p_comp text, p_provider text, p_raw text, p_date date) RETURNS bigint
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT CASE WHEN count(*) = 1 THEN min(official_id) END FROM csdm.reference_alias
 WHERE competition_id = p_comp AND provider = p_provider AND raw_key = p_raw
   AND (p_date IS NULL OR ((valid_from IS NULL OR valid_from <= p_date) AND (valid_to IS NULL OR valid_to >= p_date))) $$;

-- §2.3: the resource a column names, as a deterministic code.
CREATE FUNCTION csdm.resource_code_of(identity jsonb, duty_kind text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT CASE WHEN identity->>'resource_kind' = 'resource' AND identity ? 'resource_number' THEN 'table-'||(identity->>'resource_number')
  ELSE 'duty-'||coalesce(duty_kind,'unclassified')||'-'||
       regexp_replace(lower(coalesce(identity->>'duty_scope', identity->>'resource_label')), '[^a-z0-9]+', '-', 'g') END $$;
CREATE FUNCTION csdm.resource_kind_of(duty_kind text, is_table boolean) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT CASE WHEN is_table THEN 'table' WHEN duty_kind = 'call_area' THEN 'call_area'
  WHEN duty_kind = 'reserve_shift' THEN 'reserve_area' ELSE 'other' END $$;

CREATE FUNCTION csdm.plan_digest(payload jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$ SELECT encode(sha256(convert_to(payload::text,'UTF8')),'hex') $$;

CREATE FUNCTION csdm.build_plan(p_batch uuid, p_base_revision bigint) RETURNS jsonb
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

 SELECT timezone INTO tz FROM public.competitions WHERE id = bt.competition_id;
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

REVOKE ALL ON FUNCTION csdm.alias_official(text,text,text,date), csdm.resource_code_of(jsonb,text), csdm.resource_kind_of(text,boolean),
 csdm.plan_digest(jsonb), csdm.build_plan(uuid,bigint) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
