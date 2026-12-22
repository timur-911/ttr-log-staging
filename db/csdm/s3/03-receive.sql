-- S3 §1 "Receive" — csdm.receive_batch(envelope, documents).
-- Turns one CSDM 1.0 envelope into a batch in NORMALIZED: source documents,
-- the batch, its documents, one candidate row per candidate with the assertion
-- kept exactly as the adapter stated it, and the adapter's issues with the
-- severities of S3 §5. Nothing canonical is written, nothing in public is
-- written, and no revision moves.
--
-- The envelope is untrusted. It carries no actor, no approval and no database
-- identity: the actor comes from the authenticated server context, and the
-- facts about the stored bytes come from the server's own upload record
-- (`documents`), which the envelope's digests must agree with.
--
-- Isolated restore ONLY. No grants: no browser or service role can call this.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regclass('csdm.import_batch') IS NULL
 OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='csdm' AND table_name='duty_block' AND column_name='local_time')
 OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='csdm' AND table_name='batch_document' AND column_name='local_id')
 THEN RAISE EXCEPTION 'S3 receive requires S2, S3 §6.1 and batch_document.local_id on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

-- The engine's switch. Off by default: every S3 entry point refuses until
-- the owner turns it on with a reason (S7 release plan). In the isolated
-- sandbox the session marker csdm.s3_isolated=on stands in for it.
CREATE TABLE csdm.engine_gate (
 singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
 enabled boolean NOT NULL DEFAULT false,
 mode text NOT NULL DEFAULT 'shadow' CHECK (mode IN ('shadow')),
 changed_by text NOT NULL DEFAULT current_user,
 changed_at timestamptz NOT NULL DEFAULT now(),
 reason text NOT NULL DEFAULT 'installed switched off'
);
INSERT INTO csdm.engine_gate DEFAULT VALUES;
ALTER TABLE csdm.engine_gate ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.engine_gate FROM PUBLIC, anon, authenticated, service_role;

-- Every S3 entry point refuses while the switch is off, whoever calls it.
CREATE FUNCTION csdm.s3_require_isolated() RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
 IF current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on'
 AND NOT coalesce((SELECT enabled FROM csdm.engine_gate), false) THEN
  RAISE EXCEPTION 'ENGINE_DISABLED: schedule import is switched off';
 END IF;
END $$;

