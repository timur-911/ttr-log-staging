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
p < db/csdm/s3/07-commit.sql
p < db/csdm/s3/08-reverse.sql
p < db/csdm/s3/09-api.sql
p < db/csdm/s3/10-retention.sql
p < db/csdm/s3/11-workbench.sql
p < db/csdm/s3/12-people.sql
p < db/csdm/s3/13-alias-names.sql
p < db/csdm/s3/14-competitions.sql
echo 'PASS M S3 §6.1, batch_document.local_id, receive, resolve, roles, plan, commit, reversal, the API surface and retention applied'

# Synthetic envelopes from the fixture page models, through the real readers.
node tools/csdm/s3-fixture-envelopes.mjs "$work/s3env" synthetic-cup > /dev/null
python3 tools/csdm/validate-envelope.py "$work"/s3env/*.envelope.json > /dev/null
docker exec "$container" rm -rf /tmp/s3env
docker cp "$work/s3env" "$container:/tmp/s3env"
admin="$(p -At -c "select user_id from public.profiles where role='admin' order by user_id limit 1")"
official="$(p -At -c "select user_id from public.profiles where role<>'admin' order by user_id limit 1")"
cat db/csdm/s3/test-receive.sql db/csdm/s3/test-resolve.sql db/csdm/s3/test-plan.sql db/csdm/s3/test-commit.sql db/csdm/s3/test-reverse.sql db/csdm/s3/test-people.sql db/csdm/s3/test-competitions.sql | p -v admin="$admin" -v official="$official" 2>&1 | sed -n "s/^NOTICE:  //p;/TESTS PASS/p;/ERROR/p;/FAIL/p" | tee "$work/sql-tests"
grep -q 'S3 REVERSE TESTS PASS' "$work/sql-tests"
grep -q 'S3 PEOPLE TESTS PASS' "$work/sql-tests"
grep -q 'S3 COMPETITIONS TESTS PASS' "$work/sql-tests"
bash db/csdm/s3/test-concurrency.sh "$container" "$admin"

# The entry point through the stack's real HTTP API. The engine's isolation
# marker is given to the API's own connections for this run only.
api_env="${S3_API_ENV:-/home/user/sbwork/local-status.json}"
deno_bin="${DENO:-deno}"
admin_sql() { docker exec -i -e PGPASSWORD=postgres "$container" psql -X -q -U supabase_admin -h 127.0.0.1 -d postgres -v ON_ERROR_STOP=1 "$@"; }
rest="${container/supabase_db_/supabase_rest_}"
admin_sql -c "ALTER ROLE authenticator SET csdm.s3_isolated = 'on'"
trap 'admin_sql -c "ALTER ROLE authenticator RESET csdm.s3_isolated" >/dev/null 2>&1; docker restart "$rest" >/dev/null 2>&1; rm -rf "$work"' EXIT
docker restart "$rest" > /dev/null
for i in $(seq 1 30); do curl -fs -o /dev/null "$(jq -r .API_URL "$api_env")/rest/v1/" -H "apikey: $(jq -r .ANON_KEY "$api_env")" && break; sleep 1; done
# Start from an empty bucket: objects of earlier runs have no upload rows here.
curl -fs -o /dev/null -X POST "$(jq -r .API_URL "$api_env")/storage/v1/bucket/csdm-sources/empty" \
 -H "apikey: $(jq -r .SERVICE_ROLE_KEY "$api_env")" -H "authorization: Bearer $(jq -r .SERVICE_ROLE_KEY "$api_env")"
API_URL="$(jq -r .API_URL "$api_env")" ANON_KEY="$(jq -r .ANON_KEY "$api_env")" SERVICE_ROLE_KEY="$(jq -r .SERVICE_ROLE_KEY "$api_env")" CONTAINER="$container" \
 DENO_NO_UPDATE_CHECK=1 "$deno_bin" run --quiet --allow-net --allow-env --allow-read --allow-run=docker db/csdm/s3/test-api.ts "$work/s3env"
# The workbench page in a real browser against the same stack.
node db/csdm/s3/test-workbench.mjs "$api_env" "$container" "$deno_bin" ${S3_SCREENSHOTS:+"$S3_SCREENSHOTS"}

# Nothing in public was written, and S2's own verification still holds.
manifest > "$work/legacy-after"
cmp "$work/legacy-before" "$work/legacy-after"
echo 'PASS P public content and views exact after S3 (RC12 manifest unchanged)'
# S2's verify.sql, after S3 has committed. Its legacy checks are kept whole
# (exact reconstruction of every legacy match, review contexts, provenance of
# every delta). Six lines describe S2's own state and are restated for S3:
# 47 tables (engine_gate, duty_label_map, upload, retention_notice, the five people tables, two alias-spelling tables, the engine's own competitions), revision >= 1 instead of = 1, and the crew-count
# and no-invented-state checks scoped to legacy contest assignments, since S3
# adds duty-block assignments and may mark them replaced or cancelled.
sed -e "s/schemaname='csdm')<>35/schemaname='csdm')<>47/" \
    -e "s/write_mode<>'legacy' OR revision_no<>1)/write_mode<>'legacy' OR (revision_no<1 AND competition_id NOT IN (SELECT competition_id FROM csdm.competition)))/" \
    -e "s/(SELECT count(\*) FROM csdm.competition_state)/(SELECT count(*) FROM csdm.competition_state WHERE competition_id NOT IN (SELECT competition_id FROM csdm.competition))/g" \
    -e "s/IF (SELECT count(\*) FROM csdm.assignment)<>/IF (SELECT count(*) FROM csdm.assignment WHERE target_contest_id IS NOT NULL)<>/" \
    -e "s/EXISTS(SELECT 1 FROM csdm.assignment WHERE status<>'planned'/EXISTS(SELECT 1 FROM csdm.assignment WHERE target_contest_id IS NOT NULL AND status<>'planned'/" \
    db/csdm/s2/verify.sql > "$work/verify-s3.sql"
test "$(diff db/csdm/s2/verify.sql "$work/verify-s3.sql" | grep -c '^>')" = 6
p < "$work/verify-s3.sql" 2>&1 | sed -n 's/^NOTICE:  //p'
echo 'S3 ENGINE AND ENTRY POINT ISOLATED PASS'
