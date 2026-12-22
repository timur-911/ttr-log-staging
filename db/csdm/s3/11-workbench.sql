-- S3 workbench reads. The page shows each open issue with the cells it holds
-- back, and links the batch's source files; queue now returns both.
-- Read-only, admin-only, no new grants. Isolated restore ONLY.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR to_regprocedure('csdm_api.retention_plan(timestamptz)') IS NULL
 THEN RAISE EXCEPTION 'S3 workbench reads require S3 retention on an explicit isolated restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

CREATE OR REPLACE FUNCTION csdm_api.queue(batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
 PERFORM csdm_api.gate();
 RETURN jsonb_build_object(
  'batch', (SELECT jsonb_build_object('id', id, 'competition_id', competition_id, 'status', status, 'coverage_mode', coverage_mode, 'origin', origin, 'scope', scope)
            FROM csdm.import_batch WHERE id = batch),
  'issues', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'severity', severity, 'candidate_key', candidate_key, 'detail', detail) ORDER BY severity, code, id), '[]')
             FROM csdm.import_issue WHERE batch_id = batch AND resolved_at IS NULL),
  'alias_proposals', csdm.alias_proposals(batch),
  -- every cell an open issue names, as the document stated it, with the decision already recorded
  'candidates', (SELECT coalesce(jsonb_object_agg(c.candidate_key, jsonb_build_object(
       'identity', c.assertion->'identity', 'officials', c.assertion->'fields'->'officials'->'value',
       'match', c.assertion->'fields'->'match_identity'->'value', 'decision', csdm.candidate_decision(batch, c.candidate_key))), '{}')
     FROM csdm.candidate c
     WHERE c.batch_id = batch AND EXISTS (SELECT 1 FROM csdm.import_issue i WHERE i.batch_id = batch AND i.resolved_at IS NULL
       AND (i.candidate_key = c.candidate_key OR coalesce(i.detail->'candidates', '[]') ? c.candidate_key))),
  'documents', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', sd.id, 'original_name', sd.original_name, 'sha256', sd.sha256,
       'byte_count', sd.byte_count, 'bytes_deleted_at', sd.bytes_deleted_at) ORDER BY sd.original_name), '[]')
     FROM csdm.batch_document bd JOIN csdm.source_document sd ON sd.id = bd.document_id WHERE bd.batch_id = batch));
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('queue', SQLSTATE, SQLERRM); END $$;
REVOKE ALL ON FUNCTION csdm_api.queue(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.queue(uuid) TO authenticated;
COMMIT;
