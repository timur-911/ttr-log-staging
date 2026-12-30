-- Removes one tournament's imported data from csdm, and nothing else.
--   psql -v comp=<competition_id> -v drop_tournament=on|off -f purge-competition.sql
-- Every row of every csdm table that carries this competition_id is deleted,
-- in an order the foreign keys allow, in one transaction. public, core, the
-- umpire registry (registry_person, registry_event_umpire) and other
-- tournaments are not touched. The source PDFs in storage are not deleted
-- here: the Storage API removes them (purge-competition.sh does).
-- drop_tournament=on also removes the tournament itself (csdm.competition and
-- its competition_state), for a tournament added from the import page. For a
-- tournament of the app (public.competitions) it must be off: its
-- competition_state stays, reset to revision 0.
\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL csdm.release = 'csdm-v1';
SELECT set_config('csdm.purge_comp', :'comp', true), set_config('csdm.purge_drop', :'drop_tournament', true);
DO $$
DECLARE
  comp text := current_setting('csdm.purge_comp');
  drop_it boolean := current_setting('csdm.purge_drop') = 'on';
  own boolean;
  t text; n bigint; total bigint := 0;
  -- Children before parents (csdm foreign keys as of migration 15).
  ordered text[] := ARRAY['commit_receipt','review_context','field_evidence','entity_delta','external_identity','entity_key',
    'legacy_match_map','assignment','placement','duty_block','bout_player','contest_side','entry_member','entry','rule_profile',
    'contest','stage','event','session','resource','venue','audit_event','revision','approval','import_plan','resolution',
    'import_issue','evidence','candidate','batch_document','upload','import_batch','source_document','reference_alias',
    'alias_withdrawn','printed_person','duty_label_map','retention_notice','registry_event_link',
    'schedule_publication','entered_match'];
  rest text[];
BEGIN
  IF NOT EXISTS (SELECT 1 FROM csdm.competition_state WHERE competition_id = comp) THEN
    RAISE EXCEPTION 'no tournament % in csdm', comp; END IF;
  own := EXISTS (SELECT 1 FROM csdm.competition WHERE competition_id = comp);
  IF drop_it AND NOT own THEN RAISE EXCEPTION '% is a tournament of the app: run with drop_tournament=off', comp; END IF;
  -- Any csdm table with a competition_id that the list above does not know stops the purge.
  SELECT array_agg(c.table_name::text) INTO rest FROM information_schema.columns c
    JOIN information_schema.tables x ON x.table_schema = c.table_schema AND x.table_name = c.table_name AND x.table_type = 'BASE TABLE'
   WHERE c.table_schema = 'csdm' AND c.column_name = 'competition_id'
     AND c.table_name::text <> ALL (ordered || ARRAY['competition','competition_state']);
  IF rest IS NOT NULL THEN RAISE EXCEPTION 'tables not covered by the purge: %', rest; END IF;
  FOREACH t IN ARRAY ordered LOOP
    IF to_regclass('csdm.' || t) IS NULL THEN CONTINUE; END IF;
    EXECUTE format('DELETE FROM csdm.%I WHERE competition_id = $1', t) USING comp;
    GET DIAGNOSTICS n = ROW_COUNT; total := total + n;
    IF n > 0 THEN RAISE NOTICE 'deleted % from %', n, t; END IF;
  END LOOP;
  IF drop_it THEN
    DELETE FROM csdm.competition WHERE competition_id = comp;
    DELETE FROM csdm.competition_state WHERE competition_id = comp;
    RAISE NOTICE 'tournament % removed', comp;
  ELSE
    UPDATE csdm.competition_state SET revision_no = 0 WHERE competition_id = comp;
    RAISE NOTICE 'tournament % kept, at revision 0', comp;
  END IF;
  RAISE NOTICE 'PURGE PASS: % rows', total;
END $$;
COMMIT;
