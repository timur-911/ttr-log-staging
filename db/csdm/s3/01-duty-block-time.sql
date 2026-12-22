-- S3 §6.1 — a duty block records the time the document printed.
-- Owner decision of 20 December 2026: duty_block gains the wall clock and the
-- zone, mirroring csdm.placement, with the same rule — a timed duty block
-- carries the local time, the zone and the instant together, or none of them.
-- Additive. Isolated restore ONLY. Not a production migration.
BEGIN;
DO $$ BEGIN
 IF (current_setting('csdm.s3_isolated',true) IS DISTINCT FROM 'on' AND current_setting('csdm.release',true) IS DISTINCT FROM 'csdm-v1')
 OR current_database() <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('server_version_num')::int/10000 <> 17
 OR to_regclass('csdm.duty_block') IS NULL
 THEN RAISE EXCEPTION 'S3 requires the S2 foundation on an explicit isolated PostgreSQL 17 restore'; END IF;
 IF EXISTS (SELECT 1 FROM csdm.competition_state WHERE write_mode <> 'legacy')
 THEN RAISE EXCEPTION 'S3 sandbox migration refuses a published shadow'; END IF;
END $$;
SET LOCAL search_path=pg_catalog,public;

ALTER TABLE csdm.duty_block
 ADD COLUMN local_time time,
 ADD COLUMN timezone text;

-- All three or none: "11:00" without a zone is not an instant, and an instant
-- without the printed wall clock loses what the document actually said.
ALTER TABLE csdm.duty_block
 ADD CONSTRAINT duty_block_time_triple
 CHECK (num_nonnulls(local_time, timezone, starts_at) IN (0, 3));

-- The instant is derived from the date, the clock and the zone, never stated
-- independently of them. timezone(text, timestamp) is immutable, so the rule
-- can live in the table rather than in every writer.
ALTER TABLE csdm.duty_block
 ADD CONSTRAINT duty_block_instant_matches_clock
 CHECK (local_time IS NULL OR starts_at = timezone(timezone, local_date + local_time));

-- A zone name the server does not know would make the check above raise at
-- write time with an unhelpful error; refuse it by name instead.
CREATE FUNCTION csdm.duty_block_zone_known() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
 IF NEW.timezone IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = NEW.timezone) THEN
  RAISE EXCEPTION 'V06_INVALID_TIME: unknown time zone %', NEW.timezone USING ERRCODE = 'check_violation';
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION csdm.duty_block_zone_known() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER duty_block_zone_known BEFORE INSERT OR UPDATE OF timezone ON csdm.duty_block
 FOR EACH ROW EXECUTE FUNCTION csdm.duty_block_zone_known();

CREATE INDEX duty_block_calendar ON csdm.duty_block(competition_id, local_date, resource_id, local_time)
 WHERE status <> 'cancelled';
COMMIT;
