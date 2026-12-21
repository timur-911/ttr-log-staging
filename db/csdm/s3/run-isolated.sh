#!/usr/bin/env bash
# S3 sandbox run: §6.1 migration, the receive function, and its tests.
# Run from repo root against a known disposable container that already holds
# the RC12 fixture and the S2 foundation (db/csdm/s2/run-isolated.sh PASS),
# with no S3 objects yet. No DB URL, no linked CLI, no remote project.
set -euo pipefail
container="${1:-}"
case "$container" in
 supabase_db_ttr-isolated-supabase|supabase_db_restore-sandbox|supabase_db_ttr-s2-isolated) ;;
 *) echo "Refusing unknown container name; use a verified disposable restore" >&2; exit 2;;
esac
test "$(docker inspect -f '{{.State.Running}}' "$container")" = true
docker exec "$container" psql -X -U postgres -d postgres -Atc "select current_setting('server_version_num')::int/10000" | grep -qx 17
test "$(docker exec "$container" psql -X -U postgres -d postgres -Atc "select to_regnamespace('csdm') is not null and to_regprocedure('csdm.receive_batch(jsonb,jsonb)') is null")" = t \
 || { echo "Needs S2 applied and S3 not yet applied" >&2; exit 2; }
p() { docker exec -i -e PGOPTIONS='-c csdm.s2_isolated=on -c csdm.s3_isolated=on' "$container" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
manifest() { p -At < docs/architecture/s1/baseline-manifest.readonly.sql; }

manifest > "$work/legacy-before"
p < db/csdm/s3/01-duty-block-time.sql
p < db/csdm/s3/02-batch-document-local-id.sql
p < db/csdm/s3/03-receive.sql
p < db/csdm/s3/04-resolve.sql
p < db/csdm/s3/05-roles.sql
p < db/csdm/s3/06-plan.sql
echo 'PASS M S3 §6.1, batch_document.local_id, receive, resolve, roles and plan applied'

# Synthetic envelopes from the fixture page models, through the real readers.
node tools/csdm/s3-fixture-envelopes.mjs "$work/s3env" synthetic-cup > /dev/null
python3 tools/csdm/validate-envelope.py "$work"/s3env/*.envelope.json > /dev/null
docker exec "$container" rm -rf /tmp/s3env
docker cp "$work/s3env" "$container:/tmp/s3env"
admin="$(p -At -c "select user_id from public.profiles where role='admin' order by user_id limit 1")"
official="$(p -At -c "select user_id from public.profiles where role<>'admin' order by user_id limit 1")"
cat db/csdm/s3/test-receive.sql db/csdm/s3/test-resolve.sql db/csdm/s3/test-plan.sql | p -v admin="$admin" -v official="$official" 2>&1 | sed -n "s/^NOTICE:  //p;/TESTS PASS/p;/ERROR/p;/FAIL/p"

# Nothing in public was written, and S2's own verification still holds.
manifest > "$work/legacy-after"
cmp "$work/legacy-before" "$work/legacy-after"
echo 'PASS P public content and views exact after S3 (RC12 manifest unchanged)'
# S2 verify counts exactly 35 tables; S3 adds duty_label_map (§6.2), so the
# same checks run with 36 expected. Nothing else in verify.sql is changed.
sed "s/schemaname='csdm')<>35/schemaname='csdm')<>36/" db/csdm/s2/verify.sql | p 2>&1 | sed -n 's/^NOTICE:  //p'
echo 'S3 RECEIVE, RESOLVE AND PLAN ISOLATED PASS'
