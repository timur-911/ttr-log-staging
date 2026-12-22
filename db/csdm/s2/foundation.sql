-- S2 executable additive SQL, isolated restore ONLY. Not a production migration.
-- Public foreign keys intentionally deferred until cutover: reverse RI triggers
-- would otherwise change live RC12 deletion behavior while shadow is unpublished.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s2_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regclass('public.team_matches') IS NULL
 THEN RAISE EXCEPTION 'S2 requires explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;
CREATE SCHEMA csdm;
REVOKE ALL ON SCHEMA csdm FROM PUBLIC, anon, authenticated, service_role;

-- A single lock row per competition. Legacy writer remains authoritative in S2.
CREATE TABLE csdm.competition_state (
 competition_id text PRIMARY KEY,
 revision_no bigint NOT NULL DEFAULT 0 CHECK (revision_no >= 0),
 write_mode text NOT NULL DEFAULT 'legacy' CHECK (write_mode IN ('legacy','maintenance','canonical')),
 permission_epoch bigint NOT NULL DEFAULT 0 CHECK (permission_epoch >= 0)
);

CREATE TABLE csdm.event (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 code text NOT NULL CHECK (btrim(code)<>''), label text NOT NULL CHECK (btrim(label)<>''),
 kind text NOT NULL CHECK (kind IN ('team','singles','doubles')), category text,
 legacy_profile text, UNIQUE (competition_id,id), UNIQUE (competition_id,code)
);
CREATE TABLE csdm.stage (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, event_id uuid NOT NULL,
 source_key text NOT NULL, label text NOT NULL, kind text NOT NULL CHECK (kind IN ('group','knockout','placement','other','unknown')),
 ordinal integer CHECK (ordinal>0), UNIQUE (competition_id,event_id,id), UNIQUE (competition_id,event_id,source_key),
 FOREIGN KEY (competition_id,event_id) REFERENCES csdm.event (competition_id,id)
);
CREATE TABLE csdm.venue (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 code text NOT NULL, label text NOT NULL, timezone text, is_placeholder boolean NOT NULL DEFAULT false,
 UNIQUE (competition_id,id), UNIQUE (competition_id,code)
);
CREATE TABLE csdm.resource (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, venue_id uuid NOT NULL,
 code text NOT NULL, label text NOT NULL, kind text NOT NULL CHECK (kind IN ('table','call_area','reserve_area','other')),
 table_number integer CHECK (table_number>0), CHECK (table_number IS NULL OR kind='table'),
 UNIQUE (competition_id,id), UNIQUE (competition_id,venue_id,id), UNIQUE (competition_id,venue_id,code),
 FOREIGN KEY (competition_id,venue_id) REFERENCES csdm.venue (competition_id,id)
);
CREATE TABLE csdm.session (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 code text NOT NULL, label text NOT NULL, local_date date NOT NULL, venue_id uuid,
 starts_at timestamptz, ends_at timestamptz, legacy_number smallint CHECK (legacy_number>0),
 CHECK (ends_at IS NULL OR starts_at IS NULL OR ends_at>starts_at),
 UNIQUE (competition_id,id), UNIQUE (competition_id,code),
 FOREIGN KEY (competition_id,venue_id) REFERENCES csdm.venue (competition_id,id)
);

-- Existing player/official IDs are reused, not merged on names.
CREATE TABLE csdm.entry (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, event_id uuid NOT NULL,
 code text NOT NULL, label text NOT NULL, kind text NOT NULL CHECK (kind IN ('team','player','pair')),
 legacy_team_code text,
 CHECK (legacy_team_code IS NULL OR kind='team'),
 UNIQUE (competition_id,id), UNIQUE (competition_id,event_id,id), UNIQUE (competition_id,event_id,code),
 FOREIGN KEY (competition_id,event_id) REFERENCES csdm.event (competition_id,id)
);
CREATE TABLE csdm.entry_member (
 competition_id text NOT NULL, entry_id uuid NOT NULL, player_id bigint NOT NULL,
 member_order smallint CHECK (member_order>0),
 PRIMARY KEY (competition_id,entry_id,player_id),
 UNIQUE (competition_id,entry_id,member_order),
 FOREIGN KEY (competition_id,entry_id) REFERENCES csdm.entry (competition_id,id)
);
CREATE INDEX entry_member_player_idx ON csdm.entry_member(competition_id,player_id);

