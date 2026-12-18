-- S1 read-only manifest; run separately against source/restore under trusted operator.
-- Contains only aggregate hashes/counts, NOT row contents. Never commit raw backup.
-- Repeatable read snapshot and explicit UTC; compare only same PostgreSQL canonical
-- representation/version. Capture schema/policies/grants separately via pg_dump.
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL DateStyle = 'ISO, YMD';
SET LOCAL extra_float_digits = 3;
WITH datasets AS (
 SELECT 'competitions' AS dataset, id AS key, to_jsonb(t) AS row_json FROM public.competitions t
 UNION ALL SELECT 'team_matches',id::text,to_jsonb(t) FROM public.team_matches t
 UNION ALL SELECT 'players',id::text,to_jsonb(t) FROM public.players t
 UNION ALL SELECT 'officials',id::text,to_jsonb(t) FROM public.officials t
 UNION ALL SELECT 'teams',code,to_jsonb(t) FROM public.teams t
 UNION ALL SELECT 'competition_entries',jsonb_build_array(competition_id,player_id)::text,to_jsonb(t) FROM public.competition_entries t
 UNION ALL SELECT 'native_reviews',id::text,to_jsonb(t) FROM public.ttr_reviews t
 UNION ALL SELECT 'supplemental_physical',jsonb_build_array(snapshot_id,sheet,source_cell,kind)::text,to_jsonb(t) FROM public.ttr_supplemental_reviews t
 UNION ALL SELECT 'combined',jsonb_build_array(competition_id,observation_key)::text,to_jsonb(t) FROM public.ttr_analytics_observations t
 UNION ALL SELECT 'angles',jsonb_build_array(competition_id,observation_key)::text,to_jsonb(t) FROM public.ttr_analytics_angle_observations t
),
hashed AS (
 SELECT dataset,key,encode(sha256(convert_to(row_json::text,'UTF8')),'hex') AS row_hash FROM datasets
)
SELECT dataset,count(*) AS row_count,count(distinct key) AS unique_keys,
 encode(sha256(convert_to(string_agg(jsonb_build_array(key,row_hash)::text,E'\n' ORDER BY key COLLATE "C",row_hash COLLATE "C"),'UTF8')),'hex') AS dataset_sha256
FROM hashed GROUP BY dataset ORDER BY dataset;
-- For very large datasets replace string_agg with batches/Merkle manifest.
-- New columns added to legacy tables change full-row hashes; compare explicit
-- original-column projection on new schema (S2 generates versioned column lists).
-- On schema migration use FULL OUTER JOIN by stable key + null-safe per-column
-- comparison within isolated restore to locate any mismatch, not just counts.
COMMIT;
