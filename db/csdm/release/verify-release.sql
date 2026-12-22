-- S7 release checks, after apply and before the switch is turned on.
\set ON_ERROR_STOP 1
BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog, public;
DO $$
DECLARE r text;
BEGIN
 IF (SELECT enabled FROM csdm.engine_gate) THEN RAISE EXCEPTION 'the engine is switched on'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.competition_state WHERE write_mode <> 'legacy') THEN RAISE EXCEPTION 'write_mode is not legacy'; END IF;
 IF (SELECT public FROM storage.buckets WHERE id = 'csdm-sources') IS DISTINCT FROM false THEN RAISE EXCEPTION 'bucket missing or public'; END IF;
 IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND (qual ILIKE '%csdm-sources%' OR with_check ILIKE '%csdm-sources%')) THEN RAISE EXCEPTION 'a storage policy opens the bucket'; END IF;
 -- What each API role may execute: exactly the design.
 FOR r IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role') LOOP
  IF has_schema_privilege(r, 'csdm', 'USAGE') THEN RAISE EXCEPTION 'csdm usable by %', r; END IF;
 END LOOP;
 IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'csdm_api'::regnamespace AND has_function_privilege('anon', p.oid, 'EXECUTE')) THEN RAISE EXCEPTION 'anon executes csdm_api'; END IF;
 IF (SELECT array_agg(proname ORDER BY proname) FROM pg_proc p WHERE p.pronamespace = 'csdm_api'::regnamespace AND has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    IS DISTINCT FROM ARRAY['record_upload','retention_deleted','retention_notified','retention_plan']::name[] THEN RAISE EXCEPTION 'service_role surface differs from the design'; END IF;
 IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'csdm_api'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE') AND NOT p.prosecdef) THEN RAISE EXCEPTION 'a browser-callable function is not SECURITY DEFINER'; END IF;
 IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace IN ('csdm'::regnamespace, 'csdm_api'::regnamespace) AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, '{}')) c WHERE c LIKE 'search_path=%'))
 THEN RAISE EXCEPTION 'a function has no pinned search_path'; END IF;
END $$;
COMMIT;
\echo RELEASE CHECKS PASS