-- Explicit event choice: a child bout belongs to the parent's team event;
-- kind represents the bout, not an invented standalone competition event.
CREATE TABLE csdm.contest (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, event_id uuid NOT NULL,
 stage_id uuid, kind text NOT NULL CHECK (kind IN ('team_tie','singles','doubles')),
 status text NOT NULL CHECK (status IN ('unknown','planned','confirmed','in_progress','completed','postponed','cancelled')),
 parent_contest_id uuid, bout_ordinal smallint CHECK (bout_ordinal>0),
 CHECK ((parent_contest_id IS NULL AND bout_ordinal IS NULL) OR
        (parent_contest_id IS NOT NULL AND parent_contest_id<>id AND kind IN ('singles','doubles') AND bout_ordinal IS NOT NULL)),
 UNIQUE (competition_id,id), UNIQUE (competition_id,event_id,id),
 UNIQUE (competition_id,parent_contest_id,bout_ordinal),
 FOREIGN KEY (competition_id,event_id) REFERENCES csdm.event (competition_id,id),
 FOREIGN KEY (competition_id,event_id,stage_id) REFERENCES csdm.stage (competition_id,event_id,id),
 FOREIGN KEY (competition_id,event_id,parent_contest_id) REFERENCES csdm.contest (competition_id,event_id,id)
);
CREATE INDEX contest_event_stage_idx ON csdm.contest(competition_id,event_id,stage_id);
CREATE TABLE csdm.contest_side (
 competition_id text NOT NULL, event_id uuid NOT NULL, contest_id uuid NOT NULL,
 side char(1) NOT NULL CHECK (side IN ('A','B')),
 resolution_state text NOT NULL CHECK (resolution_state IN ('resolved','tbd','selector','unknown')),
 entry_id uuid, selector jsonb,
 CHECK ((resolution_state='resolved' AND entry_id IS NOT NULL AND selector IS NULL)
     OR (resolution_state='selector' AND entry_id IS NULL AND selector IS NOT NULL AND jsonb_typeof(selector)='object')
     OR (resolution_state IN ('tbd','unknown') AND entry_id IS NULL AND selector IS NULL)),
 PRIMARY KEY (competition_id,contest_id,side),
 UNIQUE (competition_id,contest_id,entry_id),
 FOREIGN KEY (competition_id,event_id,contest_id) REFERENCES csdm.contest (competition_id,event_id,id),
 FOREIGN KEY (competition_id,event_id,entry_id) REFERENCES csdm.entry (competition_id,event_id,id)
);
-- Child sides reference the two parent team entries; actual singles/pairs are separate.
CREATE TABLE csdm.bout_player (
 competition_id text NOT NULL, contest_id uuid NOT NULL, side char(1) NOT NULL, player_id bigint NOT NULL,
 PRIMARY KEY (competition_id,contest_id,side,player_id), UNIQUE (competition_id,contest_id,player_id),
 FOREIGN KEY (competition_id,contest_id,side) REFERENCES csdm.contest_side
);

