-- S3 retention (entry-point spec §5), owner decision of 22 December 2026:
-- a competition's source files are kept until the end of the third calendar
-- day after its end date, in the competition's own time zone; every admin is
-- emailed a day before they go.
--
--   due      = start of (ends_on + 4 days), competition-local
--   notice   at due − 1 day, once per cycle, to every admin's address
--   deletion at the later of due and notice + 1 day, so a late or failed
--            notice moves the deletion instead of skipping the warning
--
-- What goes: the bytes and the upload rows. What stays: source_document
-- (name, sha256, size; bytes_deleted_at set) and all evidence that cites it.
-- A file uploaded after a deletion starts a new cycle with its own notice.
-- Replaces the 30-day sweep of 09-api.sql. Isolated restore ONLY.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regprocedure('csdm_api.record_upload(uuid,text,text,bigint,text,text)') IS NULL
 THEN RAISE EXCEPTION 'S3 retention requires the S3 entry point on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

DROP FUNCTION csdm_api.sweep_uploads(int, boolean);

ALTER TABLE csdm.source_document ADD COLUMN bytes_deleted_at timestamptz;

CREATE TABLE csdm.retention_notice (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 competition_id text NOT NULL REFERENCES csdm.competition_state,
 due_at timestamptz NOT NULL,
 notified_at timestamptz NOT NULL,
 recipients text[] NOT NULL CHECK (cardinality(recipients) > 0),
 deleted_at timestamptz,
 object_count int,
 CHECK (deleted_at IS NULL OR deleted_at >= notified_at + interval '1 day')
);
-- one open cycle per competition
CREATE UNIQUE INDEX retention_notice_open ON csdm.retention_notice (competition_id) WHERE deleted_at IS NULL;
ALTER TABLE csdm.retention_notice ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON csdm.retention_notice FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION csdm.retention_due(p_ends_on date, p_timezone text) RETURNS timestamptz
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT ((p_ends_on + 4)::timestamp) AT TIME ZONE p_timezone $$;

