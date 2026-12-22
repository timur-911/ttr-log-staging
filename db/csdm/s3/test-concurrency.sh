#!/usr/bin/env bash
# S3 §3: two sessions committing to one competition at the same moment.
# Called by run-isolated.sh after the SQL tests, with the container name and
# the admin user id. Three real connections:
#   A commits plan 1 and holds its transaction open for 3 seconds;
#   B commits plan 1 again under another key while A holds the lock;
#   C commits plan 2, approved against the same base revision.
# Expected: B and C wait on the competition lock (seen from a 4th session),
# then B gets A's receipt back and C is refused V11. One revision is added.
set -euo pipefail
container="$1"; admin="$2"
q() { docker exec -i -e PGOPTIONS='-c csdm.s3_isolated=on' "$container" psql -X -q -At -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
claims="select set_config('request.jwt.claims', '{\"sub\":\"$admin\",\"role\":\"authenticated\"}', false);"

# Two reversals of the current revision, both approved at the same base.
read -r p1 d1 p2 d2 base < <(q <<SQL | tail -1
$claims
CREATE FUNCTION pg_temp.proposed(reason text) RETURNS text LANGUAGE plpgsql AS \$\$
DECLARE r jsonb; p record; w uuid[];
BEGIN
 r := csdm.reverse_revision('synthetic-cup', (SELECT revision_no FROM csdm.competition_state WHERE competition_id = 'synthetic-cup'), reason);
 SELECT id, digest INTO p FROM csdm.import_plan WHERE id = (r->>'plan_id')::uuid;
 SELECT array_agg(id) INTO w FROM csdm.import_issue WHERE batch_id = (r->>'batch_id')::uuid AND resolved_at IS NULL AND severity = 'warning';
 IF csdm.approve_plan(p.id, p.digest, w)->>'status' <> 'APPROVED' THEN RAISE EXCEPTION 'FAIL approve %', reason; END IF;
 RETURN p.id || ' ' || p.digest;
END \$\$;
SELECT pg_temp.proposed('race one') || ' ' || pg_temp.proposed('race two') || ' ' || (SELECT revision_no FROM csdm.competition_state WHERE competition_id = 'synthetic-cup');
SQL
)
k1=$(cat /proc/sys/kernel/random/uuid); k2=$(cat /proc/sys/kernel/random/uuid); k3=$(cat /proc/sys/kernel/random/uuid)
out="$(mktemp -d)"
q > "$out/a" <<SQL &
$claims
BEGIN;
SELECT csdm.commit_plan('$p1', '$d1', '$k1')->>'status';
SELECT pg_sleep(3);
COMMIT;
SQL
a=$!
sleep 1
q > "$out/b" 2>&1 <<SQL &
$claims
SELECT csdm.commit_plan('$p1', '$d1', '$k2');
SQL
b=$!
q > "$out/c" 2>&1 <<SQL &
$claims
SELECT csdm.commit_plan('$p2', '$d2', '$k3');
SQL
c=$!
sleep 1
waiting=$(q -c "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and query like '%csdm.commit_plan%'")
wait $a $b $c
grep -qx COMMITTED "$out/a" || { echo "FAIL A: $(cat "$out/a")" >&2; exit 1; }
grep -q '"replayed": true' "$out/b" && grep -q '"status": "COMMITTED"' "$out/b" || { echo "FAIL B: $(cat "$out/b")" >&2; exit 1; }
grep -q '"code": "V11_STALE_PLAN"' "$out/c" && grep -q "at revision $((base+1))" "$out/c" || { echo "FAIL C: $(cat "$out/c")" >&2; exit 1; }
test "$waiting" = 2 || { echo "FAIL expected B and C waiting on the lock, saw $waiting" >&2; exit 1; }
test "$(q -c "select revision_no from csdm.competition_state where competition_id='synthetic-cup'")" = $((base+1))
test "$(q -c "select count(*) from csdm.commit_receipt where plan_id in ('$p1','$p2')")" = 1
test "$(q -c "select status from csdm.import_batch b join csdm.import_plan p on p.batch_id = b.id where p.id = '$p2'")" = STALE
rm -rf "$out"
echo "PASS C3 two sessions at once: both waited on the competition lock; the same plan under a second key replays the first receipt; a plan approved at revision $base is refused V11 once $((base+1)) exists; one revision written"