CREATE TABLE csdm.placement (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, contest_id uuid NOT NULL,
 venue_id uuid, resource_id uuid, session_id uuid, local_date date NOT NULL,
 time_kind text NOT NULL CHECK (time_kind IN ('FIXED','NOT_BEFORE','FOLLOWED_BY','WINDOW','UNKNOWN')),
 local_time time, timezone text, planned_at timestamptz, window_end_at timestamptz,
 expected_end_at timestamptz, predecessor_id uuid, resource_order integer CHECK (resource_order>0),
 legacy_qualifier text, legacy_scheduled_time time, sequence_unresolved boolean NOT NULL DEFAULT false,
 status text NOT NULL CHECK (status IN ('active','superseded','cancelled')),
 CHECK (resource_id IS NULL OR venue_id IS NOT NULL),
 CHECK (time_kind NOT IN ('FIXED','NOT_BEFORE','WINDOW') OR (local_time IS NOT NULL AND timezone IS NOT NULL AND planned_at IS NOT NULL)),
 CHECK (time_kind<>'WINDOW' OR (window_end_at IS NOT NULL AND window_end_at>planned_at)),
 CHECK (time_kind='WINDOW' OR window_end_at IS NULL),
 CHECK (time_kind NOT IN ('FOLLOWED_BY','UNKNOWN') OR planned_at IS NULL),
 CHECK (time_kind<>'UNKNOWN' OR local_time IS NULL),
 CHECK (time_kind='FOLLOWED_BY' OR (predecessor_id IS NULL AND NOT sequence_unresolved)),
 CHECK (time_kind<>'FOLLOWED_BY' OR predecessor_id IS NOT NULL OR resource_order IS NOT NULL OR sequence_unresolved),
 CHECK (expected_end_at IS NULL OR planned_at IS NULL OR expected_end_at>planned_at),
 CHECK (predecessor_id IS NULL OR predecessor_id<>contest_id),
 UNIQUE (competition_id,id), UNIQUE (competition_id,contest_id,id),
 FOREIGN KEY (competition_id,contest_id) REFERENCES csdm.contest (competition_id,id),
 FOREIGN KEY (competition_id,venue_id) REFERENCES csdm.venue (competition_id,id),
 FOREIGN KEY (competition_id,venue_id,resource_id) REFERENCES csdm.resource (competition_id,venue_id,id),
 FOREIGN KEY (competition_id,session_id) REFERENCES csdm.session (competition_id,id),
 FOREIGN KEY (competition_id,predecessor_id) REFERENCES csdm.contest (competition_id,id)
);
CREATE UNIQUE INDEX placement_one_active ON csdm.placement(competition_id,contest_id) WHERE status='active';
CREATE UNIQUE INDEX placement_fixed_slot ON csdm.placement(competition_id,resource_id,planned_at) WHERE status='active' AND time_kind='FIXED' AND resource_id IS NOT NULL;
CREATE INDEX placement_calendar ON csdm.placement(competition_id,local_date,resource_id,local_time) WHERE status='active';

CREATE TABLE csdm.duty_block (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 code text NOT NULL, duty_kind text NOT NULL, local_date date NOT NULL, session_id uuid, resource_id uuid,
 starts_at timestamptz, ends_at timestamptz, status text NOT NULL CHECK (status IN ('planned','confirmed','cancelled')),
 CHECK (starts_at IS NULL OR ends_at IS NULL OR ends_at>starts_at),
 UNIQUE (competition_id,id), UNIQUE (competition_id,code),
 FOREIGN KEY (competition_id,session_id) REFERENCES csdm.session (competition_id,id),
 FOREIGN KEY (competition_id,resource_id) REFERENCES csdm.resource (competition_id,id)
);
CREATE TABLE csdm.role_definition (
 role_code text PRIMARY KEY, label text NOT NULL, scope text NOT NULL CHECK (scope IN ('contest','duty','both'))
);
CREATE TABLE csdm.rule_profile (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, event_id uuid NOT NULL,
 version integer NOT NULL CHECK (version>0), rules jsonb NOT NULL CHECK (jsonb_typeof(rules)='object'),
 UNIQUE (competition_id,id), UNIQUE (competition_id,event_id,version),
 FOREIGN KEY (competition_id,event_id) REFERENCES csdm.event (competition_id,id)
);
CREATE TABLE csdm.assignment (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 official_id bigint NOT NULL, role_code text NOT NULL REFERENCES csdm.role_definition,
 target_contest_id uuid, target_duty_id uuid, role_slot smallint NOT NULL DEFAULT 1 CHECK (role_slot>0),
 bout_from smallint CHECK (bout_from>0), bout_to smallint CHECK (bout_to>0),
 effective_from timestamptz, effective_to timestamptz,
 status text NOT NULL CHECK (status IN ('planned','confirmed','replaced','cancelled')),
 source_role_label text, assignment_group uuid, profile_id uuid,
 CHECK (num_nonnulls(target_contest_id,target_duty_id)=1),
 CHECK ((bout_from IS NULL AND bout_to IS NULL) OR (target_contest_id IS NOT NULL AND bout_from IS NOT NULL AND bout_to IS NOT NULL AND bout_to>=bout_from)),
 CHECK (effective_from IS NULL OR effective_to IS NULL OR effective_to>effective_from),
 UNIQUE (competition_id,id),
 FOREIGN KEY (competition_id,target_contest_id) REFERENCES csdm.contest (competition_id,id),
 FOREIGN KEY (competition_id,target_duty_id) REFERENCES csdm.duty_block (competition_id,id),
 FOREIGN KEY (competition_id,profile_id) REFERENCES csdm.rule_profile (competition_id,id)
);
CREATE UNIQUE INDEX assignment_active_contest_slot ON csdm.assignment(competition_id,target_contest_id,role_code,role_slot,coalesce(bout_from,0),coalesce(bout_to,0)) WHERE target_contest_id IS NOT NULL AND status IN ('planned','confirmed');
CREATE UNIQUE INDEX assignment_active_duty_slot ON csdm.assignment(competition_id,target_duty_id,role_code,role_slot) WHERE target_duty_id IS NOT NULL AND status IN ('planned','confirmed');
CREATE INDEX assignment_official_idx ON csdm.assignment(competition_id,official_id,status);
CREATE INDEX assignment_duty_idx ON csdm.assignment(competition_id,target_duty_id);

