#!/usr/bin/env bash
# Run only against the known local disposable Docker container, no DB URL.
# Run from repo root. Requires pre-restored RC12 synthetic/owner local test data.
set -euo pipefail
container="${1:-}"
case "$container" in
 supabase_db_ttr-isolated-supabase|supabase_db_restore-sandbox|supabase_db_ttr-s2-isolated) ;;
 *) echo "Refusing unknown container name; use a verified disposable restore" >&2; exit 2;;
esac
test "$(docker inspect -f '{{.State.Running}}' "$container")" = true
test "$(docker inspect -f '{{.Name}}' "$container")" = "/$container"
# No remote host/client URL or linked CLI. Owner must verify container is disposable.
docker exec "$container" psql -X -U postgres -d postgres -Atc "select current_setting('server_version_num')::int/10000" | grep -qx 17
p() { docker exec -i -e PGOPTIONS='-c csdm.s2_isolated=on' "$container" psql -X -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
manifest() { p -Atq < docs/architecture/s1/baseline-manifest.readonly.sql; }
private() { p -Atq < db/csdm/s2/capture-private.sql; }
manifest > "$work/legacy-before"
p < db/csdm/s2/foundation.sql
p < db/csdm/s2/backfill.sql
p < db/csdm/s2/verify.sql
manifest > "$work/legacy-after"
cmp "$work/legacy-before" "$work/legacy-after"
echo 'PASS F01 public content and views exact after forward'
private > "$work/private-before"
p < db/csdm/s2/backfill.sql
p < db/csdm/s2/verify.sql
private > "$work/private-after"
cmp "$work/private-before" "$work/private-after"
echo 'PASS F02 rerun identical complete private rows (UUIDs, revisions, evidence, receipts)'
# Explicit synthetic-only destructive tests. Not run on an owner's restored dataset.
if [[ "$container" == supabase_db_ttr-isolated-supabase && "${S2_SYNTHETIC_CI:-}" == yes ]]; then
 p -c "UPDATE public.team_matches SET scheduled_time='11:01' WHERE competition_id='synthetic-cup' AND id=3"
 if p < db/csdm/s2/backfill.sql > "$work/drift.log" 2>&1; then echo 'Source drift unexpectedly accepted'; exit 1; fi
 grep -q 'S2 baseline drift' "$work/drift.log"
 p -c "UPDATE public.team_matches SET scheduled_time='11:00' WHERE competition_id='synthetic-cup' AND id=3"
 private > "$work/private-after-drift"
 cmp "$work/private-before" "$work/private-after-drift"
 echo 'PASS F03 source drift rejected; no partial canonical state'
 p -c "UPDATE csdm.contest SET status='planned' WHERE id=(SELECT contest_id FROM csdm.legacy_match_map WHERE legacy_match_id=3)"
 if p < db/csdm/s2/backfill.sql > "$work/tamper.log" 2>&1; then echo 'Private drift unexpectedly accepted'; exit 1; fi
 grep -q 'S2 baseline drift' "$work/tamper.log"
 p -c "UPDATE csdm.contest SET status='unknown' WHERE id=(SELECT contest_id FROM csdm.legacy_match_map WHERE legacy_match_id=3)"
 private > "$work/private-after-tamper"
 cmp "$work/private-before" "$work/private-after-tamper"
 echo 'PASS F04 private drift rejected; no silent overwrite'
 # Test real SQL role denial and cross-competition FK.
 if p -c "SET ROLE authenticated; SELECT * FROM csdm.contest;" > "$work/auth.log" 2>&1; then echo 'Private read unexpectedly granted'; exit 1; fi
 grep -q 'permission denied' "$work/auth.log"
 if p -c "SET ROLE anon; SELECT * FROM csdm.contest;" > "$work/anon.log" 2>&1; then echo 'Anon read unexpectedly granted'; exit 1; fi
 grep -q 'permission denied' "$work/anon.log"
 if p -c "SET ROLE service_role; SELECT * FROM csdm.contest;" > "$work/service.log" 2>&1; then echo 'Service role read unexpectedly granted'; exit 1; fi
 grep -q 'permission denied' "$work/service.log"
 if p -c "UPDATE csdm.contest SET event_id=(SELECT id FROM csdm.event WHERE competition_id='synthetic-other') WHERE competition_id='synthetic-cup';" > "$work/scope.log" 2>&1; then echo 'Cross-scope reference unexpectedly accepted'; exit 1; fi
 grep -q 'foreign key constraint' "$work/scope.log"
 echo 'PASS F05 role denials and scoped FK'
 p < db/csdm/s2/rollback-isolated.sql
 test "$(p -Atq -c "SELECT to_regnamespace('csdm') IS NULL")" = t
 manifest > "$work/legacy-rollback"
 cmp "$work/legacy-before" "$work/legacy-rollback"
 p < db/csdm/s2/foundation.sql
 p < db/csdm/s2/backfill.sql
 p < db/csdm/s2/verify.sql
 manifest > "$work/legacy-reforward"
 cmp "$work/legacy-before" "$work/legacy-reforward"
 echo 'PASS F06 rollback and repeated forward public parity (new UUIDs after deliberate shadow drop)'
fi
echo 'S2 ISOLATED FOUNDATION PASS'
