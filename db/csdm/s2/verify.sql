-- S2 isolated validation. No canonical publication.
BEGIN READ ONLY;
SET LOCAL search_path=pg_catalog,public;
SET LOCAL TIME ZONE 'UTC';
DO $$
DECLARE n bigint; t record;
BEGIN
 IF (SELECT count(*) FROM pg_tables WHERE schemaname='csdm')<>35 THEN RAISE EXCEPTION 'table count'; END IF;
 IF EXISTS(SELECT 1 FROM pg_class WHERE relnamespace='csdm'::regnamespace AND relkind='r' AND NOT relrowsecurity) THEN RAISE EXCEPTION 'missing RLS'; END IF;
 FOR t IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role') LOOP
  IF has_schema_privilege(t.rolname,'csdm','USAGE') OR has_schema_privilege(t.rolname,'csdm','CREATE') THEN RAISE EXCEPTION 'schema grant %',t.rolname; END IF;
  IF EXISTS(SELECT 1 FROM pg_class c WHERE c.relnamespace='csdm'::regnamespace AND c.relkind='r' AND
    (has_table_privilege(t.rolname,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
  THEN RAISE EXCEPTION 'unexpected table grant %',t.rolname; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_constraint c WHERE connamespace='csdm'::regnamespace AND contype='f' AND confrelid IN (SELECT oid FROM pg_class WHERE relnamespace='public'::regnamespace)) THEN RAISE EXCEPTION 'shadow reverse FK would change RC12 writes'; END IF;
 IF EXISTS(SELECT 1 FROM csdm.competition_state WHERE write_mode<>'legacy' OR revision_no<>1) THEN RAISE EXCEPTION 'shadow published or missing revision'; END IF;
 IF (SELECT count(*) FROM csdm.competition_state)<>(SELECT count(*) FROM public.competitions) THEN RAISE EXCEPTION 'competition count'; END IF;
 IF (SELECT count(*) FROM csdm.legacy_match_map)<>(SELECT count(*) FROM public.team_matches)
 OR (SELECT count(*) FROM csdm.contest)<>(SELECT count(*) FROM public.team_matches)
 OR (SELECT count(*) FROM csdm.placement)<>(SELECT count(*) FROM public.team_matches)
 OR (SELECT count(*) FROM csdm.contest_side)<>2*(SELECT count(*) FROM public.team_matches)
 OR (SELECT count(*) FROM csdm.review_context)<>(SELECT count(*) FROM public.ttr_reviews)
 OR (SELECT count(*) FROM csdm.entry_member)<>(SELECT count(*) FROM public.competition_entries)
 THEN RAISE EXCEPTION 'backfill counts'; END IF;
 IF (SELECT count(*) FROM csdm.assignment)<>(SELECT count(umpire_id)+count(assistant_umpire_id) FROM public.team_matches) THEN RAISE EXCEPTION 'crew count'; END IF;
 IF EXISTS(SELECT 1 FROM csdm.contest WHERE status<>'unknown' OR kind<>'team_tie' OR parent_contest_id IS NOT NULL)
 OR EXISTS(SELECT 1 FROM csdm.bout_player) OR EXISTS(SELECT 1 FROM csdm.venue WHERE NOT is_placeholder)
 OR EXISTS(SELECT 1 FROM csdm.assignment WHERE status<>'planned' OR bout_from IS NOT NULL OR bout_to IS NOT NULL)
 THEN RAISE EXCEPTION 'invented state or facts'; END IF;
 IF EXISTS(SELECT 1 FROM csdm.placement WHERE (time_kind='FOLLOWED_BY' AND (planned_at IS NOT NULL OR NOT sequence_unresolved OR predecessor_id IS NOT NULL OR resource_order IS NOT NULL))
 OR (time_kind='UNKNOWN' AND (planned_at IS NOT NULL OR local_time IS NOT NULL)) OR (time_kind='NOT_BEFORE' AND planned_at IS DISTINCT FROM ((local_date+local_time) AT TIME ZONE timezone)))
 THEN RAISE EXCEPTION 'time semantics'; END IF;
 -- Full null-safe row comparison, legacy IDs and orientation intact.
 IF EXISTS(
 WITH reconstructed AS (
 SELECT l.legacy_match_id id,l.competition_id,p.local_date match_date,s.legacy_number session_number,p.legacy_scheduled_time scheduled_time,
 p.legacy_qualifier time_qualifier,re.table_number::smallint table_number,st.label stage,
 sa.legacy_team_code team_a,sb.legacy_team_code team_b,u.official_id umpire_id,au.official_id assistant_umpire_id
 FROM csdm.legacy_match_map l JOIN csdm.contest c ON c.id=l.contest_id AND c.competition_id=l.competition_id
 JOIN csdm.placement p ON p.contest_id=c.id AND p.competition_id=c.competition_id AND p.status='active'
 JOIN csdm.resource re ON re.id=p.resource_id AND re.competition_id=p.competition_id
 JOIN csdm.session s ON s.id=p.session_id AND s.competition_id=p.competition_id
 JOIN csdm.stage st ON st.id=c.stage_id AND st.competition_id=c.competition_id
 JOIN csdm.contest_side a ON a.contest_id=c.id AND a.side='A'
 JOIN csdm.contest_side b ON b.contest_id=c.id AND b.side='B'
 LEFT JOIN csdm.entry sa ON sa.id=a.entry_id LEFT JOIN csdm.entry sb ON sb.id=b.entry_id
 LEFT JOIN csdm.assignment u ON u.target_contest_id=c.id AND u.role_code='U'
 LEFT JOIN csdm.assignment au ON au.target_contest_id=c.id AND au.role_code='AU'
 )
 SELECT 1 FROM public.team_matches m FULL JOIN reconstructed z ON z.id=m.id AND z.competition_id=m.competition_id
 WHERE to_jsonb(m) IS DISTINCT FROM to_jsonb(z)
 ) THEN RAISE EXCEPTION 'legacy reconstruction mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM public.ttr_reviews r LEFT JOIN csdm.review_context ctx ON ctx.review_id=r.id
 LEFT JOIN csdm.legacy_match_map l ON l.contest_id=ctx.contest_id AND l.competition_id=ctx.competition_id
 JOIN public.team_matches m ON m.id=r.match_id AND m.competition_id=r.competition_id
 WHERE ctx.review_id IS NULL OR ctx.competition_id<>r.competition_id OR l.legacy_match_id IS DISTINCT FROM r.match_id
 OR ctx.context_basis<>'legacy_baseline' OR (ctx.context->>'umpire_id')::bigint IS DISTINCT FROM r.umpire_id
 OR (ctx.context->>'assistant_umpire_id')::bigint IS DISTINCT FROM r.assistant_umpire_id
 OR (ctx.context->>'match_date')::date IS DISTINCT FROM m.match_date OR (ctx.context->>'table_number')::int IS DISTINCT FROM m.table_number)
 THEN RAISE EXCEPTION 'review context mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM csdm.entity_key k LEFT JOIN csdm.entity_delta d USING(competition_id,entity_kind,entity_id) WHERE d.id IS NULL)
 OR EXISTS(SELECT 1 FROM csdm.entity_delta d CROSS JOIN LATERAL jsonb_object_keys(d.after_state) AS f(field) WHERE NOT EXISTS
 (SELECT 1 FROM csdm.field_evidence e WHERE e.competition_id=d.competition_id AND e.delta_id=d.id AND e.field_path='/'||f.field))
 THEN RAISE EXCEPTION 'missing provenance'; END IF;
 IF (SELECT count(*) FROM csdm.audit_event WHERE event_type='S2_BASELINE_COMMITTED')<>(SELECT count(*) FROM csdm.competition_state) THEN RAISE EXCEPTION 'receipt count'; END IF;
 RAISE NOTICE 'PASS S2: catalog, RLS/grants, counts, exact legacy reconstruction, time semantics, review context, evidence, shadow-only';
END $$;
COMMIT;
