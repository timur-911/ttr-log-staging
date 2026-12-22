-- S3 entry point (docs/architecture/s3/entry-point-spec-v1.0.md).
-- 1. csdm.upload: the server's own record of stored bytes, written only by
--    the csdm-upload server function through csdm_api.record_upload.
-- 2. csdm_api: the only functions the browser may execute. Each re-checks
--    admin from auth.uid(), delegates to the engine, and returns jsonb; an
--    engine exception becomes {status:'ERROR', code, message} with nothing
--    written but an audit row.
-- 3. The private bucket csdm-sources.
--
-- Isolated restore ONLY. public is not touched. The grants below are the
-- design: authenticated may EXECUTE the csdm_api wrappers, service_role only
-- csdm_api.record_upload and csdm_api.sweep_uploads; nothing in csdm is granted.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm.reverse_revision(text,bigint,text)') IS NULL
 THEN RAISE EXCEPTION 'S3 entry point requires S3 reversal on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

CREATE TABLE csdm.upload (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 competition_id text NOT NULL REFERENCES csdm.competition_state,
 actor_id uuid NOT NULL,
 object_key text NOT NULL,
 sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
 byte_count bigint NOT NULL CHECK (byte_count > 0 AND byte_count <= 15*1024*1024),
 media_type text NOT NULL CHECK (media_type = 'application/pdf'),
 original_name text NOT NULL CHECK (length(original_name) BETWEEN 1 AND 255),
 issuer text CHECK (issuer IS NULL OR length(issuer) BETWEEN 1 AND 100),
 uploaded_at timestamptz NOT NULL DEFAULT now(),
 received_document_id uuid,
 CHECK (object_key = competition_id || '/' || sha256 || '.pdf'),
 FOREIGN KEY (competition_id, received_document_id) REFERENCES csdm.source_document (competition_id, id)
);
CREATE INDEX upload_by_actor ON csdm.upload (actor_id, uploaded_at DESC);
ALTER TABLE csdm.upload ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.upload FROM PUBLIC, anon, authenticated, service_role;

-- The schema may already exist, empty: the API must be configured to expose
-- it before the API starts. Anything already in it is refused.
CREATE SCHEMA IF NOT EXISTS csdm_api;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'csdm_api'::regnamespace) OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'csdm_api'::regnamespace)
 THEN RAISE EXCEPTION 'csdm_api is not empty'; END IF;
END $$;
REVOKE ALL ON SCHEMA csdm_api FROM PUBLIC;
GRANT USAGE ON SCHEMA csdm_api TO authenticated;
GRANT USAGE ON SCHEMA csdm_api TO service_role;

-- Called by the server function after it has stored the bytes it hashed.
-- The function verified the caller's token; the admin check is repeated here
-- against the same profiles row ttr_is_admin() reads.
CREATE FUNCTION csdm_api.record_upload(p_actor uuid, p_competition text, p_sha256 text, p_byte_count bigint,
  p_original_name text, p_issuer text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE u uuid;
BEGIN
 BEGIN PERFORM csdm.s3_require_isolated();
 EXCEPTION WHEN raise_exception THEN RETURN jsonb_build_object('status','REJECTED','code','ENGINE_DISABLED','message','schedule import is switched off'); END;
 IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE user_id = p_actor AND role = 'admin') THEN
  RETURN jsonb_build_object('status','REJECTED','code','V12_AUTH_DENIED','message','uploads require an admin');
 END IF;
 IF NOT EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = p_competition) THEN
  RETURN jsonb_build_object('status','REJECTED','code','V01_BAD_SCOPE','message','unknown competition');
 END IF;
 INSERT INTO csdm.upload(competition_id, actor_id, object_key, sha256, byte_count, media_type, original_name, issuer)
 VALUES (p_competition, p_actor, p_competition || '/' || p_sha256 || '.pdf', p_sha256, p_byte_count, 'application/pdf',
         p_original_name, nullif(btrim(p_issuer), ''))
 RETURNING id INTO u;
 INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
 VALUES (p_competition, p_actor, 'S3_UPLOAD_STORED', jsonb_build_object('upload_id', u, 'sha256', p_sha256, 'byte_count', p_byte_count));
 RETURN jsonb_build_object('status','STORED','upload_id',u,'sha256',p_sha256,'byte_count',p_byte_count);
END $$;

