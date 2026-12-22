-- S3 §4.1: csdm.reverse_revision(revision_no, reason).
-- A reversal is a proposal, not a rollback. It builds a batch of origin
-- 'reversal' whose plan, for every entity_delta of the revision, proposes the
-- operation that undoes it: reinstate what was cancelled, restore the before
-- state of what was updated, cancel what was created. It then goes through the
-- same preview, approval and commit as any other batch, and both revisions —
-- the mistake and its reversal — stay in the history.
--
-- What it will not touch, it names before anything is committed:
--   * an entity a later revision has touched (undoing over someone's later
--     correction would be a second mistake dressed as a remedy);
--   * an entity a recorded review depends on;
--   * a resource or venue, which has no cancelled state: it stays, unused.
--
-- Isolated restore ONLY. No grants.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm.commit_plan(uuid,text,uuid)') IS NULL
 THEN RAISE EXCEPTION 'S3 reversal requires S3 commit on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- The current state of an entity in the same shape its deltas record.
CREATE FUNCTION csdm.s3_entity_state(p_kind text, p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
 SELECT CASE p_kind
  WHEN 'duty_block' THEN (SELECT jsonb_build_object('status', status, 'duty_kind', duty_kind, 'local_date', local_date,
      'local_time', to_char(local_time,'HH24:MI:SS'), 'timezone', timezone,
      'starts_at', to_char(starts_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'resource_id', resource_id, 'code', code)
     FROM csdm.duty_block WHERE id = p_id)
  WHEN 'assignment' THEN (SELECT jsonb_build_object('status', status, 'official_id', official_id, 'role_code', role_code,
      'role_slot', role_slot, 'target_duty_id', target_duty_id, 'target_contest_id', target_contest_id)
     FROM csdm.assignment WHERE id = p_id)
 END $$;

-- The plan of a reversal batch. Rebuilt the same way build_plan rebuilds.
CREATE FUNCTION csdm.build_reversal_plan(p_batch uuid, p_base_revision bigint) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
 actor uuid := csdm.s3_actor(); bt record; cs record; target bigint; reason text; d record; later bigint; why text;
 ops jsonb := '[]'; excluded jsonb := '[]'; op jsonb; payload jsonb; dig text; plan uuid; warn uuid; cur jsonb; busy record;
BEGIN
 SELECT * INTO bt FROM csdm.import_batch WHERE id = p_batch FOR UPDATE;
 IF bt.origin <> 'reversal' THEN RAISE EXCEPTION 'not a reversal batch'; END IF;
 IF bt.status NOT IN ('VALIDATING','PREVIEW_READY','STALE','WAITING_RESOLUTION') THEN RAISE EXCEPTION 'batch is % and cannot be planned', bt.status; END IF;
 SELECT * INTO cs FROM csdm.competition_state WHERE competition_id = bt.competition_id;
 IF p_base_revision IS DISTINCT FROM cs.revision_no THEN
  RETURN jsonb_build_object('status', bt.status, 'code', 'V11_STALE_PLAN', 'message',
    format('base revision %s is not the competition''s current revision %s', p_base_revision, cs.revision_no));
 END IF;
 target := (bt.scope->>'reverses_revision')::bigint;
 reason := bt.scope->>'reason';

 FOR d IN SELECT * FROM csdm.entity_delta WHERE competition_id = bt.competition_id AND revision_no = target ORDER BY entity_kind, entity_id LOOP
  SELECT min(revision_no) INTO later FROM csdm.entity_delta
   WHERE competition_id = d.competition_id AND entity_kind = d.entity_kind AND entity_id = d.entity_id AND revision_no > target;
  why := CASE
   WHEN later IS NOT NULL THEN format('changed again by revision %s', later)
   WHEN d.entity_kind IN ('resource','venue') THEN 'a '||d.entity_kind||' has no cancelled state; it stays, unused'
   WHEN d.entity_kind = 'assignment' AND EXISTS (SELECT 1 FROM csdm.assignment a JOIN csdm.review_context rc
        ON rc.competition_id = a.competition_id AND (rc.contest_id = a.target_contest_id OR rc.child_contest_id = a.target_contest_id)
        WHERE a.id = d.entity_id) THEN 'a recorded review depends on it'
   WHEN d.entity_kind NOT IN ('duty_block','assignment') THEN 'the engine does not yet reverse '||d.entity_kind END;
  IF why IS NOT NULL THEN
   excluded := excluded || jsonb_build_array(jsonb_build_object('entity_kind', d.entity_kind, 'id', d.entity_id, 'operation', d.operation, 'why', why));
   CONTINUE;
  END IF;
  cur := csdm.s3_entity_state(d.entity_kind, d.entity_id);
  -- What to set: a creation is cancelled; anything else gets its before state back.
  op := jsonb_build_object('entity_kind', d.entity_kind, 'id', d.entity_id, 'undoes', d.operation,
    'set', CASE WHEN d.operation = 'create' THEN '{"status":"cancelled"}'::jsonb ELSE d.before_state - 'code' - 'resource_code' END,
    -- what the entity must still look like at commit, for the fields this reversal sets
    'expect', (SELECT jsonb_object_agg(k, cur->k) FROM jsonb_object_keys(CASE WHEN d.operation = 'create' THEN '{"status":0}'::jsonb ELSE d.before_state - 'code' - 'resource_code' END) k),
    'before', cur);
  ops := ops || jsonb_build_array(op);
 END LOOP;

 -- Cancellations first, reinstatements after, so a slot freed by the
 -- reversal can take back what it held.
 SELECT coalesce(jsonb_agg(x ORDER BY (x->'set'->>'status' = 'cancelled') DESC, x->>'entity_kind' DESC, x->>'id'), '[]') INTO ops FROM jsonb_array_elements(ops) x;

 -- V08: a reinstated official who is now on another active duty at that time.
 DELETE FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND detail->>'origin' = 'reversal_plan';
 FOR busy IN
  SELECT a.id, a.official_id, db.code AS duty, other.code AS other_duty
  FROM jsonb_array_elements(ops) x JOIN csdm.assignment a ON a.id = (x->>'id')::uuid
  JOIN csdm.duty_block db ON db.id = a.target_duty_id
  JOIN csdm.assignment b ON b.official_id = a.official_id AND b.id <> a.id AND b.status IN ('planned','confirmed')
  JOIN csdm.duty_block other ON other.id = b.target_duty_id AND other.status <> 'cancelled' AND other.id <> db.id
   AND other.local_date = db.local_date AND other.local_time = db.local_time
  WHERE x->>'entity_kind' = 'assignment' AND x->'set'->>'status' IN ('planned','confirmed')
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(ops) y WHERE (y->>'id')::uuid IN (b.id, other.id) AND y->'set'->>'status' = 'cancelled')
 LOOP
  INSERT INTO csdm.import_issue(competition_id, batch_id, code, severity, detail)
  VALUES (bt.competition_id, p_batch, 'V08_DUTY_CONFLICT', 'blocker', jsonb_build_object('origin','reversal_plan','official_id', busy.official_id,
    'reinstating', busy.duty, 'now_on', busy.other_duty, 'message', 'reinstating would put this official in two places at once'));
 END LOOP;
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'blocker') THEN
  UPDATE csdm.import_batch SET status = 'WAITING_RESOLUTION' WHERE id = p_batch;
  RETURN jsonb_build_object('status','WAITING_RESOLUTION','batch_id',p_batch,'excluded',excluded);
 END IF;

 -- Material: undoing changes the schedule people are working from.
 IF jsonb_array_length(ops) > 0 THEN
  SELECT id INTO warn FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND code = 'V16_EXPLICIT_CANCELLATION';
  IF warn IS NULL THEN
   INSERT INTO csdm.import_issue(competition_id, batch_id, code, severity, detail)
   VALUES (bt.competition_id, p_batch, 'V16_EXPLICIT_CANCELLATION', 'warning', '{}') RETURNING id INTO warn;
  END IF;
  UPDATE csdm.import_issue SET detail = jsonb_build_object('origin','reversal_plan','count', jsonb_array_length(ops), 'scope', jsonb_build_object('revision', target),
    'message', format('reversing revision %s: %s cancelled, %s reinstated or restored, %s left as they are', target,
      (SELECT count(*) FROM jsonb_array_elements(ops) x WHERE x->'set'->>'status' = 'cancelled'),
      (SELECT count(*) FROM jsonb_array_elements(ops) x WHERE x->'set'->>'status' IS DISTINCT FROM 'cancelled'),
      jsonb_array_length(excluded)))
  WHERE id = warn;
 END IF;

 payload := jsonb_build_object('kind','reversal','batch_id',p_batch,'competition_id',bt.competition_id,'base_revision',cs.revision_no,
   'permission_epoch',cs.permission_epoch,'reverses_revision',target,'reason',reason,'operations',ops,'excluded',excluded,
   'warnings', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'detail', detail) ORDER BY id), '[]')
                FROM csdm.import_issue WHERE batch_id = p_batch AND resolved_at IS NULL AND severity = 'warning'),
   'counts', jsonb_build_object('operations', jsonb_array_length(ops), 'excluded', jsonb_array_length(excluded)));
 dig := csdm.plan_digest(payload);
 SELECT id INTO plan FROM (SELECT id, digest, expires_at FROM csdm.import_plan WHERE batch_id = p_batch ORDER BY created_at DESC, id DESC LIMIT 1) l
  WHERE l.digest = dig AND l.expires_at > now();
 IF plan IS NULL THEN
  INSERT INTO csdm.import_plan(competition_id, batch_id, base_revision, digest, plan_payload, permission_epoch, created_at, expires_at)
  VALUES (bt.competition_id, p_batch, cs.revision_no, dig, payload, cs.permission_epoch, clock_timestamp(), clock_timestamp() + interval '24 hours')
  RETURNING id INTO plan;
 END IF;
 UPDATE csdm.import_batch SET status = 'PREVIEW_READY' WHERE id = p_batch;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (bt.competition_id, p_batch, actor, 'S3_BATCH_STATUS', jsonb_build_object('to','PREVIEW_READY','plan_id',plan,'digest',dig));
 RETURN jsonb_build_object('status','PREVIEW_READY','batch_id',p_batch,'plan_id',plan,'digest',dig,'counts',payload->'counts',
   'excluded',excluded,'no_change',jsonb_array_length(ops) = 0,'warnings',jsonb_array_length(payload->'warnings'));
