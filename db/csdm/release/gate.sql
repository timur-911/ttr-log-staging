-- Turn the engine on or off, with a reason. Run by the owner:
--   psql ... -v on=true  -v reason='shadow trial on <competition>' -f gate.sql
--   psql ... -v on=false -v reason='paused: <why>' -f gate.sql
\set ON_ERROR_STOP 1
BEGIN;
SELECT CASE WHEN :'reason' ~ '\S' THEN true ELSE 1/0 = 1 END AS reason_given \gset
UPDATE csdm.engine_gate SET enabled = :'on'::boolean, changed_by = current_user, changed_at = now(), reason = :'reason' WHERE singleton;
INSERT INTO csdm.audit_event(event_type, detail)
VALUES ('S7_ENGINE_GATE', jsonb_build_object('enabled', :'on'::boolean, 'reason', :'reason', 'by', current_user));
SELECT enabled, mode, changed_at, reason FROM csdm.engine_gate;
COMMIT;
