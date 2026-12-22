-- S3 §1 "Approve" and "Commit", §3, §4: csdm.approve_plan and csdm.commit_plan.
-- Approval binds a person to one digest and to every warning in it. Commit
-- takes the competition lock, re-checks that the world is the one the person
-- approved, and writes the plan in one transaction: canonical rows, one
-- revision, an entity_delta with before and after for every row it touches,
-- field evidence for every field, a receipt and the audit. Or nothing.
--
-- Isolated restore ONLY. competition_state.write_mode stays 'legacy': the
-- shadow is written, nothing in public is, and no reader is switched.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm.build_plan(uuid,bigint)') IS NULL
 THEN RAISE EXCEPTION 'S3 commit requires S3 plan on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- Approve: this person, this digest, these warnings.
CREATE FUNCTION csdm.approve_plan(p_plan uuid, p_digest text, p_acknowledged uuid[]) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actor uuid := csdm.s3_actor(); p record; bt record; cs record; warn uuid[]; a uuid; stray uuid[]; missing uuid[];
BEGIN
 SELECT * INTO p FROM csdm.import_plan WHERE id = p_plan;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown plan %', p_plan; END IF;
 SELECT * INTO bt FROM csdm.import_batch WHERE id = p.batch_id FOR UPDATE;
 SELECT * INTO cs FROM csdm.competition_state WHERE competition_id = p.competition_id;
 -- What the person saw must be what is approved, and it must still stand.
 IF p_digest IS DISTINCT FROM p.digest THEN RETURN jsonb_build_object('status','REFUSED','code','V11_STALE_PLAN','message','digest does not match the plan'); END IF;
 IF p.expires_at <= now() THEN RETURN jsonb_build_object('status','REFUSED','code','V11_STALE_PLAN','message','plan expired'); END IF;
 IF bt.status <> 'PREVIEW_READY' OR EXISTS (SELECT 1 FROM csdm.import_plan WHERE batch_id = p.batch_id AND created_at > p.created_at AND digest <> p.digest)
 OR cs.revision_no <> p.base_revision OR cs.permission_epoch <> p.permission_epoch THEN
  RETURN jsonb_build_object('status','REFUSED','code','V11_STALE_PLAN','message','the batch, the competition or the plan has moved on since this preview; rebuild it');
 END IF;
 -- A blocker is never acknowledged; a warning must be.
 SELECT coalesce(array_agg((x->>'id')::uuid), '{}') INTO warn FROM jsonb_array_elements(p.plan_payload->'warnings') x;
 SELECT coalesce(array_agg(u), '{}') INTO stray FROM unnest(coalesce(p_acknowledged,'{}')) u WHERE u <> ALL(warn);
 IF cardinality(stray) > 0 THEN
  RETURN jsonb_build_object('status','REFUSED','code', CASE WHEN EXISTS (SELECT 1 FROM csdm.import_issue WHERE id = ANY(stray) AND severity = 'blocker')
    THEN 'BLOCKER_NOT_ACKNOWLEDGEABLE' ELSE 'UNKNOWN_ACKNOWLEDGEMENT' END, 'issues', to_jsonb(stray));
 END IF;
 SELECT coalesce(array_agg(u), '{}') INTO missing FROM unnest(warn) u WHERE u <> ALL(coalesce(p_acknowledged,'{}'));
 IF cardinality(missing) > 0 THEN RETURN jsonb_build_object('status','REFUSED','code','WARNING_NOT_ACKNOWLEDGED','issues', to_jsonb(missing)); END IF;
 IF EXISTS (SELECT 1 FROM csdm.import_issue WHERE batch_id = p.batch_id AND resolved_at IS NULL AND severity = 'blocker') THEN
  RETURN jsonb_build_object('status','REFUSED','code','OPEN_BLOCKER');
 END IF;

 INSERT INTO csdm.approval(competition_id, plan_id, actor_id, acknowledged_issue_ids, expires_at)
 VALUES (p.competition_id, p_plan, actor, coalesce((SELECT array_agg(u ORDER BY u) FROM unnest(p_acknowledged) u), '{}'), p.expires_at)
 RETURNING id INTO a;
 UPDATE csdm.import_batch SET status = 'APPROVED' WHERE id = p.batch_id;
 -- §4: the acknowledgement names what it acknowledged, the count and the scope.
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (p.competition_id, p.batch_id, actor, 'S3_PLAN_APPROVED', jsonb_build_object('plan_id', p_plan, 'digest', p.digest, 'approval_id', a,
   'acknowledged', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x->>'id', 'code', x->>'code', 'count', x->'detail'->'count',
       'scope', x->'detail'->'scope', 'message', x->'detail'->'message')), '[]')
     FROM jsonb_array_elements(p.plan_payload->'warnings') x WHERE (x->>'id')::uuid = ANY(coalesce(p_acknowledged,'{}'))),
   'counts', p.plan_payload->'counts'));
 INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
 VALUES (p.competition_id, p.batch_id, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','PREVIEW_READY','to','APPROVED'));
 RETURN jsonb_build_object('status','APPROVED','approval_id',a,'plan_id',p_plan);
END $$;

-- One row written: registered, its delta, and evidence for every field.
CREATE FUNCTION csdm.s3_write_delta(p_comp text, p_rev bigint, p_batch uuid, p_kind text, p_id uuid, p_op text,
  p_before jsonb, p_after jsonb, p_doc_fields text[], p_document uuid, p_candidate text, p_locator jsonb, p_doc_value jsonb, p_derived_rule text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE d uuid; e_doc uuid; e_der uuid; f text;
BEGIN
 INSERT INTO csdm.entity_key(competition_id, entity_kind, entity_id) VALUES (p_comp, p_kind, p_id) ON CONFLICT DO NOTHING;
 INSERT INTO csdm.entity_delta(competition_id, revision_no, entity_kind, entity_id, operation, before_state, after_state)
 VALUES (p_comp, p_rev, p_kind, p_id, p_op, p_before, p_after) RETURNING id INTO d;
 IF p_document IS NOT NULL AND cardinality(p_doc_fields) > 0 THEN
  INSERT INTO csdm.evidence(competition_id, batch_id, document_id, candidate_key, source_kind, locator, raw_value, normalized_value)
  VALUES (p_comp, p_batch, p_document, p_candidate, 'document', p_locator, p_doc_value, p_after) RETURNING id INTO e_doc;
 END IF;
 FOR f IN SELECT jsonb_object_keys(p_after) LOOP
  IF f = ANY(p_doc_fields) AND e_doc IS NOT NULL THEN
   INSERT INTO csdm.field_evidence VALUES (p_comp, d, '/'||f, e_doc);
  ELSE
   IF e_der IS NULL THEN
    INSERT INTO csdm.evidence(competition_id, batch_id, candidate_key, source_kind, locator, normalized_value)
    VALUES (p_comp, p_batch, p_candidate, 'derived', jsonb_build_object('rule', p_derived_rule, 'batch', p_batch), p_after) RETURNING id INTO e_der;
   END IF;
   INSERT INTO csdm.field_evidence VALUES (p_comp, d, '/'||f, e_der);
  END IF;
 END LOOP;
END $$;

CREATE FUNCTION csdm.commit_plan(p_plan uuid, p_digest text, p_key uuid) RETURNS jsonb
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
  VALUES (p.competition_id, 'placeholder', 'Venue not named by any document', (SELECT timezone FROM public.competitions WHERE id = p.competition_id), true)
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

REVOKE ALL ON FUNCTION csdm.approve_plan(uuid,text,uuid[]),
 csdm.s3_write_delta(text,bigint,uuid,text,uuid,text,jsonb,jsonb,text[],uuid,text,jsonb,jsonb,text),
 csdm.commit_plan(uuid,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