END $$;

-- Propose undoing a committed revision.
CREATE FUNCTION csdm.reverse_revision(p_competition text, p_revision bigint, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); cs record; b uuid;
BEGIN
 IF coalesce(btrim(p_reason),'') = '' THEN RAISE EXCEPTION 'a reversal needs a reason'; END IF;
 SELECT * INTO cs FROM csdm.competition_state WHERE competition_id = p_competition;
 IF NOT FOUND THEN RAISE EXCEPTION 'V01_BAD_SCOPE: unknown competition'; END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.revision r JOIN csdm.import_batch ib ON ib.id = r.batch_id
   WHERE r.competition_id = p_competition AND r.revision_no = p_revision AND ib.origin IN ('document','reversal')) THEN
  RAISE EXCEPTION 'revision % is not an engine revision of %; the S2 baseline is not reversed here', p_revision, p_competition;
 END IF;
 INSERT INTO csdm.import_batch(competition_id, actor_id, origin, adapter_id, adapter_version, schema_version, base_revision, scope, coverage_mode, status)
 VALUES (p_competition, actor, 'reversal', 'csdm.reversal', '1.0.0', '1.0', cs.revision_no,
   jsonb_build_object('reverses_revision', p_revision, 'reason', p_reason), 'PATCH', 'VALIDATING') RETURNING id INTO b;
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (p_competition, b, actor, 'S3_REVERSAL_PROPOSED', jsonb_build_object('reverses_revision', p_revision, 'reason', p_reason));
 RETURN csdm.build_reversal_plan(b, cs.revision_no);
