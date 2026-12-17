\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL datestyle TO 'ISO, YMD';
SET LOCAL row_security TO off;
SET LOCAL lock_timeout TO '5s';
SET LOCAL statement_timeout TO '60s';
LOCK TABLE public.profiles, public.ttr_reviews IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.challenge_types, public.competition_entries, public.competitions, public.login_log, public.officials, public.players, public.review_decisions, public.team_matches, public.teams, public.ttr_sheet_observations, public.ttr_sheet_snapshots, public.ttr_supplemental_reviews IN SHARE MODE;
SELECT set_config('ttr.expected_profiles', :'expected_profiles', true),
       set_config('ttr.expected_schema', :'expected_schema', true),
       set_config('ttr.expected_data', :'expected_data', true);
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
 (select count(*) from public.ttr_analytics_angle_observations where competition_id='chengdu-2026') AS angles
\gset before_
SELECT set_config('ttr.before_profiles', :'before_profiles', true),
       set_config('ttr.before_schema', :'before_schema', true),
       set_config('ttr.before_data', :'before_data', true),
       set_config('ttr.migrated_profiles', :'before_migrated_profiles', true);
DO $check$
BEGIN
 IF current_setting('ttr.before_profiles') IS DISTINCT FROM current_setting('ttr.expected_profiles')
 OR current_setting('ttr.before_schema') IS DISTINCT FROM current_setting('ttr.expected_schema')
 OR current_setting('ttr.before_data') IS DISTINCT FROM current_setting('ttr.expected_data') THEN
  RAISE EXCEPTION 'RBAC: manifest mismatch; stop and review';
 END IF;
 IF current_user <> 'postgres' THEN RAISE EXCEPTION 'RBAC: use the reviewed postgres migration connection'; END IF;
END
$check$;
DO $check$
BEGIN
 IF (select count(*) from public.profiles where role='admin')<>1
 OR (select count(*) from public.profiles where role='observer')<>3
 OR (select count(*) from public.profiles)<>4 THEN RAISE EXCEPTION 'RBAC: unexpected role distribution'; END IF;
 IF (select pg_get_constraintdef(oid) from pg_constraint where conrelid='public.profiles'::regclass and conname='profiles_role_check') IS DISTINCT FROM 'CHECK ((role = ANY (ARRAY[''admin''::text, ''observer''::text])))'
 THEN RAISE EXCEPTION 'RBAC: old constraint mismatch'; END IF;
 IF (select count(*) from pg_policies where schemaname='public' and tablename='ttr_reviews')<>4
 OR NOT EXISTS (select 1 from pg_policies where schemaname='public' and tablename='ttr_reviews' and policyname='reviews_insert' and cmd='INSERT' and roles=ARRAY['authenticated']::name[] and permissive='PERMISSIVE' and with_check='(ttr_is_member() AND (created_by = auth.uid()))')
 OR NOT EXISTS (select 1 from pg_policies where schemaname='public' and tablename='ttr_reviews' and policyname='reviews_update' and cmd='UPDATE' and roles=ARRAY['authenticated']::name[] and permissive='PERMISSIVE' and qual='(ttr_is_member() AND ((created_by = auth.uid()) OR ttr_is_admin()))' and with_check=qual)
 THEN RAISE EXCEPTION 'RBAC: old review policy mismatch'; END IF;
 IF (select count(*) from pg_trigger where tgrelid='public.ttr_reviews'::regclass and not tgisinternal)<>1
 OR NOT EXISTS (select 1 from pg_trigger where tgrelid='public.ttr_reviews'::regclass and tgname='ttr_validate' and tgenabled='O' and tgfoid='public.ttr_validate_review()'::regprocedure)
 THEN RAISE EXCEPTION 'RBAC: old review trigger mismatch'; END IF;
 IF to_regprocedure('public.ttr_can_write_reviews()') IS NOT NULL OR to_regprocedure('public.ttr_guard_review_identity()') IS NOT NULL THEN RAISE EXCEPTION 'RBAC: already applied or schema drift'; END IF;
END
$check$;
ALTER TABLE public.profiles DROP CONSTRAINT profiles_role_check;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check CHECK (role IN ('admin','match_official','observer'));
UPDATE public.profiles SET role='match_official' WHERE role='observer';
CREATE OR REPLACE FUNCTION public.ttr_is_member()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$ select exists(select 1 from public.profiles where user_id=auth.uid() and role in ('admin','match_official','observer')) $fn$;

CREATE FUNCTION public.ttr_can_write_reviews()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$ SELECT EXISTS (SELECT 1 FROM public.profiles WHERE user_id=auth.uid() AND role IN ('admin','match_official')) $fn$;
REVOKE ALL ON FUNCTION public.ttr_can_write_reviews() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ttr_can_write_reviews() TO authenticated;
ALTER POLICY reviews_insert ON public.ttr_reviews TO authenticated
 WITH CHECK (public.ttr_can_write_reviews() AND created_by=auth.uid());
ALTER POLICY reviews_update ON public.ttr_reviews TO authenticated
 USING (public.ttr_is_admin() OR (public.ttr_can_write_reviews() AND created_by=auth.uid()))
 WITH CHECK (public.ttr_is_admin() OR (public.ttr_can_write_reviews() AND created_by=auth.uid()));
CREATE FUNCTION public.ttr_guard_review_identity()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path TO ''
AS $guard$
BEGIN
 IF NEW.id IS DISTINCT FROM OLD.id OR NEW.created_by IS DISTINCT FROM OLD.created_by OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
  RAISE EXCEPTION 'Review identity fields are immutable' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END
$guard$;
CREATE TRIGGER ttr_00_guard_review_identity BEFORE UPDATE ON public.ttr_reviews
 FOR EACH ROW EXECUTE FUNCTION public.ttr_guard_review_identity();
REVOKE ALL ON FUNCTION public.ttr_guard_review_identity() FROM PUBLIC, anon, authenticated;
-- Keep the existing owner predicate confidential and unchanged. Add/remove membership only.
DO $owner$
DECLARE definition text; old_token text := 'SELECT EXISTS ('; new_token text := 'SELECT public.ttr_is_member() AND EXISTS (';
BEGIN
 SELECT pg_get_functiondef('public.ttr_can_view_login_log()'::regprocedure) INTO definition;
 IF (length(definition)-length(replace(definition,old_token,'')))<>length(old_token)
 OR strpos(definition,new_token)>0 THEN RAISE EXCEPTION 'RBAC: owner function shape mismatch'; END IF;
 EXECUTE replace(definition,old_token,new_token);
END
$owner$;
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
 (select count(*) from public.ttr_analytics_angle_observations where competition_id='chengdu-2026') AS angles
\gset after_
SELECT set_config('ttr.after_profiles', :'after_profiles', true),
       set_config('ttr.after_schema', :'after_schema', true),
       set_config('ttr.after_data', :'after_data', true);
DO $check$
BEGIN
 IF current_setting('ttr.after_profiles') IS DISTINCT FROM current_setting('ttr.migrated_profiles')
 OR current_setting('ttr.after_data') IS DISTINCT FROM current_setting('ttr.before_data') THEN
 RAISE EXCEPTION 'RBAC: unexpected data or identity changes'; END IF;
END
$check$;
COMMIT;
\echo Forward committed. Save this output in the private release manifest.
SELECT :'after_profiles' AS profiles, :'after_schema' AS schema, :'after_data' AS data, :'after_native' AS native, :'after_combined' AS combined, :'after_angles' AS angles;
