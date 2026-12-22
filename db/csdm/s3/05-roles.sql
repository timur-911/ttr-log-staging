-- S3 — roles for crews recorded on duty blocks. Owner decisions of 21 December 2026:
--  1. RACKET_CONTROL exists, for duties.
--  2. U and AU may be assigned to a contest or to a duty block: §2.2 records the
--     crew printed under a table for a session against a duty block.
-- Reference data only. Isolated restore ONLY.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR to_regprocedure('csdm.role_of(text,text)') IS NULL
 THEN RAISE EXCEPTION 'S3 roles require S3 resolve on an explicit isolated PostgreSQL 17 restore'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

INSERT INTO csdm.role_definition(role_code, label, scope) VALUES ('RACKET_CONTROL', 'Racket control', 'duty');
UPDATE csdm.role_definition SET scope = 'both' WHERE role_code IN ('U','AU') AND scope = 'contest';
DO $$ BEGIN
 IF (SELECT count(*) FROM csdm.role_definition WHERE role_code IN ('U','AU') AND scope = 'both') <> 2 THEN
  RAISE EXCEPTION 'U and AU were not contest-scoped as S2 left them';
 END IF;
END $$;

-- A racket-control column now has a role to carry.
CREATE OR REPLACE FUNCTION csdm.role_of(adapter_role text, duty_kind text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
 SELECT CASE
  WHEN adapter_role = 'RES' THEN 'RESERVE'
  WHEN adapter_role IS NOT NULL THEN adapter_role
  WHEN duty_kind = 'call_area' THEN 'CALL_AREA'
  WHEN duty_kind = 'reserve_shift' THEN 'RESERVE'
  WHEN duty_kind = 'video_review' THEN 'TTR'
  WHEN duty_kind = 'racket_control' THEN 'RACKET_CONTROL'
 END $$;
REVOKE ALL ON FUNCTION csdm.role_of(text,text) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