END $$;

-- Commit of a reversal plan, called by commit_plan inside its lock, after
-- every staleness check, with the new revision already open.
CREATE FUNCTION csdm.s3_apply_reversal(p_plan uuid, p_rev bigint, p_actor uuid) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE p record; x jsonb; cur jsonb; k text; e uuid; d uuid; f text;
BEGIN
 SELECT * INTO p FROM csdm.import_plan WHERE id = p_plan;
 FOR x IN SELECT * FROM jsonb_array_elements(p.plan_payload->'operations') LOOP
  cur := csdm.s3_entity_state(x->>'entity_kind', (x->>'id')::uuid);
  FOR k IN SELECT jsonb_object_keys(x->'expect') LOOP
   IF cur->k IS DISTINCT FROM x->'expect'->k THEN
    RAISE EXCEPTION 'V11_STALE_PLAN: % % changed since the reversal was planned', x->>'entity_kind', x->>'id';
   END IF;
  END LOOP;
  IF x->>'entity_kind' = 'duty_block' THEN
   UPDATE csdm.duty_block SET
    status = coalesce(x->'set'->>'status', status),
    duty_kind = coalesce(x->'set'->>'duty_kind', duty_kind),
    local_date = coalesce((x->'set'->>'local_date')::date, local_date),
    local_time = CASE WHEN x->'set' ? 'local_time' THEN (x->'set'->>'local_time')::time ELSE local_time END,
    timezone = CASE WHEN x->'set' ? 'timezone' THEN x->'set'->>'timezone' ELSE timezone END,
    starts_at = CASE WHEN x->'set' ? 'starts_at' THEN (x->'set'->>'starts_at')::timestamptz ELSE starts_at END,
    resource_id = CASE WHEN x->'set' ? 'resource_id' THEN (x->'set'->>'resource_id')::uuid ELSE resource_id END
   WHERE id = (x->>'id')::uuid;
  ELSE
   UPDATE csdm.assignment SET status = coalesce(x->'set'->>'status', status),
    official_id = coalesce((x->'set'->>'official_id')::bigint, official_id)
   WHERE id = (x->>'id')::uuid;
  END IF;
  INSERT INTO csdm.entity_delta(competition_id, revision_no, entity_kind, entity_id, operation, before_state, after_state)
  VALUES (p.competition_id, p_rev, x->>'entity_kind', (x->>'id')::uuid,
    CASE WHEN x->'set'->>'status' = 'cancelled' THEN 'cancel' ELSE 'update' END, cur, x->'set')
  RETURNING id INTO d;
  -- A person decided this, with a reason: manual evidence.
  INSERT INTO csdm.evidence(competition_id, batch_id, source_kind, locator, normalized_value, actor_id, reason)
  VALUES (p.competition_id, p.batch_id, 'manual', jsonb_build_object('reverses_revision', p.plan_payload->'reverses_revision', 'undoes', x->>'undoes'),
          x->'set', p_actor, p.plan_payload->>'reason') RETURNING id INTO e;
  FOR f IN SELECT jsonb_object_keys(x->'set') LOOP
   INSERT INTO csdm.field_evidence VALUES (p.competition_id, d, '/'||f, e);
  END LOOP;
 END LOOP;
END $$;

REVOKE ALL ON FUNCTION csdm.s3_entity_state(text,uuid), csdm.build_reversal_plan(uuid,bigint), csdm.reverse_revision(text,bigint,text),
 csdm.s3_apply_reversal(uuid,bigint,uuid) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
