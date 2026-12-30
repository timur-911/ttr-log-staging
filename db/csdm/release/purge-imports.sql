-- Removes every document import of one tournament of the app from csdm and
-- returns it to its baseline (the revision written from public by the S2
-- backfill, origin 'migration'), which is kept as it is.
--   psql -v comp=<competition_id> -f purge-imports.sql
-- Deleted: the import batches of origin other than 'migration', their
-- documents, uploads, candidates, evidence, issues, plans, approvals,
-- receipts and revisions; the entities those revisions created (duties,
-- assignments, resources...) with their keys and deltas; the competition's
-- printed numbers (reference_alias, printed_person, alias_withdrawn,
-- duty_label_map) and its audit events other than the baseline's.
-- Refused if an import changed or deleted a baseline entity (only creations
-- can be removed this way). public, core and the umpire registry are not
-- touched. Source PDFs in storage are removed in the dashboard.
\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL csdm.release = 'csdm-v1';
SELECT set_config('csdm.purge_comp', :'comp', true);
DO $$
DECLARE
  comp text := current_setting('csdm.purge_comp');
  base bigint; n bigint; total bigint := 0;
  -- entities created by the imports, children first
  kinds text[] := ARRAY['assignment','placement','duty_block','entry','rule_profile','contest','stage','event','session','resource','venue'];
  k text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = comp) THEN RAISE EXCEPTION 'no tournament % in csdm', comp; END IF;
  SELECT max(r.revision_no) INTO base FROM csdm.revision r JOIN csdm.import_batch b ON b.id = r.batch_id
   WHERE r.competition_id = comp AND b.origin = 'migration';
  IF base IS NULL THEN RAISE EXCEPTION '% has no baseline revision: use purge-competition', comp; END IF;
  IF EXISTS (SELECT 1 FROM csdm.revision r WHERE r.competition_id = comp AND r.revision_no <= base
              AND NOT EXISTS (SELECT 1 FROM csdm.import_batch b WHERE b.id = r.batch_id AND b.origin = 'migration')) THEN
    RAISE EXCEPTION 'an import precedes the baseline of %; not removed', comp; END IF;
  IF EXISTS (SELECT 1 FROM csdm.entity_delta d WHERE d.competition_id = comp AND d.revision_no > base AND d.operation <> 'create'
              AND (d.entity_kind, d.entity_id) IN (SELECT entity_kind, entity_id FROM csdm.entity_delta WHERE competition_id = comp AND revision_no <= base)) THEN
    RAISE EXCEPTION 'an import of % changed a baseline entity; not removed', comp; END IF;

  CREATE TEMP TABLE _b ON COMMIT DROP AS SELECT id FROM csdm.import_batch WHERE competition_id = comp AND origin <> 'migration';
  CREATE TEMP TABLE _r ON COMMIT DROP AS SELECT revision_no FROM csdm.revision WHERE competition_id = comp AND revision_no > base;
  CREATE TEMP TABLE _d ON COMMIT DROP AS SELECT id FROM csdm.entity_delta WHERE competition_id = comp AND revision_no > base;
  CREATE TEMP TABLE _e ON COMMIT DROP AS SELECT DISTINCT entity_kind, entity_id FROM csdm.entity_delta
    WHERE competition_id = comp AND revision_no > base AND operation = 'create';

  DELETE FROM csdm.commit_receipt WHERE competition_id = comp AND (revision_no IN (SELECT revision_no FROM _r) OR plan_id IN (SELECT id FROM csdm.import_plan WHERE batch_id IN (SELECT id FROM _b))); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.review_context WHERE competition_id = comp AND revision_no IN (SELECT revision_no FROM _r); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.field_evidence WHERE competition_id = comp AND (delta_id IN (SELECT id FROM _d)
     OR evidence_id IN (SELECT id FROM csdm.evidence WHERE batch_id IN (SELECT id FROM _b))); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.entity_delta WHERE id IN (SELECT id FROM _d); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  FOREACH k IN ARRAY kinds LOOP
    EXECUTE format('DELETE FROM csdm.%I WHERE competition_id = $1 AND id::text IN (SELECT entity_id::text FROM _e WHERE entity_kind = $2)', k) USING comp, k;
    GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
    IF n > 0 THEN RAISE NOTICE 'deleted % from %', n, k; END IF;
  END LOOP;
  DELETE FROM csdm.external_identity x USING _e WHERE x.competition_id = comp AND x.entity_kind = _e.entity_kind AND x.entity_id::text = _e.entity_id::text; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.entity_key x USING _e WHERE x.competition_id = comp AND x.entity_kind = _e.entity_kind AND x.entity_id::text = _e.entity_id::text; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.audit_event WHERE competition_id = comp AND (batch_id IS NULL OR batch_id IN (SELECT id FROM _b)); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.revision WHERE competition_id = comp AND revision_no IN (SELECT revision_no FROM _r); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  RAISE NOTICE 'deleted % revisions', n;
  DELETE FROM csdm.approval WHERE competition_id = comp AND plan_id IN (SELECT id FROM csdm.import_plan WHERE batch_id IN (SELECT id FROM _b)); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.import_plan WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.resolution WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.import_issue WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.evidence WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.candidate WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.batch_document WHERE batch_id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.upload WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.import_batch WHERE id IN (SELECT id FROM _b); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  RAISE NOTICE 'deleted % import batches', n;
  DELETE FROM csdm.source_document s WHERE competition_id = comp AND NOT EXISTS (SELECT 1 FROM csdm.batch_document bd WHERE bd.document_id = s.id); GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.reference_alias WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  RAISE NOTICE 'deleted % printed numbers', n;
  DELETE FROM csdm.printed_person WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.alias_withdrawn WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.duty_label_map WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  DELETE FROM csdm.retention_notice WHERE competition_id = comp; GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
  IF to_regclass('csdm.entered_match') IS NOT NULL THEN EXECUTE 'DELETE FROM csdm.entered_match WHERE competition_id = $1' USING comp; END IF;
  UPDATE csdm.competition_state SET revision_no = base WHERE competition_id = comp;
  RAISE NOTICE 'tournament % back to its baseline, revision %', comp, base;
  RAISE NOTICE 'PURGE PASS: % rows', total;
END $$;
COMMIT;