-- Crosswalk is append-only; does not presume legacy slot is canonical identity.
CREATE TABLE csdm.legacy_match_map (
 competition_id text NOT NULL, legacy_match_id bigint NOT NULL, contest_id uuid NOT NULL,
 PRIMARY KEY (competition_id,legacy_match_id), UNIQUE (competition_id,contest_id),
 FOREIGN KEY (competition_id,contest_id) REFERENCES csdm.contest (competition_id,id)
);
-- Stable registry for heterogeneous provenance and external IDs.
-- S2/S3 writer registers entity and verifies concrete row kind/id in same transaction.
CREATE TABLE csdm.entity_key (
 competition_id text NOT NULL REFERENCES csdm.competition_state, entity_kind text NOT NULL
 CHECK (entity_kind IN ('event','stage','venue','resource','session','entry','contest','placement','duty_block','assignment','rule_profile')),
 entity_id uuid NOT NULL, PRIMARY KEY (competition_id,entity_kind,entity_id)
);
CREATE TABLE csdm.external_identity (
 competition_id text NOT NULL, entity_kind text NOT NULL, entity_id uuid NOT NULL,
 issuer text NOT NULL, namespace text NOT NULL, external_key text NOT NULL,
 PRIMARY KEY (competition_id,entity_kind,issuer,namespace,external_key),
 FOREIGN KEY (competition_id,entity_kind,entity_id) REFERENCES csdm.entity_key
);
CREATE INDEX external_identity_entity_idx ON csdm.external_identity(competition_id,entity_kind,entity_id);
CREATE TABLE csdm.reference_alias (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 provider text NOT NULL, raw_key text NOT NULL, official_id bigint, player_id bigint,
 association_code text, valid_from date, valid_to date, approved_by uuid NOT NULL, reason text NOT NULL,
 CHECK (num_nonnulls(official_id,player_id)=1), CHECK (valid_from IS NULL OR valid_to IS NULL OR valid_to>=valid_from)
);
CREATE INDEX reference_alias_lookup ON csdm.reference_alias(competition_id,provider,raw_key);