-- What the daily run must do now. service_role only.
CREATE FUNCTION csdm_api.retention_plan(p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE admins text[];
BEGIN
 SELECT array_agg(DISTINCT u.email ORDER BY u.email) INTO admins
 FROM public.profiles p JOIN auth.users u ON u.id = p.user_id WHERE p.role = 'admin' AND u.email IS NOT NULL;
 RETURN jsonb_build_object('now', p_now, 'recipients', coalesce(to_jsonb(admins), '[]'),
  'notify', (SELECT coalesce(jsonb_agg(jsonb_build_object('competition_id', c.id, 'name', c.name, 'ends_on', c.ends_on, 'timezone', c.timezone,
        'due_at', csdm.retention_due(c.ends_on, c.timezone), 'files', l.files) ORDER BY c.id), '[]')
     FROM public.competitions c JOIN LATERAL (SELECT count(DISTINCT object_key) AS files FROM csdm.upload WHERE competition_id = c.id) l ON l.files > 0
     WHERE p_now >= csdm.retention_due(c.ends_on, c.timezone) - interval '1 day'
       AND NOT EXISTS (SELECT 1 FROM csdm.retention_notice n WHERE n.competition_id = c.id AND n.deleted_at IS NULL)),
  'delete', (SELECT coalesce(jsonb_agg(jsonb_build_object('competition_id', n.competition_id, 'notice_id', n.id,
        'object_keys', (SELECT jsonb_agg(DISTINCT object_key) FROM csdm.upload WHERE competition_id = n.competition_id)) ORDER BY n.competition_id), '[]')
     FROM csdm.retention_notice n
     WHERE n.deleted_at IS NULL AND p_now >= greatest(n.due_at, n.notified_at + interval '1 day')
       AND EXISTS (SELECT 1 FROM csdm.upload WHERE competition_id = n.competition_id)));
END $$;

-- Called after the email was accepted by the mail service.
CREATE FUNCTION csdm_api.retention_notified(p_competition text, p_recipients text[], p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE c record; id uuid;
BEGIN
 SELECT * INTO c FROM public.competitions WHERE public.competitions.id = p_competition;
 INSERT INTO csdm.retention_notice(competition_id, due_at, notified_at, recipients)
 VALUES (p_competition, csdm.retention_due(c.ends_on, c.timezone), p_now, p_recipients)
 ON CONFLICT (competition_id) WHERE deleted_at IS NULL DO NOTHING RETURNING retention_notice.id INTO id;
 IF id IS NOT NULL THEN
  INSERT INTO csdm.audit_event(competition_id, event_type, detail)
  VALUES (p_competition, 'S3_RETENTION_NOTIFIED', jsonb_build_object('notice_id', id, 'recipients', cardinality(p_recipients), 'due_at', csdm.retention_due(c.ends_on, c.timezone)));
 END IF;
 RETURN jsonb_build_object('notice_id', id);
END $$;

-- Called after the bytes were deleted from the bucket.
CREATE FUNCTION csdm_api.retention_deleted(p_notice uuid, p_object_keys text[], p_now timestamptz DEFAULT now()) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE n record; k int;
BEGIN
 SELECT * INTO n FROM csdm.retention_notice WHERE id = p_notice AND deleted_at IS NULL FOR UPDATE;
 IF NOT FOUND OR p_now < greatest(n.due_at, n.notified_at + interval '1 day') THEN
  RAISE EXCEPTION 'RETENTION_NOT_DUE: notice % is not due', p_notice;
 END IF;
 UPDATE csdm.source_document sd SET bytes_deleted_at = p_now
 WHERE sd.competition_id = n.competition_id AND sd.object_key = ANY(p_object_keys) AND sd.bytes_deleted_at IS NULL;
 DELETE FROM csdm.upload WHERE competition_id = n.competition_id AND object_key = ANY(p_object_keys);
 GET DIAGNOSTICS k = ROW_COUNT;
 UPDATE csdm.retention_notice SET deleted_at = p_now, object_count = cardinality(p_object_keys) WHERE id = p_notice;
 INSERT INTO csdm.audit_event(competition_id, event_type, detail)
 VALUES (n.competition_id, 'S3_RETENTION_DELETED', jsonb_build_object('notice_id', p_notice, 'objects', cardinality(p_object_keys), 'upload_rows', k));
 RETURN jsonb_build_object('status','DELETED','objects',cardinality(p_object_keys));
END $$;

-- The evidence link says when and why the bytes are gone.
CREATE OR REPLACE FUNCTION csdm_api.source_object(document uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE d record;
BEGIN PERFORM csdm_api.gate();
 SELECT object_key, bytes_deleted_at INTO d FROM csdm.source_document WHERE id = document;
 RETURN CASE
  WHEN d.object_key IS NULL THEN jsonb_build_object('status','ERROR','code','NOT_FOUND','message','no such document')
  WHEN d.bytes_deleted_at IS NOT NULL THEN jsonb_build_object('status','ERROR','code','DELETED',
    'message', 'the file was deleted on '||to_char(d.bytes_deleted_at AT TIME ZONE 'UTC','YYYY-MM-DD')||' under the retention rule; its name and digest remain')
  ELSE jsonb_build_object('object_key', d.object_key) END;
EXCEPTION WHEN OTHERS THEN RETURN csdm_api.error('source_object', SQLSTATE, SQLERRM); END $$;

REVOKE ALL ON FUNCTION csdm.retention_due(date,text), csdm_api.retention_plan(timestamptz), csdm_api.retention_notified(text,text[],timestamptz),
 csdm_api.retention_deleted(uuid,text[],timestamptz), csdm_api.source_object(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION csdm_api.retention_plan(timestamptz), csdm_api.retention_notified(text,text[],timestamptz),
 csdm_api.retention_deleted(uuid,text[],timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION csdm_api.source_object(uuid) TO authenticated;
COMMIT;