-- §5: the severity of every adapter code the readers emit. A code that is not
-- in this table is not quietly downgraded: it arrives as a blocker, marked
-- unmapped, so that adding a code to a reader forces a decision about it here.
CREATE FUNCTION csdm.adapter_issue_severity(code text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT CASE code
  WHEN 'NO_HEADER_ROW' THEN 'info'
  WHEN 'HEADER_CARRIED_FORWARD' THEN 'warning'
  WHEN 'DUTY_COLUMN_NOT_CLASSIFIED' THEN 'blocker'
  WHEN 'REVIEW_COLUMN_AT_EVENT_WITHOUT_REVIEW' THEN 'blocker'
  WHEN 'DECLARED_INDIVIDUAL_BUT_TIE_PRINTED' THEN 'blocker'
  WHEN 'THREE_OFFICIALS_WITHOUT_TEAM_TIE' THEN 'warning'
  WHEN 'CREW_LARGER_THAN_THREE' THEN 'warning'
  WHEN 'RESOURCE_DOUBLE_BOOKED' THEN 'blocker'
  WHEN 'OFFICIAL_REF_NOT_IN_ROSTER' THEN 'warning'
  WHEN 'ROSTER_REF_CONFLICT' THEN 'blocker'
  WHEN 'SESSION_TIME_MISSING' THEN 'warning'
  WHEN 'RESOURCE_NOT_STATED' THEN 'warning'
  WHEN 'UNREADABLE_CELL' THEN 'warning'
 END $$;

-- JSON shape helpers for the transport contract (S1 import-envelope.schema.json).
CREATE FUNCTION csdm.env_is_key(v jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT v IS NOT NULL AND jsonb_typeof(v)='string' AND length(v#>>'{}') BETWEEN 1 AND 256 AND (v#>>'{}') ~ '\S' $$;
CREATE FUNCTION csdm.env_is_uint(v jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT v IS NOT NULL AND jsonb_typeof(v)='number' AND (v::text)::numeric >= 0 AND (v::text)::numeric = trunc((v::text)::numeric)
  AND (v::text)::numeric <= 9007199254740991 $$;
CREATE FUNCTION csdm.env_only_keys(v jsonb, allowed text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT jsonb_typeof(v)='object' AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(v) k WHERE k <> ALL(allowed)) $$;
CREATE FUNCTION csdm.env_is_date(v jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
 IF v IS NULL OR jsonb_typeof(v)<>'string' OR (v#>>'{}') !~ '^\d{4}-\d{2}-\d{2}$' THEN RETURN false; END IF;
 PERFORM (v#>>'{}')::date; RETURN true;
EXCEPTION WHEN others THEN RETURN false;
END $$;
CREATE FUNCTION csdm.env_is_uuid(v jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT v IS NOT NULL AND jsonb_typeof(v)='string'
  AND (v#>>'{}') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' $$;
CREATE FUNCTION csdm.env_is_instant(v jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
 IF v IS NULL OR jsonb_typeof(v)<>'string' OR (v#>>'{}') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$' THEN RETURN false; END IF;
 PERFORM (v#>>'{}')::timestamptz; RETURN true;
EXCEPTION WHEN others THEN RETURN false;
END $$;
CREATE FUNCTION csdm.env_is_unique_array(v jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT jsonb_typeof(v)='array' AND jsonb_array_length(v) >= 1
  AND (SELECT count(DISTINCT e) FROM jsonb_array_elements(v) e) = jsonb_array_length(v) $$;

-- A locator is exactly one of four shapes: page+bbox, sheet+range, row+column, pointer.
CREATE FUNCTION csdm.env_locator_ok(l jsonb, sources text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT jsonb_typeof(l)='object' AND csdm.env_is_key(l->'document') AND (l->>'document') = ANY(sources) AND (
   (csdm.env_only_keys(l, ARRAY['document','page','bbox']) AND l ? 'page' AND l ? 'bbox'
     AND csdm.env_is_uint(l->'page') AND (l->>'page')::numeric >= 1
     AND jsonb_typeof(l->'bbox')='array' AND jsonb_array_length(l->'bbox')=4
     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(l->'bbox') b WHERE jsonb_typeof(b)<>'number'))
  OR (csdm.env_only_keys(l, ARRAY['document','sheet','range']) AND csdm.env_is_key(l->'sheet') AND csdm.env_is_key(l->'range'))
  OR (csdm.env_only_keys(l, ARRAY['document','row','column']) AND csdm.env_is_uint(l->'row') AND csdm.env_is_uint(l->'column')
     AND (l->>'row')::numeric >= 1 AND (l->>'column')::numeric >= 1)
  OR (csdm.env_only_keys(l, ARRAY['document','pointer']) AND jsonb_typeof(l->'pointer')='string' AND (l->>'pointer') ~ '^(|/.*)$')
 ) $$;

-- The first way the envelope breaks the transport contract or its semantic
-- checks (S1 validate-contract.py), as {code, message}; NULL when it holds.
-- A broken envelope is refused whole: there is no partial receipt.
CREATE FUNCTION csdm.envelope_problem(env jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
 kinds constant text[] := ARRAY['event','stage','venue','resource','session','entry','contest','placement','duty_block','assignment','rule_profile'];
 sources text[]; ids text[]; permitted text[]; c jsonb; d jsonb; f record; l jsonb; i jsonb; s jsonb; cov jsonb;
 n int;
 bad constant text := 'CONTRACT_VIOLATION';
BEGIN
 IF jsonb_typeof(env) IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('code',bad,'message','envelope is not an object'); END IF;
 IF NOT csdm.env_only_keys(env, ARRAY['schema_version','competition_id','batch_id','adapter','source_documents','declared_scope','coverage_mode','base_revision','candidates','coverage','issues','extensions']) THEN
  RETURN jsonb_build_object('code',bad,'message','unknown top-level field: '||(SELECT string_agg(k,', ') FROM jsonb_object_keys(env) k WHERE k NOT IN ('schema_version','competition_id','batch_id','adapter','source_documents','declared_scope','coverage_mode','base_revision','candidates','coverage','issues','extensions')));
 END IF;
 IF NOT (env ?& ARRAY['schema_version','competition_id','batch_id','adapter','source_documents','declared_scope','coverage_mode','base_revision','candidates','coverage']) THEN
  RETURN jsonb_build_object('code',bad,'message','missing required field');
 END IF;
 IF env->'schema_version' IS DISTINCT FROM '"1.0"'::jsonb THEN
  RETURN jsonb_build_object('code','V02_UNKNOWN_FORMAT','message','unsupported schema_version '||coalesce(env->>'schema_version','null'));
 END IF;
 IF NOT csdm.env_is_key(env->'competition_id') THEN RETURN jsonb_build_object('code',bad,'message','competition_id'); END IF;
 IF NOT csdm.env_is_uuid(env->'batch_id') THEN RETURN jsonb_build_object('code',bad,'message','batch_id is not a uuid'); END IF;
 IF NOT (csdm.env_only_keys(env->'adapter', ARRAY['id','version']) AND csdm.env_is_key(env->'adapter'->'id')
   AND jsonb_typeof(env->'adapter'->'version')='string' AND (env->'adapter'->>'version') ~ '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$') THEN
  RETURN jsonb_build_object('code',bad,'message','adapter');
 END IF;
 IF NOT (env->'coverage_mode' IN ('"PATCH"'::jsonb,'"SNAPSHOT"'::jsonb)) THEN RETURN jsonb_build_object('code',bad,'message','coverage_mode'); END IF;
 IF NOT csdm.env_is_uint(env->'base_revision') THEN RETURN jsonb_build_object('code',bad,'message','base_revision'); END IF;

 -- source documents
 IF jsonb_typeof(env->'source_documents')<>'array' OR jsonb_array_length(env->'source_documents')<1 THEN
  RETURN jsonb_build_object('code',bad,'message','source_documents');
 END IF;
 FOR d IN SELECT * FROM jsonb_array_elements(env->'source_documents') LOOP
  IF NOT (csdm.env_only_keys(d, ARRAY['local_id','media_type','sha256','source_type','issuer','issued_at','source_version'])
    AND d ?& ARRAY['local_id','media_type','sha256','source_type'] AND csdm.env_is_key(d->'local_id')
    AND (d->>'media_type') IN ('application/pdf','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv','application/json','image/png','image/jpeg')
    AND jsonb_typeof(d->'sha256')='string' AND (d->>'sha256') ~ '^[0-9a-f]{64}$'
    AND (d->>'source_type') IN ('GENERAL_SCHEDULE','OFFICIAL_ASSIGNMENTS','COMBINED_SCHEDULE','DUTY_ROSTER','CORRECTION')
    AND (NOT d ? 'issuer' OR csdm.env_is_key(d->'issuer'))
    AND (NOT d ? 'issued_at' OR csdm.env_is_instant(d->'issued_at'))
    AND (NOT d ? 'source_version' OR csdm.env_is_key(d->'source_version'))) THEN
   RETURN jsonb_build_object('code',bad,'message','source document '||coalesce(d->>'local_id','?'));
  END IF;
 END LOOP;
 SELECT array_agg(x->>'local_id') INTO sources FROM jsonb_array_elements(env->'source_documents') x;
 IF cardinality(sources) <> (SELECT count(DISTINCT u) FROM unnest(sources) u) THEN RETURN jsonb_build_object('code',bad,'message','duplicate source'); END IF;

 -- declared scope
 s := env->'declared_scope';
 IF NOT (csdm.env_only_keys(s, ARRAY['entity_kinds','dates','event_ids','resource_ids','all_dates'])
   AND s ? 'entity_kinds' AND csdm.env_is_unique_array(s->'entity_kinds')
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s->'entity_kinds') k WHERE jsonb_typeof(k)<>'string' OR (k#>>'{}') <> ALL(kinds))
   AND ((s ? 'dates') <> (s ? 'all_dates'))
   AND (NOT s ? 'all_dates' OR s->'all_dates' = 'true'::jsonb)
   AND (NOT s ? 'dates' OR (csdm.env_is_unique_array(s->'dates') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s->'dates') x WHERE NOT csdm.env_is_date(x))))
   AND (NOT s ? 'event_ids' OR (csdm.env_is_unique_array(s->'event_ids') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s->'event_ids') x WHERE NOT csdm.env_is_uuid(x))))
   AND (NOT s ? 'resource_ids' OR (csdm.env_is_unique_array(s->'resource_ids') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s->'resource_ids') x WHERE NOT csdm.env_is_uuid(x))))) THEN
  RETURN jsonb_build_object('code','V01_BAD_SCOPE','message','declared_scope must name entity kinds and exactly one of dates or all_dates');
 END IF;
 SELECT array_agg(x#>>'{}') INTO permitted FROM jsonb_array_elements(s->'entity_kinds') x;

 -- candidates
 IF jsonb_typeof(env->'candidates')<>'array' THEN RETURN jsonb_build_object('code',bad,'message','candidates'); END IF;
 IF jsonb_array_length(env->'candidates') > 50000 THEN RETURN jsonb_build_object('code','V18_LIMIT_OR_UNSAFE','message','more than 50000 candidates'); END IF;
 FOR c IN SELECT * FROM jsonb_array_elements(env->'candidates') LOOP
  IF NOT (csdm.env_only_keys(c, ARRAY['candidate_id','entity_kind','proposed_action','identity','fields','evidence'])
    AND c ?& ARRAY['candidate_id','entity_kind','proposed_action','identity','fields','evidence']
    AND csdm.env_is_key(c->'candidate_id') AND jsonb_typeof(c->'entity_kind')='string' AND (c->>'entity_kind') = ANY(kinds)
    AND (c->>'proposed_action') IN ('UPSERT','ASSERT','CANCEL') AND jsonb_typeof(c->'proposed_action')='string'
    AND jsonb_typeof(c->'identity')='object' AND (SELECT count(*) FROM jsonb_object_keys(c->'identity')) >= 1
    AND jsonb_typeof(c->'fields')='object' AND jsonb_typeof(c->'evidence')='object' AND c->'evidence' ? 'identity') THEN
   RETURN jsonb_build_object('code',bad,'message','candidate '||coalesce(c->>'candidate_id','?'));
  END IF;
  IF NOT (c->>'entity_kind') = ANY(permitted) THEN
   RETURN jsonb_build_object('code','V01_BAD_SCOPE','message','candidate '||(c->>'candidate_id')||' is outside the declared entity kinds');
  END IF;
  FOR f IN SELECT key, value FROM jsonb_each(c->'fields') LOOP
   IF f.key !~ '^[a-z][a-z0-9_]*$' OR NOT (
      (csdm.env_only_keys(f.value, ARRAY['op','value']) AND f.value->'op'='"ASSERT"'::jsonb AND f.value ? 'value' AND jsonb_typeof(f.value->'value')<>'null')
   OR (csdm.env_only_keys(f.value, ARRAY['op','reason']) AND f.value->'op'='"CLEAR"'::jsonb AND csdm.env_is_key(f.value->'reason'))) THEN
    RETURN jsonb_build_object('code',bad,'message','candidate '||(c->>'candidate_id')||' field '||f.key);
   END IF;
  END LOOP;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(c->'evidence') k)
     IS DISTINCT FROM (SELECT array_agg(k ORDER BY k) FROM (SELECT jsonb_object_keys(c->'fields') UNION SELECT 'identity') x(k)) THEN
   RETURN jsonb_build_object('code',bad,'message','candidate '||(c->>'candidate_id')||' has missing or stray evidence');
  END IF;
  FOR f IN SELECT key, value FROM jsonb_each(c->'evidence') LOOP
   IF jsonb_typeof(f.value)<>'array' OR jsonb_array_length(f.value)<1 THEN
    RETURN jsonb_build_object('code',bad,'message','candidate '||(c->>'candidate_id')||' evidence '||f.key);
   END IF;
   FOR l IN SELECT * FROM jsonb_array_elements(f.value) LOOP
    IF NOT csdm.env_locator_ok(l, sources) THEN
     RETURN jsonb_build_object('code',bad,'message','candidate '||(c->>'candidate_id')||' evidence '||f.key||' has a bad locator or an unknown source');
    END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 SELECT array_agg(x->>'candidate_id') INTO ids FROM jsonb_array_elements(env->'candidates') x;
 IF coalesce(cardinality(ids),0) <> (SELECT count(DISTINCT u) FROM unnest(ids) u) THEN RETURN jsonb_build_object('code','V04_ID_AMBIGUOUS','message','duplicate candidate_id'); END IF;

 -- issues
 IF env ? 'issues' THEN
  IF jsonb_typeof(env->'issues')<>'array' THEN RETURN jsonb_build_object('code',bad,'message','issues'); END IF;
  FOR i IN SELECT * FROM jsonb_array_elements(env->'issues') LOOP
   IF NOT (csdm.env_only_keys(i, ARRAY['code','message','candidate_id']) AND i ?& ARRAY['code','message']
     AND csdm.env_is_key(i->'code') AND jsonb_typeof(i->'message')='string' AND length(i->>'message') <= 2000
     AND (NOT i ? 'candidate_id' OR (csdm.env_is_key(i->'candidate_id') AND (i->>'candidate_id') = ANY(coalesce(ids,'{}'))))) THEN
    RETURN jsonb_build_object('code',bad,'message','issue '||coalesce(i->>'code','?'));
   END IF;
  END LOOP;
 END IF;
 IF env ? 'extensions' AND NOT (jsonb_typeof(env->'extensions')='object'
   AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(env->'extensions') k WHERE k !~ '^[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+$')) THEN
  RETURN jsonb_build_object('code',bad,'message','extensions must be namespaced');
 END IF;

 -- coverage ledger: every observed source block is accounted for
 cov := env->'coverage';
 IF NOT (csdm.env_only_keys(cov, ARRAY['observed','emitted','ignored','unresolved','sections'])
   AND csdm.env_is_uint(cov->'observed') AND csdm.env_is_uint(cov->'emitted') AND csdm.env_is_uint(cov->'ignored') AND csdm.env_is_uint(cov->'unresolved')) THEN
  RETURN jsonb_build_object('code',bad,'message','coverage');
 END IF;
 IF (cov->>'observed')::bigint <> (cov->>'emitted')::bigint + (cov->>'ignored')::bigint + (cov->>'unresolved')::bigint THEN
  RETURN jsonb_build_object('code','V03_COVERAGE_MISMATCH','message','observed source blocks are not all accounted for');
 END IF;
 IF cov ? 'sections' THEN
  IF jsonb_typeof(cov->'sections')<>'array' THEN RETURN jsonb_build_object('code',bad,'message','coverage sections'); END IF;
  FOR i IN SELECT * FROM jsonb_array_elements(cov->'sections') LOOP
   IF NOT (csdm.env_only_keys(i, ARRAY['document','section','observed','emitted','ignored','unresolved'])
     AND csdm.env_is_key(i->'document') AND (i->>'document') = ANY(sources) AND csdm.env_is_key(i->'section')
     AND csdm.env_is_uint(i->'observed') AND csdm.env_is_uint(i->'emitted') AND csdm.env_is_uint(i->'ignored') AND csdm.env_is_uint(i->'unresolved')) THEN
    RETURN jsonb_build_object('code',bad,'message','coverage section');
   END IF;
   IF (i->>'observed')::bigint <> (i->>'emitted')::bigint + (i->>'ignored')::bigint + (i->>'unresolved')::bigint THEN
    RETURN jsonb_build_object('code','V03_COVERAGE_MISMATCH','message','section '||(i->>'section')||' does not balance');
   END IF;
  END LOOP;
  SELECT count(*) - count(DISTINCT (x->>'document', x->>'section')) INTO n FROM jsonb_array_elements(cov->'sections') x;
  IF n > 0 THEN RETURN jsonb_build_object('code',bad,'message','duplicate coverage section'); END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('observed'),('emitted'),('ignored'),('unresolved')) k(k)
    WHERE (cov->>k)::bigint <> (SELECT coalesce(sum((x->>k)::bigint),0) FROM jsonb_array_elements(cov->'sections') x)) THEN
   RETURN jsonb_build_object('code','V03_COVERAGE_MISMATCH','message','section totals do not match the ledger');
  END IF;
 END IF;
 RETURN NULL;
END $$;

-- Digest of what the adapter asserted, without the adapter's own batch_id: the
-- same document read the same way under the same scope digests the same.
CREATE FUNCTION csdm.envelope_digest(env jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT encode(sha256(convert_to((env - 'batch_id')::text,'UTF8')),'hex') $$;

-- receive_batch(envelope, documents)
--   documents: the server's upload record, one object per stored file:
--   {local_id, sha256, byte_count, media_type, object_key, original_name[, issuer][, issued_at]}
-- Returns {status, batch_id, ...} on receipt, or {status:'REJECTED', code, message}.
-- A refusal writes nothing but its own audit event.
CREATE FUNCTION csdm.receive_batch(envelope jsonb, documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
 actor uuid; comp text; problem jsonb; dig text; existing uuid; b uuid := gen_random_uuid();
 d jsonb; e jsonb; doc_id uuid; reused boolean; docmap jsonb := '{}'; docs_out jsonb := '[]';
 c jsonb; i jsonb; sev text; n_cand int; counts jsonb; srv_issuer text;
 rejected_code text; rejected_msg text;
BEGIN
 PERFORM csdm.s3_require_isolated();
 comp := envelope->>'competition_id';
 BEGIN
  -- Who: from the authenticated context only. RC12: import is admin, schedule.manage.
  actor := auth.uid();
  IF actor IS NULL OR NOT public.ttr_is_admin() THEN
   RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='V12_AUTH_DENIED', DETAIL='importing requires schedule.manage';
  END IF;
  IF pg_column_size(envelope) > 32*1024*1024 THEN
   RAISE EXCEPTION USING MESSAGE='V18_LIMIT_OR_UNSAFE', DETAIL='envelope larger than 32 MiB';
  END IF;
  problem := csdm.envelope_problem(envelope);
  IF problem IS NOT NULL THEN RAISE EXCEPTION USING MESSAGE=problem->>'code', DETAIL=problem->>'message'; END IF;

  -- Which competition: a resolved target the server knows, never created here.
  PERFORM 1 FROM csdm.competition_state WHERE competition_id = comp;
  IF NOT FOUND THEN RAISE EXCEPTION USING MESSAGE='V01_BAD_SCOPE', DETAIL='unknown competition '||comp; END IF;
  IF (envelope->>'base_revision')::bigint > (SELECT revision_no FROM csdm.competition_state WHERE competition_id = comp) THEN
   RAISE EXCEPTION USING MESSAGE='V01_BAD_SCOPE', DETAIL='base_revision is ahead of the competition';
  END IF;

  -- The server's upload record and the envelope must describe the same bytes.
  IF jsonb_typeof(documents) IS DISTINCT FROM 'array'
  OR (SELECT array_agg(x->>'local_id' ORDER BY x->>'local_id') FROM jsonb_array_elements(documents) x)
     IS DISTINCT FROM (SELECT array_agg(x->>'local_id' ORDER BY x->>'local_id') FROM jsonb_array_elements(envelope->'source_documents') x) THEN
   RAISE EXCEPTION USING MESSAGE='V14_SOURCE_CONFLICT', DETAIL='stored documents and envelope sources differ';
  END IF;
  FOR e IN SELECT * FROM jsonb_array_elements(envelope->'source_documents') LOOP
   SELECT x INTO d FROM jsonb_array_elements(documents) x WHERE x->>'local_id' = e->>'local_id';
   IF d->>'sha256' IS DISTINCT FROM e->>'sha256' OR d->>'media_type' IS DISTINCT FROM e->>'media_type' THEN
    RAISE EXCEPTION USING MESSAGE='V14_SOURCE_CONFLICT', DETAIL='document '||(e->>'local_id')||': digest or media type differs from the stored bytes';
   END IF;
   IF NOT csdm.env_is_uint(d->'byte_count') OR (d->>'byte_count')::bigint < 1 OR NOT csdm.env_is_key(d->'object_key') OR NOT csdm.env_is_key(d->'original_name') THEN
    RAISE EXCEPTION USING MESSAGE='CONTRACT_VIOLATION', DETAIL='upload record for '||(e->>'local_id')||' is incomplete';
   END IF;
   -- Issuer is an authority fact (S3 §6.2 keys classifications by it): the
   -- server's record wins, and an envelope that contradicts it is refused.
   srv_issuer := coalesce(d->>'issuer', e->>'issuer');
   IF d ? 'issuer' AND e ? 'issuer' AND d->>'issuer' <> e->>'issuer' THEN
    RAISE EXCEPTION USING MESSAGE='V14_SOURCE_CONFLICT', DETAIL='document '||(e->>'local_id')||': issuer differs from the upload record';
   END IF;

   SELECT id INTO doc_id FROM csdm.source_document WHERE competition_id = comp AND sha256 = e->>'sha256';
   reused := FOUND;
   IF reused THEN
    -- Same bytes already held: source documents are immutable, so the earlier row stands.
    IF EXISTS (SELECT 1 FROM csdm.source_document WHERE id = doc_id
      AND (byte_count <> (d->>'byte_count')::bigint OR media_type <> e->>'media_type'
           OR issuer IS DISTINCT FROM coalesce(srv_issuer, issuer))) THEN
     RAISE EXCEPTION USING MESSAGE='V14_SOURCE_CONFLICT', DETAIL='document '||(e->>'local_id')||' contradicts the stored copy with the same digest';
    END IF;
   ELSE
    IF EXISTS (SELECT 1 FROM csdm.source_document WHERE object_key = d->>'object_key') THEN
     RAISE EXCEPTION USING MESSAGE='V14_SOURCE_CONFLICT', DETAIL='object key already holds different bytes';
    END IF;
    INSERT INTO csdm.source_document(competition_id, sha256, media_type, object_key, byte_count, original_name, issuer, issued_at)
    VALUES (comp, e->>'sha256', e->>'media_type', d->>'object_key', (d->>'byte_count')::bigint, d->>'original_name',
            srv_issuer, coalesce(d->>'issued_at', e->>'issued_at')::timestamptz)
    RETURNING id INTO doc_id;
   END IF;
   docmap := docmap || jsonb_build_object(e->>'local_id', doc_id);
   docs_out := docs_out || jsonb_build_array(jsonb_build_object('local_id', e->>'local_id', 'document_id', doc_id, 'reused', reused));
  END LOOP;

  -- The same reading of the same documents under the same scope, still open,
  -- is the same draft: hand it back rather than queue a duplicate.
  dig := csdm.envelope_digest(envelope);
  SELECT a.batch_id INTO existing FROM csdm.audit_event a JOIN csdm.import_batch ib ON ib.id = a.batch_id
   WHERE a.competition_id = comp AND a.event_type = 'S3_BATCH_RECEIVED' AND a.detail->>'envelope_sha256' = dig
     AND ib.status IN ('NORMALIZED','RESOLVING','WAITING_RESOLUTION','VALIDATING','PREVIEW_READY')
   ORDER BY a.id DESC LIMIT 1;
  IF existing IS NOT NULL THEN
   INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
   VALUES (comp, existing, actor, 'S3_BATCH_RECEIVE_REUSED', jsonb_build_object('envelope_sha256', dig, 'adapter_batch_id', envelope->>'batch_id'));
   RETURN jsonb_build_object('status', (SELECT status FROM csdm.import_batch WHERE id = existing), 'batch_id', existing, 'reused', true);
  END IF;

  INSERT INTO csdm.import_batch(id, competition_id, actor_id, origin, adapter_id, adapter_version, schema_version, base_revision, scope, coverage_mode, status)
  VALUES (b, comp, actor, 'document', envelope->'adapter'->>'id', envelope->'adapter'->>'version', envelope->>'schema_version',
          (envelope->>'base_revision')::bigint, envelope->'declared_scope', envelope->>'coverage_mode', 'RECEIVED');
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (comp, b, actor, 'S3_BATCH_STATUS', jsonb_build_object('to','RECEIVED'));

  INSERT INTO csdm.batch_document(competition_id, batch_id, document_id, source_type, local_id)
  SELECT comp, b, (docmap->>(x->>'local_id'))::uuid, x->>'source_type', x->>'local_id' FROM jsonb_array_elements(envelope->'source_documents') x;

  -- One row per candidate, the candidate exactly as stated.
  INSERT INTO csdm.candidate(competition_id, batch_id, candidate_key, entity_kind, assertion)
  SELECT comp, b, x->>'candidate_id', x->>'entity_kind', x FROM jsonb_array_elements(envelope->'candidates') x;
  GET DIAGNOSTICS n_cand = ROW_COUNT;

  FOR i IN SELECT * FROM jsonb_array_elements(coalesce(envelope->'issues','[]')) LOOP
   sev := csdm.adapter_issue_severity(i->>'code');
   INSERT INTO csdm.import_issue(competition_id, batch_id, candidate_key, code, severity, detail)
   VALUES (comp, b, i->>'candidate_id', i->>'code', coalesce(sev,'blocker'),
           jsonb_build_object('message', i->>'message', 'origin', 'adapter', 'severity_mapped', sev IS NOT NULL));
  END LOOP;

  UPDATE csdm.import_batch SET status = 'NORMALIZED' WHERE id = b;
  SELECT jsonb_build_object(
    'blocker', count(*) FILTER (WHERE severity='blocker'),
    'warning', count(*) FILTER (WHERE severity='warning'),
    'info', count(*) FILTER (WHERE severity='info'),
    'unmapped', count(*) FILTER (WHERE NOT (detail->>'severity_mapped')::boolean))
  INTO counts FROM csdm.import_issue WHERE batch_id = b;
  -- Extraction ran in the adapter, outside the server; the batch arrives
  -- already extracted, so it goes straight from RECEIVED to NORMALIZED.
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (comp, b, actor, 'S3_BATCH_RECEIVED', jsonb_build_object(
    'envelope_sha256', dig, 'adapter_batch_id', envelope->>'batch_id',
    'coverage', envelope->'coverage', 'extensions', coalesce(envelope->'extensions','{}'),
    'candidates', n_cand, 'issues', counts));
  INSERT INTO csdm.audit_event(competition_id, batch_id, actor_id, event_type, detail)
  VALUES (comp, b, actor, 'S3_BATCH_STATUS', jsonb_build_object('from','RECEIVED','to','NORMALIZED','extraction','adapter'));

  RETURN jsonb_build_object('status','NORMALIZED','batch_id',b,'reused',false,'candidates',n_cand,'issues',counts,'documents',docs_out);
 EXCEPTION WHEN raise_exception THEN
  -- Everything above is undone; the refusal itself is kept.
  GET STACKED DIAGNOSTICS rejected_code = MESSAGE_TEXT, rejected_msg = PG_EXCEPTION_DETAIL;
  INSERT INTO csdm.audit_event(competition_id, actor_id, event_type, detail)
  VALUES ((SELECT competition_id FROM csdm.competition_state WHERE competition_id = comp), actor, 'S3_BATCH_REJECTED',
          jsonb_build_object('code', rejected_code, 'message', rejected_msg, 'envelope_sha256',
            CASE WHEN jsonb_typeof(envelope)='object' THEN csdm.envelope_digest(envelope) END));
  RETURN jsonb_build_object('status','REJECTED','code',rejected_code,'message',rejected_msg);
 END;
END $$;

-- No caller outside the sandbox owner. S3 exposes no API in its first cut.
REVOKE ALL ON FUNCTION csdm.s3_require_isolated(), csdm.adapter_issue_severity(text), csdm.env_is_key(jsonb),
 csdm.env_is_uint(jsonb), csdm.env_only_keys(jsonb,text[]), csdm.env_is_date(jsonb), csdm.env_is_uuid(jsonb),
 csdm.env_is_instant(jsonb), csdm.env_is_unique_array(jsonb), csdm.env_locator_ok(jsonb,text[]),
 csdm.envelope_problem(jsonb), csdm.envelope_digest(jsonb), csdm.receive_batch(jsonb,jsonb)
 FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