-- Private immutable source/workbench store. Drafts not visible in schedule projections.
CREATE TABLE csdm.import_batch (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 actor_id uuid, origin text NOT NULL CHECK (origin IN ('document','manual','migration','reversal')),
 adapter_id text NOT NULL, adapter_version text NOT NULL, schema_version text NOT NULL,
 base_revision bigint NOT NULL CHECK (base_revision>=0), scope jsonb NOT NULL CHECK (jsonb_typeof(scope)='object'),
 coverage_mode text NOT NULL CHECK (coverage_mode IN ('PATCH','SNAPSHOT')),
 status text NOT NULL CHECK (status IN ('RECEIVED','EXTRACTING','NORMALIZED','RESOLVING','VALIDATING','WAITING_RESOLUTION','PREVIEW_READY','APPROVED','COMMITTING','COMMITTED','NO_CHANGE','STALE','FAILED','REJECTED','CANCELLED')),
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (competition_id,id)
);
CREATE TABLE csdm.source_document (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL REFERENCES csdm.competition_state,
 sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'), media_type text NOT NULL,
 object_key text NOT NULL, byte_count bigint NOT NULL CHECK (byte_count>0), original_name text NOT NULL,
 issuer text, issued_at timestamptz, received_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (competition_id,id), UNIQUE (competition_id,sha256), UNIQUE (object_key)
);
CREATE TABLE csdm.batch_document (
 competition_id text NOT NULL, batch_id uuid NOT NULL, document_id uuid NOT NULL, source_type text NOT NULL,
 PRIMARY KEY (competition_id,batch_id,document_id),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id),
 FOREIGN KEY (competition_id,document_id) REFERENCES csdm.source_document(competition_id,id)
);
CREATE TABLE csdm.candidate (
 competition_id text NOT NULL, batch_id uuid NOT NULL, candidate_key text NOT NULL, entity_kind text NOT NULL,
 assertion jsonb NOT NULL CHECK (jsonb_typeof(assertion)='object'),
 PRIMARY KEY (competition_id,batch_id,candidate_key),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id)
);
CREATE TABLE csdm.evidence (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, batch_id uuid NOT NULL,
 document_id uuid, candidate_key text, source_kind text NOT NULL CHECK (source_kind IN ('document','manual','legacy_db','derived')),
 locator jsonb NOT NULL CHECK (jsonb_typeof(locator)='object'), raw_value jsonb, normalized_value jsonb,
 actor_id uuid, reason text,
 CHECK ((source_kind='document')=(document_id IS NOT NULL)), CHECK (source_kind<>'manual' OR (actor_id IS NOT NULL AND reason IS NOT NULL)),
 UNIQUE (competition_id,id),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch (competition_id,id),
 FOREIGN KEY (competition_id,batch_id,document_id) REFERENCES csdm.batch_document,
 FOREIGN KEY (competition_id,batch_id,candidate_key) REFERENCES csdm.candidate
);
CREATE TABLE csdm.resolution (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, batch_id uuid NOT NULL,
 candidate_key text NOT NULL, choice jsonb NOT NULL CHECK (jsonb_typeof(choice)='object'),
 actor_id uuid NOT NULL, reason text NOT NULL, resolved_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY (competition_id,batch_id,candidate_key) REFERENCES csdm.candidate
);
CREATE TABLE csdm.import_issue (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, batch_id uuid NOT NULL,
 candidate_key text, code text NOT NULL, severity text NOT NULL CHECK (severity IN ('blocker','warning','info')),
 detail jsonb NOT NULL, resolved_at timestamptz, resolved_by uuid, reason text,
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id),
 FOREIGN KEY (competition_id,batch_id,candidate_key) REFERENCES csdm.candidate
);
CREATE INDEX import_issue_queue ON csdm.import_issue(competition_id,batch_id,severity) WHERE resolved_at IS NULL;

