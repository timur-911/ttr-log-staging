-- S7 rollback of the shadow release. public is never touched. Refuses while
-- the engine is on, and refuses to discard engine history unless the runner
-- says so (-v discard_shadow=yes): in shadow mode nothing outside csdm reads
-- that history, but it is still the record of what was imported.
-- The bucket is emptied and removed through the Storage API by the runner
-- before this, because Storage owns its objects.
\set ON_ERROR_STOP 1
SET client_min_messages = warning;
\if :{?discard_shadow}
\else
\set discard_shadow no
\endif
\if :{?check_only}
\else
\set check_only no
\endif
SELECT (:'check_only' = 'yes') AS check_only_mode \gset
BEGIN;
SELECT set_config('csdm.rollback_check_only', :'check_only', true);
DO $$ BEGIN
 IF (SELECT enabled FROM csdm.engine_gate) THEN RAISE EXCEPTION 'switch the engine off first (gate.sql)'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.competition_state WHERE write_mode <> 'legacy') THEN RAISE EXCEPTION 'not a shadow release: write_mode moved'; END IF;
 IF EXISTS (SELECT 1 FROM pg_depend d JOIN pg_class p ON p.oid = d.objid JOIN pg_class r ON r.oid = d.refobjid
            WHERE p.relnamespace = 'public'::regnamespace AND r.relnamespace = 'csdm'::regnamespace) THEN RAISE EXCEPTION 'public depends on csdm'; END IF;
 IF current_setting('csdm.rollback_check_only', true) IS DISTINCT FROM 'yes'
 AND EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'csdm-sources') THEN RAISE EXCEPTION 'empty the bucket through the Storage API first'; END IF;
END $$;
SELECT (SELECT count(*) FROM csdm.commit_receipt) AS engine_commits \gset
SELECT (:engine_commits = 0 OR :'discard_shadow' = 'yes') AS may_drop \gset
\if :check_only_mode
\if :may_drop
\echo ROLLBACK CHECK PASS
ROLLBACK;
\q
\endif
\endif
\if :may_drop
\else
\echo 'engine commits exist; rerun with -v discard_shadow=yes to discard the shadow history'
SELECT 1/0;
\endif
DO $$ DECLARE f record; BEGIN
 FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p WHERE p.pronamespace = 'csdm_api'::regnamespace LOOP EXECUTE 'DROP FUNCTION ' || f.sig; END LOOP;
END $$;
DROP SCHEMA csdm CASCADE;
COMMIT;
\echo ROLLBACK PASS (csdm dropped; csdm_api left empty for the API configuration to be reverted)
