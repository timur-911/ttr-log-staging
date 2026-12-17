-- Sanitized TTR integration application schema. NOT a production migration.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL check_function_bodies TO off;
DO $$ BEGIN IF current_database() <> 'postgres' OR current_user <> 'postgres' OR current_setting('server_version_num')::int/10000 <> 17 OR NOT EXISTS (select 1 from pg_namespace where nspname='auth') OR EXISTS (select 1 from pg_class where relnamespace='public'::regnamespace and relkind in ('r','v','S')) THEN RAISE EXCEPTION 'Expected fresh disposable Supabase PostgreSQL 17'; END IF; END $$;
CREATE TABLE public."challenge_types" (
  "id" smallint NOT NULL,
  "label" text NOT NULL,
  "service_related" boolean NOT NULL
);
ALTER TABLE public."challenge_types" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."competition_entries" (
  "competition_id" text NOT NULL,
  "player_id" bigint NOT NULL,
  "team_code" text NOT NULL
);
ALTER TABLE public."competition_entries" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."competitions" (
  "id" text NOT NULL,
  "name" text NOT NULL,
  "starts_on" date NOT NULL,
  "ends_on" date NOT NULL,
  "timezone" text NOT NULL,
  "regulation_version" text NOT NULL
);
ALTER TABLE public."competitions" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."login_log" (
  "id" bigint GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME public."login_log_id_seq" START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE) NOT NULL,
  "user_id" uuid NOT NULL,
  "session_id" uuid NOT NULL,
  "email" text NOT NULL,
  "role" text NOT NULL,
  "logged_at" timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public."login_log" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."officials" (
  "id" bigint GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME public."officials_id_seq" START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE) NOT NULL,
  "name" text NOT NULL,
  "association_code" text NOT NULL
);
ALTER TABLE public."officials" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."players" (
  "id" bigint GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME public."players_id_seq" START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE) NOT NULL,
  "name" text NOT NULL,
  "sex" text NOT NULL
);
ALTER TABLE public."players" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."profiles" (
  "user_id" uuid NOT NULL,
  "role" text NOT NULL
);
ALTER TABLE public."profiles" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."review_decisions" (
  "id" smallint NOT NULL,
  "challenge_type_id" smallint NOT NULL,
  "label" text NOT NULL,
  "inconclusive" boolean DEFAULT false NOT NULL
);
ALTER TABLE public."review_decisions" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."team_matches" (
  "id" bigint GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME public."team_matches_id_seq" START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE) NOT NULL,
  "competition_id" text NOT NULL,
  "match_date" date NOT NULL,
  "session_number" smallint NOT NULL,
  "scheduled_time" time without time zone NOT NULL,
  "time_qualifier" text,
  "table_number" smallint NOT NULL,
  "stage" text NOT NULL,
  "team_a" text,
  "team_b" text,
  "umpire_id" bigint,
  "assistant_umpire_id" bigint
);
ALTER TABLE public."team_matches" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."teams" (
  "code" text NOT NULL,
  "name" text NOT NULL
);
ALTER TABLE public."teams" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."ttr_reviews" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "competition_id" text NOT NULL,
  "match_id" bigint NOT NULL,
  "umpire_id" bigint NOT NULL,
  "assistant_umpire_id" bigint NOT NULL,
  "individual_match_number" smallint,
  "discipline" text,
  "challenger_id" bigint NOT NULL,
  "subject_player_id" bigint NOT NULL,
  "challenge_type_id" smallint NOT NULL,
  "decision_id" smallint NOT NULL,
  "challenge_target" text NOT NULL,
  "calling_official" text,
  "outcome" text NOT NULL,
  "report_category" text GENERATED ALWAYS AS (
CASE
    WHEN (outcome = 'inconclusive'::text) THEN 'Inconclusive'::text
    WHEN ((challenge_target = 'official'::text) AND (outcome = 'successful'::text)) THEN 'U/AU call NOT correct'::text
    WHEN (challenge_target = 'official'::text) THEN 'U/AU call correct'::text
    WHEN (outcome = 'successful'::text) THEN 'Challenging opponent correct'::text
    ELSE 'Challenging opponent NOT correct'::text
END) STORED,
  "measured_angle" numeric(5,2),
  "measured_height" numeric(7,2),
  "game_number" smallint,
  "score_a" smallint,
  "score_b" smallint,
  "notes" text,
  "created_by" uuid DEFAULT auth.uid() NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_by" uuid,
  "minimum_ball_visibility" numeric(5,2),
  "visibility_aspect" text,
  "ball_strike_visibility" numeric(5,2)
);
ALTER TABLE public."ttr_reviews" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."ttr_sheet_observations" (
  "snapshot_id" bigint NOT NULL,
  "sheet" text NOT NULL,
  "source_cell" text NOT NULL,
  "kind" text NOT NULL,
  "payload" jsonb NOT NULL
);
ALTER TABLE public."ttr_sheet_observations" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."ttr_sheet_snapshots" (
  "id" bigint GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME public."ttr_sheet_snapshots_id_seq" START WITH 1 INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 CACHE 1 NO CYCLE) NOT NULL,
  "competition_id" text NOT NULL,
  "spreadsheet_id" text NOT NULL,
  "captured_at" timestamp with time zone DEFAULT now() NOT NULL,
  "source_data" jsonb NOT NULL,
  "source_filename" text,
  "source_scope" text
);
ALTER TABLE public."ttr_sheet_snapshots" ENABLE ROW LEVEL SECURITY;
CREATE TABLE public."ttr_supplemental_reviews" (
  "snapshot_id" bigint NOT NULL,
  "competition_id" text NOT NULL,
  "sheet" text NOT NULL,
  "source_cell" text NOT NULL,
  "kind" text NOT NULL,
  "source_payload" jsonb NOT NULL,
  "source_reconciliation_status" text NOT NULL,
  "record_status" text NOT NULL,
  "challenge_type_id" integer NOT NULL,
  "challenge_target" text,
  "reported_official" text,
  "reported_call_result" text,
  "challenge_outcome" text,
  "measured_angle" numeric(5,2),
  "reported_visibility_pct" numeric(5,2),
  "reported_height_cm" numeric(7,2),
  "source_player_cell" text,
  "source_player_payload" jsonb,
  "server_player_name" text,
  "server_team_code" text,
  "player_link_status" text,
  "imported_at" timestamp with time zone DEFAULT now() NOT NULL,
  "reported_match_date" date,
  "reported_table_number" integer,
  "observed_through_date" date
);
ALTER TABLE public."ttr_supplemental_reviews" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."competitions" ADD CONSTRAINT "competitions_check" CHECK ((ends_on >= starts_on));
ALTER TABLE public."players" ADD CONSTRAINT "players_sex_check" CHECK ((sex = ANY (ARRAY['M'::text, 'F'::text])));
ALTER TABLE public."profiles" ADD CONSTRAINT "profiles_role_check" CHECK ((role = ANY (ARRAY['admin'::text, 'observer'::text])));
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_check" CHECK ((team_a <> team_b));
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_check1" CHECK ((umpire_id <> assistant_umpire_id));
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_table_number_check" CHECK ((table_number > 0));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_calling_official_check" CHECK ((calling_official = ANY (ARRAY['U'::text, 'AU'::text])));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_challenge_target_check" CHECK ((challenge_target = ANY (ARRAY['official'::text, 'opponent'::text])));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check" CHECK ((umpire_id <> assistant_umpire_id));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check1" CHECK (((challenge_target = 'official'::text) OR (calling_official IS NULL)));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check2" CHECK (((challenge_target = 'official'::text) OR (challenge_type_id = ANY (ARRAY[3, 4, 5, 6, 7, 10]))));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check3" CHECK (((measured_angle IS NULL) OR (challenge_type_id = 4)));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check4" CHECK (((measured_height IS NULL) OR (challenge_type_id = 3)));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_check5" CHECK (((score_a IS NULL) = (score_b IS NULL)));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_discipline_check" CHECK ((discipline = ANY (ARRAY['MS'::text, 'WS'::text, 'MD'::text, 'WD'::text, 'XD'::text])));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_game_number_check" CHECK ((game_number > 0));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_individual_match_number_check" CHECK ((individual_match_number > 0));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_measured_angle_check" CHECK (((measured_angle >= (0)::numeric) AND (measured_angle <= (180)::numeric)));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_measured_height_check" CHECK ((measured_height >= (0)::numeric));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_outcome_check" CHECK ((outcome = ANY (ARRAY['successful'::text, 'unsuccessful'::text, 'inconclusive'::text])));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_score_a_check" CHECK ((score_a >= 0));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_score_b_check" CHECK ((score_b >= 0));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_visibility_aspect_check" CHECK ((((visibility_aspect IS NULL) OR ((challenge_type_id = 5) AND (visibility_aspect = ANY (ARRAY['minimum'::text, 'strike'::text])))) AND ((ball_strike_visibility IS NULL) OR ((challenge_type_id = 5) AND (NOT (visibility_aspect IS DISTINCT FROM 'strike'::text)) AND ((ball_strike_visibility >= (0)::numeric) AND (ball_strike_visibility <= (100)::numeric)))) AND ((minimum_ball_visibility IS NULL) OR ((ball_strike_visibility IS NULL) AND (visibility_aspect IS DISTINCT FROM 'strike'::text)))));
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_visibility_check" CHECK (((minimum_ball_visibility IS NULL) OR ((challenge_type_id = 5) AND ((minimum_ball_visibility >= (0)::numeric) AND (minimum_ball_visibility <= (100)::numeric)))));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_challenge_outcome_check" CHECK ((challenge_outcome = ANY (ARRAY['successful'::text, 'unsuccessful'::text, 'inconclusive'::text])));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_challenge_target_check" CHECK ((challenge_target = ANY (ARRAY['official'::text, 'opponent'::text])));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_check" CHECK (((record_status <> 'included_angle'::text) OR ((challenge_type_id = 4) AND (measured_angle IS NOT NULL))));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_included_other_check" CHECK (((record_status <> 'included_other'::text) OR ((challenge_type_id <> 4) AND (challenge_target = 'official'::text) AND (reported_official IS NOT NULL) AND (challenge_outcome = ANY (ARRAY['successful'::text, 'unsuccessful'::text])) AND ((reported_match_date IS NOT NULL) OR (source_reconciliation_status = 'USER_CONFIRMED_AGGREGATE_RECONCILIATION'::text)))));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_measured_angle_check" CHECK (((measured_angle >= (0)::numeric) AND (measured_angle <= (180)::numeric)));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_player_link_status_check" CHECK ((player_link_status = ANY (ARRAY['direct_player_source'::text, 'unique_angle_candidate'::text])));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_record_status_check" CHECK ((record_status = ANY (ARRAY['included_angle'::text, 'included_other'::text, 'pending_review'::text])));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_reported_height_cm_check" CHECK ((reported_height_cm >= (0)::numeric));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_reported_table_number_check" CHECK ((reported_table_number > 0));
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_reported_visibility_pct_check" CHECK (((reported_visibility_pct >= (0)::numeric) AND (reported_visibility_pct <= (100)::numeric)));
ALTER TABLE public."challenge_types" ADD CONSTRAINT "challenge_types_pkey" PRIMARY KEY (id);
ALTER TABLE public."competition_entries" ADD CONSTRAINT "competition_entries_pkey" PRIMARY KEY (competition_id, player_id);
ALTER TABLE public."competitions" ADD CONSTRAINT "competitions_pkey" PRIMARY KEY (id);
ALTER TABLE public."login_log" ADD CONSTRAINT "login_log_pkey" PRIMARY KEY (id);
ALTER TABLE public."officials" ADD CONSTRAINT "officials_pkey" PRIMARY KEY (id);
ALTER TABLE public."players" ADD CONSTRAINT "players_pkey" PRIMARY KEY (id);
ALTER TABLE public."profiles" ADD CONSTRAINT "profiles_pkey" PRIMARY KEY (user_id);
ALTER TABLE public."review_decisions" ADD CONSTRAINT "review_decisions_pkey" PRIMARY KEY (id);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_pkey" PRIMARY KEY (id);
ALTER TABLE public."teams" ADD CONSTRAINT "teams_pkey" PRIMARY KEY (code);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_pkey" PRIMARY KEY (id);
ALTER TABLE public."ttr_sheet_observations" ADD CONSTRAINT "ttr_sheet_observations_pkey" PRIMARY KEY (snapshot_id, sheet, source_cell);
ALTER TABLE public."ttr_sheet_snapshots" ADD CONSTRAINT "ttr_sheet_snapshots_pkey" PRIMARY KEY (id);
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_pkey" PRIMARY KEY (snapshot_id, sheet, source_cell);
ALTER TABLE public."challenge_types" ADD CONSTRAINT "challenge_types_label_key" UNIQUE (label);
ALTER TABLE public."login_log" ADD CONSTRAINT "login_log_session_id_key" UNIQUE (session_id);
ALTER TABLE public."officials" ADD CONSTRAINT "officials_name_association_code_key" UNIQUE (name, association_code);
ALTER TABLE public."players" ADD CONSTRAINT "players_name_sex_key" UNIQUE (name, sex);
ALTER TABLE public."review_decisions" ADD CONSTRAINT "review_decisions_id_challenge_type_id_key" UNIQUE (id, challenge_type_id);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_competition_id_match_date_scheduled_time_table_key" UNIQUE (competition_id, match_date, scheduled_time, table_number);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_id_competition_id_key" UNIQUE (id, competition_id);
ALTER TABLE public."competition_entries" ADD CONSTRAINT "competition_entries_competition_id_fkey" FOREIGN KEY (competition_id) REFERENCES competitions(id);
ALTER TABLE public."competition_entries" ADD CONSTRAINT "competition_entries_player_id_fkey" FOREIGN KEY (player_id) REFERENCES players(id);
ALTER TABLE public."competition_entries" ADD CONSTRAINT "competition_entries_team_code_fkey" FOREIGN KEY (team_code) REFERENCES teams(code);
ALTER TABLE public."profiles" ADD CONSTRAINT "profiles_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public."review_decisions" ADD CONSTRAINT "review_decisions_challenge_type_id_fkey" FOREIGN KEY (challenge_type_id) REFERENCES challenge_types(id);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_assistant_umpire_id_fkey" FOREIGN KEY (assistant_umpire_id) REFERENCES officials(id);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_competition_id_fkey" FOREIGN KEY (competition_id) REFERENCES competitions(id);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_team_a_fkey" FOREIGN KEY (team_a) REFERENCES teams(code);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_team_b_fkey" FOREIGN KEY (team_b) REFERENCES teams(code);
ALTER TABLE public."team_matches" ADD CONSTRAINT "team_matches_umpire_id_fkey" FOREIGN KEY (umpire_id) REFERENCES officials(id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_assistant_umpire_id_fkey" FOREIGN KEY (assistant_umpire_id) REFERENCES officials(id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_challenge_type_id_fkey" FOREIGN KEY (challenge_type_id) REFERENCES challenge_types(id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_competition_id_challenger_id_fkey" FOREIGN KEY (competition_id, challenger_id) REFERENCES competition_entries(competition_id, player_id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_competition_id_subject_player_id_fkey" FOREIGN KEY (competition_id, subject_player_id) REFERENCES competition_entries(competition_id, player_id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_created_by_fkey" FOREIGN KEY (created_by) REFERENCES auth.users(id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_decision_id_challenge_type_id_fkey" FOREIGN KEY (decision_id, challenge_type_id) REFERENCES review_decisions(id, challenge_type_id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_match_id_competition_id_fkey" FOREIGN KEY (match_id, competition_id) REFERENCES team_matches(id, competition_id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_umpire_id_fkey" FOREIGN KEY (umpire_id) REFERENCES officials(id);
ALTER TABLE public."ttr_reviews" ADD CONSTRAINT "ttr_reviews_updated_by_fkey" FOREIGN KEY (updated_by) REFERENCES auth.users(id);
ALTER TABLE public."ttr_sheet_observations" ADD CONSTRAINT "ttr_sheet_observations_snapshot_id_fkey" FOREIGN KEY (snapshot_id) REFERENCES ttr_sheet_snapshots(id);
ALTER TABLE public."ttr_sheet_snapshots" ADD CONSTRAINT "ttr_sheet_snapshots_competition_id_fkey" FOREIGN KEY (competition_id) REFERENCES competitions(id);
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_competition_id_fkey" FOREIGN KEY (competition_id) REFERENCES competitions(id);
ALTER TABLE public."ttr_supplemental_reviews" ADD CONSTRAINT "ttr_supplemental_reviews_snapshot_id_sheet_source_cell_fkey" FOREIGN KEY (snapshot_id, sheet, source_cell) REFERENCES ttr_sheet_observations(snapshot_id, sheet, source_cell);
CREATE INDEX login_log_date_idx ON public.login_log USING btree (logged_at DESC);
CREATE INDEX login_log_user_idx ON public.login_log USING btree (user_id);
CREATE INDEX ttr_reviews_creator_idx ON public.ttr_reviews USING btree (created_by);
CREATE INDEX ttr_reviews_match_idx ON public.ttr_reviews USING btree (match_id);
CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$;
CREATE OR REPLACE FUNCTION public.ttr_can_view_login_log()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM auth.users
        WHERE id = auth.uid()
          AND email = 'admin@example.test'
    );
$function$;
CREATE OR REPLACE FUNCTION public.ttr_is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select exists(select 1 from public.profiles where user_id=auth.uid() and role='admin') $function$;
CREATE OR REPLACE FUNCTION public.ttr_is_member()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select exists(select 1 from public.profiles where user_id=auth.uid()) $function$;
CREATE OR REPLACE FUNCTION public.ttr_log_login()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    current_user_id uuid := auth.uid();
    current_session_id uuid;
    current_email text;
    current_role text;
BEGIN
    IF current_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    current_session_id :=
        NULLIF(auth.jwt() ->> 'session_id', '')::uuid;

    IF current_session_id IS NULL THEN
        RAISE EXCEPTION 'Session ID unavailable';
    END IF;

    SELECT u.email, p.role
    INTO current_email, current_role
    FROM auth.users u
    JOIN public.profiles p
        ON p.user_id = u.id
    WHERE u.id = current_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'TTR account required';
    END IF;

    INSERT INTO public.login_log (
        user_id,
        session_id,
        email,
        role
    )
    VALUES (
        current_user_id,
        current_session_id,
        current_email,
        current_role
    )
    ON CONFLICT (session_id) DO NOTHING;

END;
$function$;
CREATE OR REPLACE FUNCTION public.ttr_validate_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare a text; b text; c text; s text; inc boolean;
begin
 if TG_OP='INSERT' then new.created_by:=auth.uid(); new.created_at:=now(); else new.created_by:=old.created_by; new.created_at:=old.created_at; end if;
 new.updated_at:=now(); new.updated_by:=auth.uid();
 select team_a,team_b into a,b from public.team_matches where id=new.match_id;
 select team_code into c from public.competition_entries where competition_id=new.competition_id and player_id=new.challenger_id;
 select team_code into s from public.competition_entries where competition_id=new.competition_id and player_id=new.subject_player_id;
 if a is null or b is null or c is null or s is null or c not in (a,b) or s not in (a,b) then raise exception 'Select confirmed match teams and players from those teams'; end if;
 if new.challenge_target='opponent' and c=s then raise exception 'Opponent must belong to opposing team'; end if;
 select inconclusive into inc from public.review_decisions where id=new.decision_id and challenge_type_id=new.challenge_type_id;
 if inc is distinct from (new.outcome='inconclusive') then raise exception 'Decision and outcome do not agree'; end if;
 return new;
end $function$;
CREATE VIEW public."ttr_supplemental_angles_available" WITH (security_invoker=true) AS SELECT snapshot_id,
    competition_id,
    sheet,
    source_cell,
    kind,
    source_payload,
    source_reconciliation_status,
    record_status,
    challenge_type_id,
    challenge_target,
    reported_official,
    reported_call_result,
    challenge_outcome,
    measured_angle,
    reported_visibility_pct,
    reported_height_cm,
    source_player_cell,
    source_player_payload,
    server_player_name,
    server_team_code,
    player_link_status,
    imported_at,
    reported_match_date,
    reported_table_number,
    observed_through_date
   FROM ttr_supplemental_reviews s
  WHERE ((record_status = 'included_angle'::text) AND (snapshot_id = ( SELECT max(t.snapshot_id) AS max
           FROM ttr_supplemental_reviews t
          WHERE (t.competition_id = s.competition_id))) AND (NOT (EXISTS ( SELECT 1
           FROM ((ttr_reviews r
             LEFT JOIN team_matches m ON ((m.id = r.match_id)))
             LEFT JOIN officials o ON ((o.id =
                CASE r.calling_official
                    WHEN 'U'::text THEN r.umpire_id
                    WHEN 'AU'::text THEN r.assistant_umpire_id
                    ELSE NULL::bigint
                END)))
          WHERE ((r.competition_id = s.competition_id) AND (r.challenge_type_id = 4) AND (r.measured_angle = s.measured_angle) AND ((s.observed_through_date IS NULL) OR (m.match_date <= s.observed_through_date)) AND ((s.reported_match_date IS NULL) OR ((m.match_date = s.reported_match_date) AND (m.table_number = s.reported_table_number) AND (r.challenge_target = s.challenge_target) AND (r.outcome = s.challenge_outcome) AND (o.name = s.reported_official))))))));
CREATE VIEW public."ttr_analytics_angle_observations" WITH (security_invoker=true) AS SELECT r.competition_id,
    'TTR Log'::text AS data_source,
    ('log:'::text || (r.id)::text) AS observation_key,
    r.id AS review_id,
    NULL::bigint AS snapshot_id,
    NULL::text AS source_sheet,
    NULL::text AS source_cell,
    r.match_id,
    m.match_date,
    (m.table_number)::integer AS table_number,
    r.discipline,
    r.challenge_target,
        CASE r.calling_official
            WHEN 'U'::text THEN u.name
            WHEN 'AU'::text THEN a.name
            ELSE NULL::text
        END AS calling_official,
    r.calling_official AS calling_role,
    p.name AS challenger_name,
    sp.name AS server_player_name,
    ( SELECT
                CASE
                    WHEN (count(DISTINCT e.team_code) = 1) THEN min(e.team_code)
                    ELSE NULL::text
                END AS "case"
           FROM competition_entries e
          WHERE ((e.competition_id = r.competition_id) AND (e.player_id = r.subject_player_id))) AS server_team_code,
        CASE
            WHEN (sp.id IS NOT NULL) THEN 'native_record'::text
            ELSE NULL::text
        END AS player_link_status,
    (r.measured_angle)::numeric AS measured_angle,
    (r.measured_angle <= (30)::numeric) AS measured_legal,
    r.outcome AS challenge_outcome,
    'native_record'::text AS outcome_basis,
        CASE
            WHEN ((r.challenge_target = 'official'::text) AND (r.outcome = 'unsuccessful'::text)) THEN 'Correct call'::text
            WHEN ((r.challenge_target = 'official'::text) AND (r.outcome = 'successful'::text)) THEN 'Wrong call'::text
            WHEN (r.outcome = 'inconclusive'::text) THEN 'Inconclusive'::text
            ELSE NULL::text
        END AS reported_call_result,
    r.created_at AS recorded_at
   FROM (((((ttr_reviews r
     LEFT JOIN team_matches m ON ((m.id = r.match_id)))
     LEFT JOIN officials u ON ((u.id = r.umpire_id)))
     LEFT JOIN officials a ON ((a.id = r.assistant_umpire_id)))
     LEFT JOIN players p ON ((p.id = r.challenger_id)))
     LEFT JOIN players sp ON ((sp.id = r.subject_player_id)))
  WHERE ((r.challenge_type_id = 4) AND (r.measured_angle >= (0)::numeric) AND (r.measured_angle <= (180)::numeric))
UNION ALL
 SELECT s.competition_id,
    'Google Sheets'::text AS data_source,
    ((((('sheet:'::text || (s.snapshot_id)::text) || ':'::text) || s.sheet) || ':'::text) || s.source_cell) AS observation_key,
    NULL::uuid AS review_id,
    s.snapshot_id,
    s.sheet AS source_sheet,
    s.source_cell,
    NULL::bigint AS match_id,
    s.reported_match_date AS match_date,
    s.reported_table_number AS table_number,
    NULL::text AS discipline,
    s.challenge_target,
    s.reported_official AS calling_official,
    NULL::text AS calling_role,
    NULL::text AS challenger_name,
    s.server_player_name,
    s.server_team_code,
    s.player_link_status,
    (s.measured_angle)::numeric AS measured_angle,
    (s.measured_angle <= (30)::numeric) AS measured_legal,
    s.challenge_outcome,
        CASE
            WHEN (s.challenge_outcome IS NOT NULL) THEN 'derived_from_report_call_result'::text
            ELSE NULL::text
        END AS outcome_basis,
    s.reported_call_result,
    NULL::timestamp with time zone AS recorded_at
   FROM ttr_supplemental_angles_available s;
CREATE VIEW public."ttr_analytics_observations" WITH (security_invoker=true) AS SELECT r.competition_id,
    'TTR Log'::text AS data_source,
    ('log:'::text || (r.id)::text) AS observation_key,
    r.id AS review_id,
    (r.challenge_type_id)::integer AS challenge_type_id,
    r.challenge_target,
    r.outcome AS challenge_outcome,
    r.report_category,
    r.match_id,
    m.match_date,
    (m.table_number)::integer AS table_number,
    r.discipline,
    m.team_a,
    m.team_b,
        CASE r.calling_official
            WHEN 'U'::text THEN u.name
            WHEN 'AU'::text THEN a.name
            ELSE NULL::text
        END AS calling_official,
    r.calling_official AS calling_role,
        CASE r.calling_official
            WHEN 'U'::text THEN u.id
            WHEN 'AU'::text THEN a.id
            ELSE NULL::bigint
        END AS caller_id,
    p.name AS challenger_name,
    sp.name AS subject_name,
    ( SELECT
                CASE
                    WHEN (count(DISTINCT e.team_code) = 1) THEN min(e.team_code)
                    ELSE NULL::text
                END AS "case"
           FROM competition_entries e
          WHERE ((e.competition_id = r.competition_id) AND (e.player_id = r.challenger_id))) AS challenger_team,
    ( SELECT
                CASE
                    WHEN (count(DISTINCT e.team_code) = 1) THEN min(e.team_code)
                    ELSE NULL::text
                END AS "case"
           FROM competition_entries e
          WHERE ((e.competition_id = r.competition_id) AND (e.player_id = r.subject_player_id))) AS subject_team,
    'native_record'::text AS player_link_status,
    (r.measured_angle)::numeric AS measured_angle,
    (r.measured_height)::numeric AS measured_height,
    (r.minimum_ball_visibility)::numeric AS minimum_ball_visibility,
    (r.ball_strike_visibility)::numeric AS ball_strike_visibility,
    r.visibility_aspect,
    r.created_at AS recorded_at,
    NULL::bigint AS snapshot_id,
    NULL::text AS source_sheet,
    NULL::text AS source_cell,
    'native_record'::text AS outcome_basis
   FROM (((((ttr_reviews r
     LEFT JOIN team_matches m ON ((m.id = r.match_id)))
     LEFT JOIN officials u ON ((u.id = r.umpire_id)))
     LEFT JOIN officials a ON ((a.id = r.assistant_umpire_id)))
     LEFT JOIN players p ON ((p.id = r.challenger_id)))
     LEFT JOIN players sp ON ((sp.id = r.subject_player_id)))
UNION ALL
 SELECT s.competition_id,
    s.data_source,
    s.observation_key,
    NULL::uuid AS review_id,
    4 AS challenge_type_id,
    s.challenge_target,
    s.challenge_outcome,
        CASE s.reported_call_result
            WHEN 'Correct call'::text THEN 'U/AU call correct'::text
            WHEN 'Wrong call'::text THEN 'U/AU call NOT correct'::text
            ELSE NULL::text
        END AS report_category,
    NULL::bigint AS match_id,
    s.match_date,
    s.table_number,
    NULL::text AS discipline,
    NULL::text AS team_a,
    NULL::text AS team_b,
    s.calling_official,
    NULL::text AS calling_role,
    ( SELECT
                CASE
                    WHEN (count(*) = 1) THEN min(o.id)
                    ELSE NULL::bigint
                END AS "case"
           FROM officials o
          WHERE (o.name = s.calling_official)) AS caller_id,
    NULL::text AS challenger_name,
    s.server_player_name AS subject_name,
    NULL::text AS challenger_team,
    s.server_team_code AS subject_team,
    s.player_link_status,
    s.measured_angle,
    NULL::numeric AS measured_height,
    NULL::numeric AS minimum_ball_visibility,
    NULL::numeric AS ball_strike_visibility,
    NULL::text AS visibility_aspect,
    NULL::timestamp with time zone AS recorded_at,
    s.snapshot_id,
    s.source_sheet,
    s.source_cell,
    s.outcome_basis
   FROM ttr_analytics_angle_observations s
  WHERE ((s.data_source = 'Google Sheets'::text) AND (s.challenge_outcome IS DISTINCT FROM 'inconclusive'::text))
UNION ALL
 SELECT s.competition_id,
    'Google Sheets'::text AS data_source,
    ((((('sheet:'::text || s.snapshot_id) || ':'::text) || s.sheet) || ':'::text) || s.source_cell) AS observation_key,
    NULL::uuid AS review_id,
    s.challenge_type_id,
    s.challenge_target,
    s.challenge_outcome,
        CASE s.reported_call_result
            WHEN 'Correct call'::text THEN 'U/AU call correct'::text
            WHEN 'Wrong call'::text THEN 'U/AU call NOT correct'::text
            ELSE NULL::text
        END AS report_category,
    NULL::bigint AS match_id,
    s.reported_match_date AS match_date,
    s.reported_table_number AS table_number,
    NULL::text AS discipline,
    NULL::text AS team_a,
    NULL::text AS team_b,
    s.reported_official AS calling_official,
    NULL::text AS calling_role,
    ( SELECT
                CASE
                    WHEN (count(*) = 1) THEN min(o.id)
                    ELSE NULL::bigint
                END AS "case"
           FROM officials o
          WHERE (o.name = s.reported_official)) AS caller_id,
    NULL::text AS challenger_name,
    s.server_player_name AS subject_name,
    NULL::text AS challenger_team,
    s.server_team_code AS subject_team,
    s.player_link_status,
    NULL::numeric AS measured_angle,
    s.reported_height_cm AS measured_height,
    NULL::numeric AS minimum_ball_visibility,
    NULL::numeric AS ball_strike_visibility,
    NULL::text AS visibility_aspect,
    NULL::timestamp with time zone AS recorded_at,
    s.snapshot_id,
    s.sheet AS source_sheet,
    s.source_cell,
    'derived_from_report_call_result'::text AS outcome_basis
   FROM ttr_supplemental_reviews s
  WHERE ((s.record_status = 'included_other'::text) AND (s.snapshot_id = ( SELECT max(t.snapshot_id) AS max
           FROM ttr_supplemental_reviews t
          WHERE (t.competition_id = s.competition_id))));
CREATE TRIGGER ttr_validate BEFORE INSERT OR UPDATE ON public.ttr_reviews FOR EACH ROW EXECUTE FUNCTION ttr_validate_review();
CREATE POLICY "challenge_types_admin" ON public."challenge_types" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "challenge_types_read" ON public."challenge_types" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "competition_entries_admin" ON public."competition_entries" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "competition_entries_read" ON public."competition_entries" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "competitions_admin" ON public."competitions" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "competitions_read" ON public."competitions" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "login_log_owner_read" ON public."login_log" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_can_view_login_log());
CREATE POLICY "officials_admin" ON public."officials" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "officials_read" ON public."officials" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "players_admin" ON public."players" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "players_read" ON public."players" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "profiles_read" ON public."profiles" AS PERMISSIVE FOR SELECT TO "authenticated" USING (((user_id = auth.uid()) OR ttr_is_admin()));
CREATE POLICY "review_decisions_admin" ON public."review_decisions" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "review_decisions_read" ON public."review_decisions" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "team_matches_admin" ON public."team_matches" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "team_matches_read" ON public."team_matches" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "teams_admin" ON public."teams" AS PERMISSIVE FOR ALL TO "authenticated" USING (ttr_is_admin()) WITH CHECK (ttr_is_admin());
CREATE POLICY "teams_read" ON public."teams" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "reviews_delete" ON public."ttr_reviews" AS PERMISSIVE FOR DELETE TO "authenticated" USING (ttr_is_admin());
CREATE POLICY "reviews_insert" ON public."ttr_reviews" AS PERMISSIVE FOR INSERT TO "authenticated" WITH CHECK ((ttr_is_member() AND (created_by = auth.uid())));
CREATE POLICY "reviews_update" ON public."ttr_reviews" AS PERMISSIVE FOR UPDATE TO "authenticated" USING ((ttr_is_member() AND ((created_by = auth.uid()) OR ttr_is_admin()))) WITH CHECK ((ttr_is_member() AND ((created_by = auth.uid()) OR ttr_is_admin())));
CREATE POLICY "ttr_reviews_read" ON public."ttr_reviews" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "ttr_sheet_observation_read" ON public."ttr_sheet_observations" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "ttr_sheet_snapshot_read" ON public."ttr_sheet_snapshots" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
CREATE POLICY "ttr_supplemental_reviews_read" ON public."ttr_supplemental_reviews" AS PERMISSIVE FOR SELECT TO "authenticated" USING (ttr_is_member());
REVOKE ALL ON SEQUENCE public."login_log_id_seq" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public."officials_id_seq" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON SEQUENCE public."officials_id_seq" TO "authenticated";
GRANT USAGE ON SEQUENCE public."officials_id_seq" TO "authenticated";
REVOKE ALL ON SEQUENCE public."players_id_seq" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON SEQUENCE public."players_id_seq" TO "authenticated";
GRANT USAGE ON SEQUENCE public."players_id_seq" TO "authenticated";
REVOKE ALL ON SEQUENCE public."team_matches_id_seq" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON SEQUENCE public."team_matches_id_seq" TO "authenticated";
GRANT USAGE ON SEQUENCE public."team_matches_id_seq" TO "authenticated";
REVOKE ALL ON SEQUENCE public."ttr_sheet_snapshots_id_seq" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public."challenge_types" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."challenge_types" TO "authenticated";
GRANT INSERT ON TABLE public."challenge_types" TO "authenticated";
GRANT SELECT ON TABLE public."challenge_types" TO "authenticated";
GRANT UPDATE ON TABLE public."challenge_types" TO "authenticated";
GRANT MAINTAIN ON TABLE public."challenge_types" TO "service_role";
GRANT REFERENCES ON TABLE public."challenge_types" TO "service_role";
GRANT TRIGGER ON TABLE public."challenge_types" TO "service_role";
GRANT TRUNCATE ON TABLE public."challenge_types" TO "service_role";
REVOKE ALL ON TABLE public."competition_entries" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."competition_entries" TO "authenticated";
GRANT INSERT ON TABLE public."competition_entries" TO "authenticated";
GRANT SELECT ON TABLE public."competition_entries" TO "authenticated";
GRANT UPDATE ON TABLE public."competition_entries" TO "authenticated";
GRANT MAINTAIN ON TABLE public."competition_entries" TO "service_role";
GRANT REFERENCES ON TABLE public."competition_entries" TO "service_role";
GRANT TRIGGER ON TABLE public."competition_entries" TO "service_role";
GRANT TRUNCATE ON TABLE public."competition_entries" TO "service_role";
REVOKE ALL ON TABLE public."competitions" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."competitions" TO "authenticated";
GRANT INSERT ON TABLE public."competitions" TO "authenticated";
GRANT SELECT ON TABLE public."competitions" TO "authenticated";
GRANT UPDATE ON TABLE public."competitions" TO "authenticated";
GRANT MAINTAIN ON TABLE public."competitions" TO "service_role";
GRANT REFERENCES ON TABLE public."competitions" TO "service_role";
GRANT TRIGGER ON TABLE public."competitions" TO "service_role";
GRANT TRUNCATE ON TABLE public."competitions" TO "service_role";
REVOKE ALL ON TABLE public."login_log" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."login_log" TO "authenticated";
GRANT MAINTAIN ON TABLE public."login_log" TO "service_role";
GRANT REFERENCES ON TABLE public."login_log" TO "service_role";
GRANT TRIGGER ON TABLE public."login_log" TO "service_role";
GRANT TRUNCATE ON TABLE public."login_log" TO "service_role";
REVOKE ALL ON TABLE public."officials" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."officials" TO "authenticated";
GRANT INSERT ON TABLE public."officials" TO "authenticated";
GRANT SELECT ON TABLE public."officials" TO "authenticated";
GRANT UPDATE ON TABLE public."officials" TO "authenticated";
GRANT MAINTAIN ON TABLE public."officials" TO "service_role";
GRANT REFERENCES ON TABLE public."officials" TO "service_role";
GRANT TRIGGER ON TABLE public."officials" TO "service_role";
GRANT TRUNCATE ON TABLE public."officials" TO "service_role";
REVOKE ALL ON TABLE public."players" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."players" TO "authenticated";
GRANT INSERT ON TABLE public."players" TO "authenticated";
GRANT SELECT ON TABLE public."players" TO "authenticated";
GRANT UPDATE ON TABLE public."players" TO "authenticated";
GRANT MAINTAIN ON TABLE public."players" TO "service_role";
GRANT REFERENCES ON TABLE public."players" TO "service_role";
GRANT TRIGGER ON TABLE public."players" TO "service_role";
GRANT TRUNCATE ON TABLE public."players" TO "service_role";
REVOKE ALL ON TABLE public."profiles" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."profiles" TO "authenticated";
GRANT MAINTAIN ON TABLE public."profiles" TO "service_role";
GRANT REFERENCES ON TABLE public."profiles" TO "service_role";
GRANT TRIGGER ON TABLE public."profiles" TO "service_role";
GRANT TRUNCATE ON TABLE public."profiles" TO "service_role";
REVOKE ALL ON TABLE public."review_decisions" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."review_decisions" TO "authenticated";
GRANT INSERT ON TABLE public."review_decisions" TO "authenticated";
GRANT SELECT ON TABLE public."review_decisions" TO "authenticated";
GRANT UPDATE ON TABLE public."review_decisions" TO "authenticated";
GRANT MAINTAIN ON TABLE public."review_decisions" TO "service_role";
GRANT REFERENCES ON TABLE public."review_decisions" TO "service_role";
GRANT TRIGGER ON TABLE public."review_decisions" TO "service_role";
GRANT TRUNCATE ON TABLE public."review_decisions" TO "service_role";
REVOKE ALL ON TABLE public."team_matches" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."team_matches" TO "authenticated";
GRANT INSERT ON TABLE public."team_matches" TO "authenticated";
GRANT SELECT ON TABLE public."team_matches" TO "authenticated";
GRANT UPDATE ON TABLE public."team_matches" TO "authenticated";
GRANT MAINTAIN ON TABLE public."team_matches" TO "service_role";
GRANT REFERENCES ON TABLE public."team_matches" TO "service_role";
GRANT TRIGGER ON TABLE public."team_matches" TO "service_role";
GRANT TRUNCATE ON TABLE public."team_matches" TO "service_role";
REVOKE ALL ON TABLE public."teams" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."teams" TO "authenticated";
GRANT INSERT ON TABLE public."teams" TO "authenticated";
GRANT SELECT ON TABLE public."teams" TO "authenticated";
GRANT UPDATE ON TABLE public."teams" TO "authenticated";
GRANT MAINTAIN ON TABLE public."teams" TO "service_role";
GRANT REFERENCES ON TABLE public."teams" TO "service_role";
GRANT TRIGGER ON TABLE public."teams" TO "service_role";
GRANT TRUNCATE ON TABLE public."teams" TO "service_role";
REVOKE ALL ON TABLE public."ttr_reviews" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE public."ttr_reviews" TO "authenticated";
GRANT INSERT ON TABLE public."ttr_reviews" TO "authenticated";
GRANT SELECT ON TABLE public."ttr_reviews" TO "authenticated";
GRANT UPDATE ON TABLE public."ttr_reviews" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_reviews" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_reviews" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_reviews" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_reviews" TO "service_role";
REVOKE ALL ON TABLE public."ttr_sheet_observations" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_sheet_observations" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_sheet_observations" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_sheet_observations" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_sheet_observations" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_sheet_observations" TO "service_role";
REVOKE ALL ON TABLE public."ttr_sheet_snapshots" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_sheet_snapshots" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_sheet_snapshots" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_sheet_snapshots" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_sheet_snapshots" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_sheet_snapshots" TO "service_role";
REVOKE ALL ON TABLE public."ttr_supplemental_reviews" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_supplemental_reviews" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_supplemental_reviews" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_supplemental_reviews" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_supplemental_reviews" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_supplemental_reviews" TO "service_role";
REVOKE ALL ON TABLE public."ttr_analytics_angle_observations" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_analytics_angle_observations" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_analytics_angle_observations" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_analytics_angle_observations" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_analytics_angle_observations" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_analytics_angle_observations" TO "service_role";
REVOKE ALL ON TABLE public."ttr_analytics_observations" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_analytics_observations" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_analytics_observations" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_analytics_observations" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_analytics_observations" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_analytics_observations" TO "service_role";
REVOKE ALL ON TABLE public."ttr_supplemental_angles_available" FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public."ttr_supplemental_angles_available" TO "authenticated";
GRANT MAINTAIN ON TABLE public."ttr_supplemental_angles_available" TO "service_role";
GRANT REFERENCES ON TABLE public."ttr_supplemental_angles_available" TO "service_role";
GRANT TRIGGER ON TABLE public."ttr_supplemental_angles_available" TO "service_role";
GRANT TRUNCATE ON TABLE public."ttr_supplemental_angles_available" TO "service_role";
REVOKE ALL ON FUNCTION public."rls_auto_enable"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."rls_auto_enable"() TO PUBLIC;
REVOKE ALL ON FUNCTION public."ttr_can_view_login_log"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."ttr_can_view_login_log"() TO "authenticated";
REVOKE ALL ON FUNCTION public."ttr_is_admin"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."ttr_is_admin"() TO "authenticated";
REVOKE ALL ON FUNCTION public."ttr_is_member"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."ttr_is_member"() TO "authenticated";
REVOKE ALL ON FUNCTION public."ttr_log_login"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."ttr_log_login"() TO "authenticated";
REVOKE ALL ON FUNCTION public."ttr_validate_review"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public."ttr_validate_review"() TO PUBLIC;
DO $$ BEGIN IF NOT EXISTS (select 1 from pg_event_trigger where evtname='ensure_rls') THEN CREATE EVENT TRIGGER ensure_rls ON ddl_command_end WHEN TAG IN ('CREATE TABLE','CREATE TABLE AS','SELECT INTO') EXECUTE FUNCTION public.rls_auto_enable(); END IF; END $$;
ALTER PUBLICATION supabase_realtime ADD TABLE public.ttr_reviews;
COMMIT;
NOTIFY pgrst, 'reload schema';
