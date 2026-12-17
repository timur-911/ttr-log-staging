\set ON_ERROR_STOP on
\ir capture.sql
\set original_profiles :snapshot_profiles
\set original_schema :snapshot_schema
\set original_data :snapshot_data
\set migrated_profiles :snapshot_migrated_profiles
\set expected_profiles :original_profiles
\set expected_schema :original_schema
\set expected_data :original_data
\ir forward.sql
\ir validate.sql
\ir capture.sql
SELECT (:'snapshot_profiles'=:'migrated_profiles' AND :'snapshot_data'=:'original_data' AND :'snapshot_schema'<>:'original_schema') AS ok \gset
\if :ok
\else
  \quit 1
\endif
\set forward_schema :snapshot_schema
\echo PASS M01 full-schema forward and unchanged data
\set expected_profiles :snapshot_profiles
\set expected_schema :snapshot_schema
\set expected_data :snapshot_data
\ir rollback.sql
\ir capture.sql
SELECT (:'snapshot_profiles'=:'original_profiles' AND :'snapshot_schema'=:'original_schema' AND :'snapshot_data'=:'original_data') AS ok \gset
\if :ok
\else
  \quit 1
\endif
\ir ../verify-baseline.sql
\echo PASS M02 exact rollback and all 13 baseline catalog checks
\set expected_profiles :original_profiles
\set expected_schema :original_schema
\set expected_data :original_data
\ir forward.sql
\ir validate.sql
\ir capture.sql
SELECT (:'snapshot_profiles'=:'migrated_profiles' AND :'snapshot_schema'=:'forward_schema' AND :'snapshot_data'=:'original_data') AS ok \gset
\if :ok
\else
  \quit 1
\endif
DO $$ BEGIN
IF (select count(*) from public.ttr_reviews)<>8 OR (select count(*) from public.ttr_analytics_observations)<>10 OR (select count(*) from public.ttr_analytics_angle_observations)<>6 THEN RAISE EXCEPTION 'Synthetic dataset counts changed'; END IF;
END $$;
\echo PASS M03 repeated forward identical schema and preserved synthetic data
\echo FULL SCHEMA REHEARSAL PASS
