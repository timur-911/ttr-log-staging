-- S3 — a batch remembers which of its documents the envelope called "doc1".
-- Owner decision of 21 December 2026: batch_document gains local_id, so that
-- every later step (plan, evidence) can turn an envelope locator into the
-- stored document without reading the audit trail. Additive, no new table.
-- Isolated restore ONLY. Not a production migration.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regclass('csdm.batch_document') IS NULL
 THEN RAISE EXCEPTION 'S3 requires the S2 foundation on an explicit isolated PostgreSQL 17 restore'; END IF;
 -- S2 never writes batch_document; a row here means something else did, and
 -- its local id cannot be invented after the fact.
 IF EXISTS (SELECT 1 FROM csdm.batch_document) THEN
  RAISE EXCEPTION 'batch_document already has rows; their local ids are unknown and will not be guessed';
 END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

ALTER TABLE csdm.batch_document
 ADD COLUMN local_id text NOT NULL CHECK (length(local_id) BETWEEN 1 AND 256 AND local_id ~ '\S'),
 ADD CONSTRAINT batch_document_local_id UNIQUE (competition_id, batch_id, local_id);
COMMIT;
