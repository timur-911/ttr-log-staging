-- S7 release preflight. Read-only: reports what the release would meet, and
-- refuses (raises) on anything that makes it unsafe to start.
\set ON_ERROR_STOP 1
BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog, public;
DO $$
DECLARE missing text[];
BEGIN
 IF current_setting('server_version_num')::int/10000 <> 17 THEN RAISE EXCEPTION 'PostgreSQL 17 expected, found %', current_setting('server_version'); END IF;
 IF current_database() <> 'postgres' OR current_user <> 'postgres' THEN RAISE EXCEPTION 'connect to database postgres as postgres'; END IF;
 SELECT array_agg(t) INTO missing FROM unnest(ARRAY['public.competitions','public.team_matches','public.officials','public.profiles','public.ttr_reviews','storage.buckets','auth.users']) t
  WHERE to_regclass(t) IS NULL;
 IF missing IS NOT NULL THEN RAISE EXCEPTION 'missing: %', missing; END IF;
 IF to_regnamespace('csdm') IS NOT NULL THEN RAISE EXCEPTION 'csdm already exists: this release installs it, it does not upgrade it'; END IF;
 -- Name lookups, not ::regnamespace: a cast is evaluated even when the schema is absent.
 IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'csdm_api')
 OR EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'csdm_api')
 THEN RAISE EXCEPTION 'csdm_api exists and is not empty'; END IF;
 IF EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'csdm-sources') THEN RAISE EXCEPTION 'bucket csdm-sources already exists'; END IF;
 IF EXISTS (SELECT 1 FROM public.competitions c WHERE NOT EXISTS (SELECT 1 FROM pg_timezone_names z WHERE z.name = c.timezone)) THEN RAISE EXCEPTION 'a competition has an unknown time zone'; END IF;
END $$;
SELECT 'competitions' AS what, count(*)::text AS n FROM public.competitions
UNION ALL SELECT 'team_matches', count(*)::text FROM public.team_matches
UNION ALL SELECT 'officials', count(*)::text FROM public.officials
UNION ALL SELECT 'reviews', count(*)::text FROM public.ttr_reviews
UNION ALL SELECT 'admins with email', count(*)::text FROM public.profiles p JOIN auth.users u ON u.id = p.user_id WHERE p.role = 'admin' AND u.email IS NOT NULL
UNION ALL SELECT 'pg_cron available', (EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron'))::text
UNION ALL SELECT 'pg_net available', (EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_net'))::text
UNION ALL SELECT 'csdm_api schema present (must be, empty, before the API exposes it)', (to_regnamespace('csdm_api') IS NOT NULL)::text;
COMMIT;
\echo PREFLIGHT PASS
