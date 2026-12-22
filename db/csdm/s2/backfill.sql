-- S2 isolated shadow backfill. Single transaction; no legacy table writes.
-- Re-run is an exact no-op only if BOTH source and complete private state match.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL search_path=pg_catalog,public;
SET LOCAL TIME ZONE 'UTC';
DO $$ BEGIN
 IF (current_setting('csdm.s2_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database()<>'postgres' OR current_user<>'postgres' OR current_setting('server_version_num')::int/10000<>17
 THEN RAISE EXCEPTION 'Refusing non-isolated backfill'; END IF;
END $$;

-- Hold shared legacy table locks over source capture and copy, never intended for live DB.
LOCK TABLE public.competitions,public.teams,public.players,public.officials,
 public.competition_entries,public.team_matches,public.ttr_reviews,
 public.ttr_supplemental_reviews,public.ttr_sheet_snapshots,public.ttr_sheet_observations
 IN SHARE MODE;
LOCK TABLE csdm.competition_state IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE s2_entities(kind text,id uuid,after_state jsonb,locator jsonb,PRIMARY KEY(kind,id)) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.source_digest(cid text) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT encode(sha256(convert_to(jsonb_build_object(
 'competition',(SELECT to_jsonb(c) FROM public.competitions c WHERE id=cid),
 'matches',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]') FROM public.team_matches t WHERE competition_id=cid),
 'roster',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.player_id),'[]') FROM public.competition_entries t WHERE competition_id=cid),
 'teams',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.code),'[]') FROM public.teams t WHERE code IN
   (SELECT team_code FROM public.competition_entries WHERE competition_id=cid UNION SELECT team_a FROM public.team_matches WHERE competition_id=cid UNION SELECT team_b FROM public.team_matches WHERE competition_id=cid)),
 'players',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]') FROM public.players t WHERE id IN (SELECT player_id FROM public.competition_entries WHERE competition_id=cid)),
 'officials',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]') FROM public.officials t WHERE id IN
   (SELECT umpire_id FROM public.team_matches WHERE competition_id=cid UNION SELECT assistant_umpire_id FROM public.team_matches WHERE competition_id=cid UNION SELECT umpire_id FROM public.ttr_reviews WHERE competition_id=cid UNION SELECT assistant_umpire_id FROM public.ttr_reviews WHERE competition_id=cid)),
 'reviews',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]') FROM public.ttr_reviews t WHERE competition_id=cid),
 'supplemental',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text COLLATE "C"),'[]') FROM public.ttr_supplemental_reviews t WHERE competition_id=cid),
 'snapshots',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]') FROM public.ttr_sheet_snapshots t WHERE competition_id=cid),
 'sheet_observations',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text COLLATE "C"),'[]') FROM public.ttr_sheet_observations t WHERE snapshot_id IN (SELECT id FROM public.ttr_sheet_snapshots WHERE competition_id=cid)),
 'combined',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text COLLATE "C"),'[]') FROM public.ttr_analytics_observations t WHERE competition_id=cid),
 'angles',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text COLLATE "C"),'[]') FROM public.ttr_analytics_angle_observations t WHERE competition_id=cid)
 )::text,'UTF8')),'hex');
$$;
CREATE OR REPLACE FUNCTION pg_temp.shadow_digest(cid text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE t record; v jsonb; result jsonb:='{}';
BEGIN
 FOR t IN SELECT tablename FROM pg_catalog.pg_tables WHERE schemaname='csdm' AND tablename NOT IN ('audit_event','role_definition') ORDER BY tablename LOOP
  EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text COLLATE "C"),''[]'') FROM csdm.%I x WHERE competition_id=$1',t.tablename) INTO v USING cid;
  result:=result||jsonb_build_object(t.tablename,v);
 END LOOP;
 SELECT result||jsonb_build_object('roles',coalesce(jsonb_agg(to_jsonb(r) ORDER BY role_code),'[]')) INTO result FROM csdm.role_definition r;
 RETURN encode(sha256(convert_to(result::text,'UTF8')),'hex');
END $$;

