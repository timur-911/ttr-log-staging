-- Disposable restore ONLY. No live/canonical rollback, no public drops.
BEGIN;
DO $$ BEGIN
 IF current_setting('csdm.s2_isolated',true) IS DISTINCT FROM 'on'
 OR current_database()<>'postgres' OR current_user<>'postgres'
 OR EXISTS(SELECT 1 FROM csdm.competition_state WHERE write_mode<>'legacy' OR revision_no<>1)
 OR EXISTS(SELECT 1 FROM csdm.import_batch WHERE origin<>'migration')
 OR EXISTS(SELECT 1 FROM csdm.commit_receipt)
 THEN RAISE EXCEPTION 'Refusing non-shadow rollback'; END IF;
 IF EXISTS(SELECT 1 FROM pg_depend d JOIN pg_class p ON p.oid=d.objid JOIN pg_class r ON r.oid=d.refobjid WHERE p.relnamespace='public'::regnamespace AND r.relnamespace='csdm'::regnamespace)
 OR EXISTS(SELECT 1 FROM pg_rewrite w JOIN pg_class p ON p.oid=w.ev_class JOIN pg_depend d ON d.objid=w.oid JOIN pg_class r ON r.oid=d.refobjid WHERE p.relnamespace='public'::regnamespace AND r.relnamespace='csdm'::regnamespace)
 THEN RAISE EXCEPTION 'public dependencies on csdm'; END IF;
END $$;
-- Only drop on fresh disposable test after archived manifest; no production path.
DROP SCHEMA csdm CASCADE;
COMMIT;
