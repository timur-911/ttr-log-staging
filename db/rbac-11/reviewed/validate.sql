\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL datestyle TO 'ISO, YMD';
SET LOCAL row_security TO off;
DO $verify$
BEGIN
 IF (select count(*) from public.profiles where role='admin')<>1 OR (select count(*) from public.profiles where role='match_official')<>3 OR (select count(*) from public.profiles)<>4 THEN RAISE EXCEPTION 'RBAC: target role distribution mismatch'; END IF;
 IF has_function_privilege('anon','public.ttr_can_write_reviews()','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.ttr_can_write_reviews()','EXECUTE')
 OR has_function_privilege('anon','public.ttr_guard_review_identity()','EXECUTE')
 OR has_function_privilege('authenticated','public.ttr_guard_review_identity()','EXECUTE') THEN RAISE EXCEPTION 'RBAC: unexpected function grants'; END IF;
 IF EXISTS (select 1 from pg_class where relnamespace='public'::regnamespace and relkind='r' and not relrowsecurity)
 OR EXISTS (select 1 from pg_class where relnamespace='public'::regnamespace and relkind='v' and not coalesce(reloptions @> ARRAY['security_invoker=true'],false))
 THEN RAISE EXCEPTION 'RBAC: RLS/view security mismatch'; END IF;
 IF (select count(*) from pg_policies where schemaname='public' and tablename='ttr_reviews')<>4
 OR NOT EXISTS (select 1 from pg_trigger where tgrelid='public.ttr_reviews'::regclass and tgname='ttr_00_guard_review_identity' and tgenabled='O') THEN RAISE EXCEPTION 'RBAC: guard or policy mismatch'; END IF;
END
$verify$;

SELECT (select md5(coalesce(string_agg(user_id::text||':'||(role),E'\n' order by user_id),'')) from public.profiles) AS profiles,
 (select md5(coalesce(string_agg(user_id::text||':'||(case when role='observer' then 'match_official' else role end),E'\n' order by user_id),'')) from public.profiles) AS migrated_profiles,
 md5(jsonb_build_object(
 'policies',(select jsonb_agg(to_jsonb(p) order by tablename,policyname) from pg_policies p where schemaname='public'),
 'functions',(select jsonb_agg(jsonb_build_array(p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),pg_get_userbyid(p.proowner),p.proacl) order by p.proname,pg_get_function_identity_arguments(p.oid)) from pg_proc p where pronamespace='public'::regnamespace and prokind='f'),
 'constraints',(select jsonb_agg(jsonb_build_array(c.relname,k.conname,pg_get_constraintdef(k.oid)) order by c.relname,k.conname) from pg_constraint k join pg_class c on c.oid=k.conrelid where c.relnamespace='public'::regnamespace),
 'triggers',(select jsonb_agg(jsonb_build_array(c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled) order by c.relname,t.tgname) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relnamespace='public'::regnamespace and not t.tgisinternal),
 'relations',(select jsonb_agg(jsonb_build_array(c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.reloptions,c.relacl,case when c.relkind='v' then pg_get_viewdef(c.oid) end) order by c.relname) from pg_class c where c.relnamespace='public'::regnamespace and c.relkind in ('r','v','p','m')),
 'columns',(select jsonb_agg(jsonb_build_array(c.relname,a.attnum,a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attacl,pg_get_expr(d.adbin,d.adrelid)) order by c.relname,a.attnum) from pg_attribute a join pg_class c on c.oid=a.attrelid left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where c.relnamespace='public'::regnamespace and c.relkind in ('r','v','p','m') and a.attnum>0 and not a.attisdropped)
 )::text) AS schema,
 md5(jsonb_build_object('challenge_types',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.challenge_types r),
'competition_entries',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.competition_entries r),
'competitions',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.competitions r),
'login_log',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.login_log r),
'officials',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.officials r),
'players',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.players r),
'review_decisions',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.review_decisions r),
'team_matches',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.team_matches r),
'teams',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.teams r),
'ttr_reviews',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_reviews r),
'ttr_sheet_observations',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_sheet_observations r),
'ttr_sheet_snapshots',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_sheet_snapshots r),
'ttr_supplemental_reviews',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_supplemental_reviews r),
'ttr_analytics_observations',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_analytics_observations r),
'ttr_analytics_angle_observations',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_analytics_angle_observations r),
'ttr_supplemental_angles_available',(select md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by to_jsonb(r)::text collate "C"),'')) from public.ttr_supplemental_angles_available r),'profile_metadata',(select md5(coalesce(string_agg((to_jsonb(r)-'role')::text,E'\n' order by user_id),'')) from public.profiles r))::text) AS data,
 (select count(*) from public.profiles where role='admin') AS admins,
 (select count(*) from public.profiles where role='observer') AS observers,
 (select count(*) from public.profiles where role='match_official') AS match_officials,
 (select count(*) from public.ttr_reviews where competition_id='chengdu-2026') AS native,
 (select count(*) from public.ttr_analytics_observations where competition_id='chengdu-2026') AS combined,
 (select count(*) from public.ttr_analytics_angle_observations where competition_id='chengdu-2026') AS angles;
SELECT policyname,cmd,roles,qual,with_check FROM pg_policies WHERE schemaname='public' AND tablename='ttr_reviews' ORDER BY policyname;
SELECT tgname,tgenabled FROM pg_trigger WHERE tgrelid='public.ttr_reviews'::regclass AND NOT tgisinternal ORDER BY tgname;
COMMIT;