CREATE TABLE csdm.import_plan (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, batch_id uuid NOT NULL,
 base_revision bigint NOT NULL CHECK (base_revision>=0), digest text NOT NULL CHECK (digest ~ '^[0-9a-f]{64}$'),
 plan_payload jsonb NOT NULL CHECK (jsonb_typeof(plan_payload)='object'),
 permission_epoch bigint NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), expires_at timestamptz NOT NULL,
 CHECK (expires_at>created_at), UNIQUE (competition_id,id), UNIQUE (competition_id,batch_id,id),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id)
);
CREATE TABLE csdm.approval (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, plan_id uuid NOT NULL, actor_id uuid NOT NULL,
 acknowledged_issue_ids uuid[] NOT NULL DEFAULT '{}', approved_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL, CHECK (expires_at>approved_at), UNIQUE (competition_id,id), UNIQUE (competition_id,plan_id,id),
 FOREIGN KEY (competition_id,plan_id) REFERENCES csdm.import_plan(competition_id,id)
);
CREATE TABLE csdm.revision (
 competition_id text NOT NULL REFERENCES csdm.competition_state, revision_no bigint NOT NULL CHECK (revision_no>0),
 parent_revision_no bigint NOT NULL CHECK(parent_revision_no=revision_no-1),
 plan_id uuid, batch_id uuid NOT NULL, actor_id uuid, reason text NOT NULL, committed_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (competition_id,revision_no), UNIQUE (competition_id,batch_id), UNIQUE (competition_id,plan_id),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id),
 FOREIGN KEY (competition_id,batch_id,plan_id) REFERENCES csdm.import_plan(competition_id,batch_id,id)
);
CREATE TABLE csdm.entity_delta (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id text NOT NULL, revision_no bigint NOT NULL,
 entity_kind text NOT NULL, entity_id uuid NOT NULL, operation text NOT NULL CHECK (operation IN ('create','update','cancel')),
 before_state jsonb, after_state jsonb NOT NULL CHECK (jsonb_typeof(after_state)='object'),
 CHECK ((operation='create')=(before_state IS NULL)), UNIQUE (competition_id,id),
 UNIQUE (competition_id,revision_no,entity_kind,entity_id),
 FOREIGN KEY (competition_id,revision_no) REFERENCES csdm.revision,
 FOREIGN KEY (competition_id,entity_kind,entity_id) REFERENCES csdm.entity_key
);
CREATE TABLE csdm.field_evidence (
 competition_id text NOT NULL, delta_id uuid NOT NULL, field_path text NOT NULL, evidence_id uuid NOT NULL,
 PRIMARY KEY (competition_id,delta_id,field_path,evidence_id),
 FOREIGN KEY (competition_id,delta_id) REFERENCES csdm.entity_delta(competition_id,id),
 FOREIGN KEY (competition_id,evidence_id) REFERENCES csdm.evidence(competition_id,id)
);
CREATE TABLE csdm.commit_receipt (
 competition_id text NOT NULL, idempotency_key uuid NOT NULL, request_digest text NOT NULL CHECK(request_digest ~ '^[0-9a-f]{64}$'),
 plan_id uuid NOT NULL, approval_id uuid NOT NULL, revision_no bigint, result text NOT NULL CHECK(result IN ('COMMITTED','NO_CHANGE')),
 response jsonb NOT NULL, committed_at timestamptz NOT NULL DEFAULT now(),
 CHECK ((result='COMMITTED')=(revision_no IS NOT NULL)),
 PRIMARY KEY (competition_id,idempotency_key), UNIQUE (competition_id,plan_id),
 FOREIGN KEY (competition_id,plan_id,approval_id) REFERENCES csdm.approval(competition_id,plan_id,id),
 FOREIGN KEY (competition_id,revision_no) REFERENCES csdm.revision
);
CREATE TABLE csdm.audit_event (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, competition_id text REFERENCES csdm.competition_state,
 batch_id uuid, actor_id uuid, event_type text NOT NULL, detail jsonb NOT NULL, occurred_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY (competition_id,batch_id) REFERENCES csdm.import_batch(competition_id,id)
);
CREATE INDEX audit_event_history ON csdm.audit_event(competition_id,occurred_at DESC);

-- Historical context is frozen from baseline projection, NOT purported observed facts.
-- No FK to ttr_reviews here: RC12 admin review deletion remains allowed; tombstone/audit retained.
-- When a review is deleted, do not expose its context to ordinary reads.
CREATE TABLE csdm.review_context (
 review_id uuid PRIMARY KEY, competition_id text NOT NULL, contest_id uuid NOT NULL, child_contest_id uuid,
 revision_no bigint NOT NULL, context_basis text NOT NULL CHECK (context_basis IN ('legacy_baseline','at_review_entry','authorized_review_correction')),
 context jsonb NOT NULL CHECK (jsonb_typeof(context)='object'), captured_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY (competition_id,contest_id) REFERENCES csdm.contest (competition_id,id),
 FOREIGN KEY (competition_id,child_contest_id) REFERENCES csdm.contest (competition_id,id),
 FOREIGN KEY (competition_id,revision_no) REFERENCES csdm.revision
);
CREATE INDEX review_context_contest ON csdm.review_context(competition_id,contest_id);

-- Deny all direct data API access in this draft. No web grants or policies.
-- S2 validates owner/default privileges and unexposed schema; S3 supplies
-- narrow roles/policies/API, read projections and mutation guards before any use.
DO $$
DECLARE t record;
BEGIN
 FOR t IN SELECT tablename FROM pg_catalog.pg_tables WHERE schemaname='csdm' LOOP
   EXECUTE format('ALTER TABLE csdm.%I ENABLE ROW LEVEL SECURITY',t.tablename);
 END LOOP;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA csdm FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA csdm FROM PUBLIC, anon, authenticated, service_role;
-- Prevent accidental public grants on objects later added by this migration owner.
ALTER DEFAULT PRIVILEGES IN SCHEMA csdm REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA csdm REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA csdm REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
-- Direct client roles forbidden; no policies or writer functions exposed in S2.
INSERT INTO csdm.role_definition(role_code,label,scope) VALUES
 ('U','Umpire','contest'),('AU','Assistant umpire','contest'),('CALL_AREA','Call area','duty'),
 ('RESERVE','Reserve','duty'),('TTR','TTR official','both');
COMMIT;