-- Each registered entity has an owning aggregate delta and field-level evidence.
-- This helper is temporary; it is not a public or persistent writer.

DO $$
DECLARE rec_comp record; rec_match record; rec_item record; rec_field record;
 ev uuid; ve uuid; prof uuid; b uuid; ct uuid; st uuid; re uuid; se uuid; en uuid; pl uuid;
 d uuid; evi uuid; a uuid; h text; oldh text; olds text; canonical_hash text;
 marker_count integer; n bigint;
BEGIN
 FOR rec_comp IN SELECT * FROM public.competitions ORDER BY id LOOP
  h:=pg_temp.source_digest(rec_comp.id);
  SELECT count(*),min(detail->>'source_sha256'),min(detail->>'shadow_sha256') INTO marker_count,oldh,olds
    FROM csdm.audit_event WHERE competition_id=rec_comp.id AND event_type='S2_BASELINE_COMMITTED';
  IF EXISTS(SELECT 1 FROM csdm.competition_state WHERE competition_id=rec_comp.id) THEN
    IF marker_count<>1 OR h IS DISTINCT FROM oldh OR pg_temp.shadow_digest(rec_comp.id) IS DISTINCT FROM olds
    THEN RAISE EXCEPTION 'S2 baseline drift or unexpected state in competition %, no overwrite',rec_comp.id; END IF;
    RAISE NOTICE 'S2 NO_CHANGE %',rec_comp.id;
    CONTINUE;
  END IF;
  IF marker_count<>0 THEN RAISE EXCEPTION 'S2 orphan baseline receipt'; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=rec_comp.timezone) THEN RAISE EXCEPTION 'Unrecognized timezone for %',rec_comp.id; END IF;
  IF EXISTS(SELECT 1 FROM public.team_matches WHERE competition_id=rec_comp.id AND time_qualifier IS NOT NULL AND time_qualifier NOT IN ('NB','FB')) THEN
   RAISE EXCEPTION 'Unsupported legacy qualifier in %',rec_comp.id;
  END IF;
  IF EXISTS(SELECT 1 FROM public.team_matches WHERE competition_id=rec_comp.id AND (match_date<rec_comp.starts_on OR match_date>rec_comp.ends_on OR session_number<=0)) THEN
   RAISE EXCEPTION 'Schedule outside declared dates or invalid session in %',rec_comp.id;
  END IF;
  INSERT INTO csdm.competition_state(competition_id) VALUES(rec_comp.id);
  INSERT INTO csdm.import_batch(competition_id,origin,adapter_id,adapter_version,schema_version,base_revision,scope,coverage_mode,status)
   VALUES(rec_comp.id,'migration','rc12-shadow','1.0.0','1.0',0,jsonb_build_object('source_sha256',h,'all_dates',true),'SNAPSHOT','COMMITTED') RETURNING id INTO b;
  INSERT INTO csdm.revision(competition_id,revision_no,parent_revision_no,batch_id,reason)
   VALUES(rec_comp.id,1,0,b,'RC12 readonly source snapshot; shadow only');
  INSERT INTO csdm.event(competition_id,code,label,kind,legacy_profile)
   VALUES(rec_comp.id,'legacy-team','Legacy team competition','team','rc12') RETURNING id INTO ev;
  INSERT INTO csdm.venue(competition_id,code,label,timezone,is_placeholder)
   VALUES(rec_comp.id,'legacy-venue','Unspecified legacy venue',rec_comp.timezone,true) RETURNING id INTO ve;
  INSERT INTO csdm.rule_profile(competition_id,event_id,version,rules)
   VALUES(rec_comp.id,ev,1,'{"basis":"legacy_rc12","crew_rotation":"RC12 odd-even default; scheduled crew only","verified_actual_bouts":false}'::jsonb) RETURNING id INTO prof;
  INSERT INTO csdm.stage(competition_id,event_id,source_key,label,kind)
   SELECT DISTINCT rec_comp.id,ev,stage,stage,'unknown' FROM public.team_matches WHERE competition_id=rec_comp.id;
  INSERT INTO csdm.resource(competition_id,venue_id,code,label,kind,table_number)
   SELECT DISTINCT rec_comp.id,ve,'legacy-table-'||table_number,'Table '||table_number,'table',table_number FROM public.team_matches WHERE competition_id=rec_comp.id;
  INSERT INTO csdm.session(competition_id,code,label,local_date,venue_id,legacy_number)
   SELECT DISTINCT rec_comp.id,'legacy-session-'||match_date||'-'||session_number,'Session '||session_number,match_date,ve,session_number FROM public.team_matches WHERE competition_id=rec_comp.id;
  INSERT INTO csdm.entry(competition_id,event_id,code,label,kind,legacy_team_code)
   SELECT rec_comp.id,ev,'legacy-team-'||t.code,t.name,'team',t.code FROM public.teams t WHERE t.code IN
      (SELECT team_code FROM public.competition_entries WHERE competition_id=rec_comp.id UNION SELECT team_a FROM public.team_matches WHERE competition_id=rec_comp.id UNION SELECT team_b FROM public.team_matches WHERE competition_id=rec_comp.id);
  INSERT INTO csdm.entry_member(competition_id,entry_id,player_id)
   SELECT rec_comp.id,e.id,l.player_id FROM public.competition_entries l JOIN csdm.entry e ON e.competition_id=l.competition_id AND e.legacy_team_code=l.team_code WHERE l.competition_id=rec_comp.id;
  IF (SELECT count(*) FROM csdm.entry_member WHERE competition_id=rec_comp.id)<>(SELECT count(*) FROM public.competition_entries WHERE competition_id=rec_comp.id)
   THEN RAISE EXCEPTION 'Missing roster crosswalk'; END IF;
  FOR rec_match IN SELECT * FROM public.team_matches WHERE competition_id=rec_comp.id ORDER BY id LOOP
   SELECT id INTO STRICT st FROM csdm.stage WHERE competition_id=rec_comp.id AND event_id=ev AND source_key=rec_match.stage;
   SELECT id INTO STRICT re FROM csdm.resource WHERE competition_id=rec_comp.id AND venue_id=ve AND table_number=rec_match.table_number;
   SELECT id INTO STRICT se FROM csdm.session WHERE competition_id=rec_comp.id AND local_date=rec_match.match_date AND legacy_number=rec_match.session_number;
   INSERT INTO csdm.contest(competition_id,event_id,stage_id,kind,status)
    VALUES(rec_comp.id,ev,st,'team_tie','unknown') RETURNING id INTO ct;
   INSERT INTO csdm.legacy_match_map VALUES(rec_comp.id,rec_match.id,ct);
   FOR rec_item IN SELECT * FROM (VALUES ('A',rec_match.team_a),('B',rec_match.team_b)) AS sides(side,team_code) LOOP
    en:=NULL;
    IF rec_item.team_code IS NOT NULL THEN SELECT id INTO STRICT en FROM csdm.entry WHERE competition_id=rec_comp.id AND legacy_team_code=rec_item.team_code; END IF;
    INSERT INTO csdm.contest_side(competition_id,event_id,contest_id,side,resolution_state,entry_id)
     VALUES(rec_comp.id,ev,ct,rec_item.side,CASE WHEN en IS NULL THEN 'unknown' ELSE 'resolved' END,en);
   END LOOP;
   -- A DST ambiguity must not be guessed. RC12 timezone Asia/Shanghai and test UTC
   -- are fixed for the fixture dates; other timezones require verified offset.
   IF rec_match.time_qualifier='NB' AND (rec_comp.timezone NOT IN ('Asia/Shanghai','UTC','Etc/UTC') OR (rec_comp.timezone='Asia/Shanghai' AND rec_match.match_date<'1992-01-01')) THEN
     RAISE EXCEPTION 'NB timezone requires owner-verified offset policy: %',rec_comp.timezone;
   END IF;
   INSERT INTO csdm.placement(competition_id,contest_id,venue_id,resource_id,session_id,local_date,time_kind,local_time,timezone,planned_at,legacy_qualifier,legacy_scheduled_time,sequence_unresolved,status)
    VALUES(rec_comp.id,ct,ve,re,se,rec_match.match_date,
      CASE rec_match.time_qualifier WHEN 'NB' THEN 'NOT_BEFORE' WHEN 'FB' THEN 'FOLLOWED_BY' ELSE 'UNKNOWN' END,
      CASE WHEN rec_match.time_qualifier IS NOT NULL THEN rec_match.scheduled_time END,rec_comp.timezone,
      CASE WHEN rec_match.time_qualifier='NB' THEN (rec_match.match_date+rec_match.scheduled_time) AT TIME ZONE rec_comp.timezone END,
      rec_match.time_qualifier,rec_match.scheduled_time,coalesce(rec_match.time_qualifier='FB',false),'active') RETURNING id INTO pl;
   IF rec_match.time_qualifier='FB' THEN
    INSERT INTO csdm.import_issue(competition_id,batch_id,code,severity,detail)
     VALUES(rec_comp.id,b,'V13_TIME_UNCERTAIN','warning',jsonb_build_object('legacy_match_id',rec_match.id,'placement_id',pl,'reason','FOLLOWED_BY predecessor not evidenced'));
   END IF;
   FOR rec_item IN SELECT * FROM (VALUES ('U',rec_match.umpire_id),('AU',rec_match.assistant_umpire_id)) AS crew(role_code,official_id) WHERE official_id IS NOT NULL LOOP
    INSERT INTO csdm.assignment(competition_id,official_id,role_code,target_contest_id,status,source_role_label,profile_id)
     VALUES(rec_comp.id,rec_item.official_id,rec_item.role_code,ct,'planned',rec_item.role_code,prof);
   END LOOP;
  END LOOP;

  -- Frozen elected fields from existing review and current legacy projection;
  -- not original-event metadata or new factual declarations.
  INSERT INTO csdm.review_context(review_id,competition_id,contest_id,revision_no,context_basis,context)
   SELECT r.id,rec_comp.id,l.contest_id,1,'legacy_baseline',
    jsonb_build_object('legacy_match_id',r.match_id,'match_date',lm.match_date,'table_number',lm.table_number,
       'scheduled_time',lm.scheduled_time,'time_qualifier',lm.time_qualifier,'stage',lm.stage,'team_a',lm.team_a,'team_b',lm.team_b,
       'individual_match_number',r.individual_match_number,'discipline',r.discipline,'umpire_id',r.umpire_id,
       'assistant_umpire_id',r.assistant_umpire_id,'caller_role',r.calling_official,'challenger_id',r.challenger_id,
       'subject_player_id',r.subject_player_id,'caller_id',o.caller_id,'calling_official',o.calling_official,
       'challenger_team',o.challenger_team,'subject_team',o.subject_team,'challenger_name',o.challenger_name,'subject_name',o.subject_name)
   FROM public.ttr_reviews r JOIN public.team_matches lm ON lm.id=r.match_id AND lm.competition_id=r.competition_id
   JOIN csdm.legacy_match_map l ON l.legacy_match_id=r.match_id AND l.competition_id=r.competition_id
   JOIN public.ttr_analytics_observations o ON o.review_id=r.id AND o.competition_id=r.competition_id AND o.data_source='TTR Log'
   WHERE r.competition_id=rec_comp.id;
  IF (SELECT count(*) FROM csdm.review_context WHERE competition_id=rec_comp.id)<>(SELECT count(*) FROM public.ttr_reviews WHERE competition_id=rec_comp.id)
   THEN RAISE EXCEPTION 'S2 review context mismatch'; END IF;

  -- History for canonical owning aggregates (side/member arrays included).
  DELETE FROM s2_entities;
  INSERT INTO s2_entities SELECT 'event',id,to_jsonb(t),jsonb_build_object('table','competitions','id',rec_comp.id) FROM csdm.event t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'venue',id,to_jsonb(t),jsonb_build_object('table','competitions','id',rec_comp.id,'basis','explicit placeholder') FROM csdm.venue t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'rule_profile',id,to_jsonb(t),jsonb_build_object('basis','RC12 frontend default, not actual crew') FROM csdm.rule_profile t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'stage',id,to_jsonb(t),jsonb_build_object('table','team_matches','stage',source_key) FROM csdm.stage t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'resource',id,to_jsonb(t),jsonb_build_object('table','team_matches','table_number',table_number) FROM csdm.resource t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'session',id,to_jsonb(t),jsonb_build_object('table','team_matches','match_date',local_date,'session_number',legacy_number) FROM csdm.session t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'entry',id,to_jsonb(t)||jsonb_build_object('members',(SELECT coalesce(jsonb_agg(to_jsonb(j) ORDER BY player_id),'[]') FROM csdm.entry_member j WHERE j.entry_id=t.id)),jsonb_build_object('table','competition_entries/teams','team_code',legacy_team_code) FROM csdm.entry t WHERE competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'contest',t.id,to_jsonb(t)||jsonb_build_object('sides',(SELECT jsonb_agg(to_jsonb(j) ORDER BY side) FROM csdm.contest_side j WHERE j.contest_id=t.id)),jsonb_build_object('table','team_matches','id',l.legacy_match_id) FROM csdm.contest t JOIN csdm.legacy_match_map l ON l.contest_id=t.id WHERE t.competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'placement',t.id,to_jsonb(t),jsonb_build_object('table','team_matches','id',l.legacy_match_id) FROM csdm.placement t JOIN csdm.legacy_match_map l ON l.contest_id=t.contest_id WHERE t.competition_id=rec_comp.id;
  INSERT INTO s2_entities SELECT 'assignment',t.id,to_jsonb(t),jsonb_build_object('table','team_matches','id',l.legacy_match_id,'role',t.role_code) FROM csdm.assignment t JOIN csdm.legacy_match_map l ON l.contest_id=t.target_contest_id WHERE t.competition_id=rec_comp.id;
  FOR rec_item IN SELECT * FROM s2_entities ORDER BY kind,id LOOP
   INSERT INTO csdm.entity_key VALUES(rec_comp.id,rec_item.kind,rec_item.id);
   INSERT INTO csdm.entity_delta(competition_id,revision_no,entity_kind,entity_id,operation,after_state)
    VALUES(rec_comp.id,1,rec_item.kind,rec_item.id,'create',rec_item.after_state) RETURNING id INTO d;
   FOR rec_field IN SELECT key,value FROM jsonb_each(rec_item.after_state) LOOP
    -- Derived IDs/status/labels are not falsely represented as source column facts.
    INSERT INTO csdm.evidence(competition_id,batch_id,source_kind,locator,raw_value,normalized_value,reason)
     VALUES(rec_comp.id,b,'derived',rec_item.locator||jsonb_build_object('canonical_field',rec_field.key,'source_sha256',h),
       NULL,rec_field.value,'Deterministic RC12 shadow mapping; raw source is frozen legacy backup') RETURNING id INTO evi;
    INSERT INTO csdm.field_evidence VALUES(rec_comp.id,d,'/'||rec_field.key,evi);
   END LOOP;
  END LOOP;
  UPDATE csdm.competition_state SET revision_no=1 WHERE competition_id=rec_comp.id;
  canonical_hash:=pg_temp.shadow_digest(rec_comp.id);
  INSERT INTO csdm.audit_event(competition_id,batch_id,event_type,detail) VALUES(rec_comp.id,b,'S2_BASELINE_COMMITTED',jsonb_build_object('source_sha256',h,'shadow_sha256',canonical_hash,'basis','legacy_baseline'));
  RAISE NOTICE 'S2 BACKFILLED %',rec_comp.id;
 END LOOP;
 IF EXISTS (SELECT 1 FROM csdm.competition_state s LEFT JOIN public.competitions legacy_comp ON legacy_comp.id=s.competition_id WHERE legacy_comp.id IS NULL) THEN
   RAISE EXCEPTION 'S2 disappeared legacy competition';
 END IF;
END $$;
COMMIT;