-- §5 retention, proposed: uploads no committed revision cites, older than
-- p_days. Lists them; the server function deletes the bytes, then calls
-- this again with p_delete to drop the rows. Nothing cited is ever listed.
CREATE FUNCTION csdm_api.sweep_uploads(p_days int DEFAULT 30, p_delete boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE gone jsonb;
BEGIN
 WITH stale AS (
  SELECT u.id, u.object_key FROM csdm.upload u
  WHERE u.uploaded_at < now() - make_interval(days => p_days)
    AND NOT EXISTS (SELECT 1 FROM csdm.batch_document bd JOIN csdm.import_batch b ON b.id = bd.batch_id
                    JOIN csdm.source_document sd ON sd.id = bd.document_id
                    WHERE sd.competition_id = u.competition_id AND sd.sha256 = u.sha256
                      AND b.status NOT IN ('REJECTED','CANCELLED','FAILED','STALE','RECEIVED','NORMALIZED','RESOLVING','VALIDATING','WAITING_RESOLUTION','PREVIEW_READY','APPROVED'))
    -- bytes shared with a newer upload stay until that one is stale too
    AND NOT EXISTS (SELECT 1 FROM csdm.upload v WHERE v.object_key = u.object_key AND v.uploaded_at >= now() - make_interval(days => p_days))
 ), del AS (
  DELETE FROM csdm.upload WHERE p_delete AND id IN (SELECT id FROM stale) RETURNING id
 )
 SELECT coalesce(jsonb_agg(DISTINCT object_key), '[]') INTO gone FROM stale;
 RETURN jsonb_build_object('object_keys', gone, 'deleted_rows', p_delete);
END $$;

-- The private bucket. No storage policy is created: only the service role
-- (the server function) reads or writes it.
INSERT INTO storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
VALUES ('csdm-sources', 'csdm-sources', false, 15*1024*1024, ARRAY['application/pdf'])
ON CONFLICT (id) DO NOTHING;


-- One gate and one error shape for every wrapper.
CREATE FUNCTION csdm_api.gate() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.ttr_is_admin() THEN RAISE EXCEPTION 'V12_AUTH_DENIED: this requires an admin'; END IF;
 RETURN auth.uid();
END $$;
CREATE FUNCTION csdm_api.error(p_op text, p_state text, p_message text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE code text := substring(p_message from '^([A-Z][A-Z0-9_]+)(:|$)');
BEGIN
 INSERT INTO csdm.audit_event(actor_id, event_type, detail)
 VALUES (auth.uid(), 'S3_API_ERROR', jsonb_build_object('op', p_op, 'sqlstate', p_state, 'message', p_message));
 RETURN jsonb_build_object('status','ERROR','code',coalesce(code,'INTERNAL'),
   'message', CASE WHEN code IS NULL THEN 'the request could not be completed' ELSE btrim(substring(p_message from length(code)+2)) END);
END $$;

CREATE FUNCTION csdm_api.receive(envelope jsonb, upload_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE me uuid; docs jsonb; n int; r jsonb;
BEGIN
 me := csdm_api.gate();
 SELECT count(*), jsonb_agg(jsonb_build_object('local_id', s->>'local_id', 'sha256', u.sha256, 'byte_count', u.byte_count,
          'media_type', u.media_type, 'object_key', u.object_key, 'original_name', u.original_name)
          || CASE WHEN u.issuer IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('issuer', u.issuer) END)
   INTO n, docs
 FROM csdm.upload u
 LEFT JOIN LATERAL (SELECT s FROM jsonb_array_elements(CASE WHEN jsonb_typeof(envelope->'source_documents') = 'array' THEN envelope->'source_documents' ELSE '[]' END) s
                    WHERE s->>'sha256' = u.sha256 LIMIT 1) x ON true
 WHERE u.id = ANY(upload_ids) AND u.actor_id = me AND u.competition_id = envelope->>'competition_id'
   AND u.uploaded_at > now() - interval '24 hours';
 IF coalesce(cardinality(upload_ids),0) = 0 OR n <> cardinality(upload_ids) OR cardinality(upload_ids) > 10 THEN
  RETURN jsonb_build_object('status','REJECTED','code','V14_SOURCE_CONFLICT',
    'message','each upload must be yours, for this competition, from the last 24 hours (at most 10)');
 END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(docs) d WHERE d->>'local_id' IS NULL) THEN
  RETURN jsonb_build_object('status','REJECTED','code','V14_SOURCE_CONFLICT','message','an upload matches no source document of the envelope');
 END IF;
 r := csdm.receive_batch(envelope, docs);
 IF r->>'batch_id' IS NOT NULL THEN
  UPDATE csdm.upload u SET received_document_id = sd.id FROM csdm.source_document sd
  WHERE u.id = ANY(upload_ids) AND sd.competition_id = u.competition_id AND sd.sha256 = u.sha256;
 END IF;
 RETURN r;
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('receive', SQLSTATE, SQLERRM);
END $$;

-- Not named "resolve": Supabase's pg_graphql event trigger rewrites
-- graphql_public whenever any function called resolve is created.
CREATE FUNCTION csdm_api.resolve_batch(batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN csdm.resolve_batch(batch);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('resolve_batch', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.queue(batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
 PERFORM csdm_api.gate();
 RETURN jsonb_build_object(
  'batch', (SELECT jsonb_build_object('id', id, 'competition_id', competition_id, 'status', status, 'coverage_mode', coverage_mode, 'origin', origin, 'scope', scope)
            FROM csdm.import_batch WHERE id = batch),
  'issues', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'severity', severity, 'detail', detail) ORDER BY severity, code, id), '[]')
             FROM csdm.import_issue WHERE batch_id = batch AND resolved_at IS NULL),
  'alias_proposals', csdm.alias_proposals(batch));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('queue', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.decide(batch uuid, candidate_key text, choice jsonb, reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate();
 RETURN jsonb_build_object('status','RECORDED','resolution_id', csdm.record_resolution(batch, candidate_key, choice, reason));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('decide', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.classify_column(batch uuid, label text, duty_kind text, reason text, remember boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN csdm.decide_duty_column(batch, label, duty_kind, reason, remember);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('classify_column', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.approve_aliases(competition text, aliases jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN jsonb_build_object('status','APPROVED','count', csdm.approve_aliases(competition, aliases));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('approve_aliases', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.close_adapter_blocker(issue uuid, excluded text[], reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); PERFORM csdm.close_adapter_blocker(issue, excluded, reason); RETURN jsonb_build_object('status','CLOSED');
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('close_adapter_blocker', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.plan(batch uuid, base_revision bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE r jsonb;
BEGIN PERFORM csdm_api.gate(); r := csdm.build_plan(batch, base_revision);
 -- the preview: the plan itself, which is what the person approves
 IF r->>'plan_id' IS NOT NULL THEN
  r := r || jsonb_build_object('plan', (SELECT plan_payload FROM csdm.import_plan WHERE id = (r->>'plan_id')::uuid));
 END IF;
 RETURN r;
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('plan', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.approve(plan uuid, digest text, acknowledged uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN csdm.approve_plan(plan, digest, acknowledged);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('approve', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.commit(plan uuid, digest text, idempotency_key uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate(); RETURN csdm.commit_plan(plan, digest, idempotency_key);
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('commit', SQLSTATE, SQLERRM); END $$;

-- After a network timeout: what happened to this key, before any retry.
CREATE FUNCTION csdm_api.receipt(competition text, idempotency_key uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE r jsonb;
BEGIN PERFORM csdm_api.gate();
 SELECT response INTO r FROM csdm.commit_receipt WHERE competition_id = competition AND commit_receipt.idempotency_key = receipt.idempotency_key;
 RETURN coalesce(r || jsonb_build_object('replayed', true), jsonb_build_object('status','UNKNOWN_KEY'));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('receipt', SQLSTATE, SQLERRM); END $$;

CREATE FUNCTION csdm_api.propose_reversal(competition text, revision bigint, reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE r jsonb;
BEGIN PERFORM csdm_api.gate(); r := csdm.reverse_revision(competition, revision, reason);
 IF r->>'plan_id' IS NOT NULL THEN
  r := r || jsonb_build_object('plan', (SELECT plan_payload FROM csdm.import_plan WHERE id = (r->>'plan_id')::uuid));
 END IF;
 RETURN r;
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('propose_reversal', SQLSTATE, SQLERRM); END $$;

-- Import history, admin-only (master §8), newest first, 50 at a time.
CREATE FUNCTION csdm_api.history(competition text, before_revision bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN PERFORM csdm_api.gate();
 RETURN jsonb_build_object('competition_id', competition,
  'revision_no', (SELECT revision_no FROM csdm.competition_state WHERE competition_id = competition),
  'revisions', (SELECT coalesce(jsonb_agg(x ORDER BY (x->>'revision_no')::bigint DESC), '[]') FROM (
    SELECT jsonb_build_object('revision_no', r.revision_no, 'committed_at', r.committed_at, 'reason', r.reason, 'batch_id', r.batch_id,
      'origin', b.origin, 'changes', (SELECT count(*) FROM csdm.entity_delta d WHERE d.competition_id = r.competition_id AND d.revision_no = r.revision_no)) x
    FROM csdm.revision r JOIN csdm.import_batch b ON b.id = r.batch_id
    WHERE r.competition_id = competition AND (before_revision IS NULL OR r.revision_no < before_revision)
    ORDER BY r.revision_no DESC LIMIT 50) q));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('history', SQLSTATE, SQLERRM); END $$;

-- Where a source document's bytes are, for the server function to sign a
-- short-lived link (§1 source_url). Admin only.
CREATE FUNCTION csdm_api.source_object(document uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE k text;
BEGIN PERFORM csdm_api.gate();
 SELECT object_key INTO k FROM csdm.source_document WHERE id = document;
 RETURN CASE WHEN k IS NULL THEN jsonb_build_object('status','ERROR','code','NOT_FOUND','message','no such document') ELSE jsonb_build_object('object_key', k) END;
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('source_object', SQLSTATE, SQLERRM); END $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA csdm_api FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.receive(jsonb,uuid[]), csdm_api.resolve_batch(uuid), csdm_api.queue(uuid),
 csdm_api.decide(uuid,text,jsonb,text), csdm_api.classify_column(uuid,text,text,text,boolean), csdm_api.approve_aliases(text,jsonb),
 csdm_api.close_adapter_blocker(uuid,text[],text), csdm_api.plan(uuid,bigint), csdm_api.approve(uuid,text,uuid[]),
 csdm_api.commit(uuid,text,uuid), csdm_api.receipt(text,uuid), csdm_api.propose_reversal(text,bigint,text),
 csdm_api.history(text,bigint), csdm_api.source_object(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION csdm_api.record_upload(uuid,text,text,bigint,text,text), csdm_api.sweep_uploads(int,boolean) TO service_role;
COMMIT;
