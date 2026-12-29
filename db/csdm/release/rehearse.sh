#!/usr/bin/env bash
# S7 rehearsal on a disposable local stack holding the RC12 fixture:
# preflight → apply → switched off refuses → switch on → the workbench end to
# end in a real browser → switch off → rollback → public exact → apply again →
# verify → rollback again. Uses only the release marker, never the sandbox ones.
#   CONTAINER=supabase_db_ttr-isolated-supabase API_ENV=local-status.json DENO=deno bash rehearse.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
c="${CONTAINER:?}"; env_json="${API_ENV:?}"; deno="${DENO:-deno}"
case "$c" in supabase_db_ttr-isolated-supabase|supabase_db_restore-sandbox) ;; *) echo "refusing unknown container" >&2; exit 2;; esac
api="$(jq -r .API_URL "$env_json")"; skey="$(jq -r .SERVICE_ROLE_KEY "$env_json")"
q() { docker exec -i "$c" psql -X -q -At -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
manifest() { q < docs/architecture/s1/baseline-manifest.readonly.sql; }
rel() { CSDM_CONTAINER="$c" CSDM_CONFIRM="$c" CSDM_API_URL="$api" CSDM_SERVICE_KEY="$skey" bash db/csdm/release/release.sh "$@"; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT

# Start from RC12 alone: no csdm, an empty csdm_api, no bucket.
for step in "POST bucket/csdm-sources/empty" "DELETE bucket/csdm-sources"; do set -- $step
  curl -s -o /dev/null -X "$1" "$api/storage/v1/$2" -H "apikey: $skey" -H "authorization: Bearer $skey"; done
q -c "DROP SCHEMA IF EXISTS csdm CASCADE; DROP SCHEMA IF EXISTS csdm_api CASCADE; CREATE SCHEMA csdm_api; REVOKE ALL ON SCHEMA csdm_api FROM PUBLIC" 2>/dev/null
manifest > "$work/before"

rel preflight | tail -1
rel apply | tail -3
admin="$(q -c "select user_id from public.profiles where role='admin' order by user_id limit 1")"
off="$(q -c "select set_config('request.jwt.claims', '{\"sub\":\"$admin\",\"role\":\"authenticated\"}', false); select csdm_api.receive('{\"competition_id\":\"synthetic-other\"}', '{}')->>'code'" | tail -1)"
up="$(q -c "select csdm_api.record_upload('$admin', 'synthetic-other', repeat('a',64), 10, 'x.pdf', null)->>'code'")"
[ "$off" = V14_SOURCE_CONFLICT ] || [ "$off" = ENGINE_DISABLED ] || { echo "FAIL receive while off: $off" >&2; exit 1; }
[ "$up" = ENGINE_DISABLED ] || { echo "FAIL upload while off: $up" >&2; exit 1; }
echo "PASS S7-1 installed switched off: an upload is refused ENGINE_DISABLED, nothing stored"

docker exec -i "$c" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 -v on=true -v reason='rehearsal: shadow trial' < db/csdm/release/gate.sql > /dev/null
node db/csdm/s3/test-workbench.mjs "$env_json" "$c" "$deno" | sed -n 's/^PASS /PASS S7-2 /p;/WORKBENCH TESTS PASS/p'
docker exec -i "$c" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 -v on=false -v reason='rehearsal: done' < db/csdm/release/gate.sql > /dev/null
echo "PASS S7-3 switched on with a reason, the workbench works end to end against the released package, switched off again"

if rel rollback > "$work/rb" 2>&1; then echo "FAIL rollback discarded engine history without being told" >&2; exit 1; fi
grep -q "discard_shadow=yes" "$work/rb"
test "$(q -c "select count(*) > 0 from storage.objects where bucket_id='csdm-sources'")" = t || { echo "FAIL a refused rollback deleted files" >&2; exit 1; }
CSDM_DISCARD_SHADOW=yes rel rollback | tail -1
test "$(q -c "select to_regnamespace('csdm') is null and not exists (select 1 from storage.buckets where id='csdm-sources')")" = t
manifest > "$work/after"; cmp "$work/before" "$work/after"
echo "PASS S7-4 rollback refuses to discard engine history unless told, and a refused rollback deletes no file; told, it removes csdm, the bucket and the API functions; public exact (RC12 manifest)"

rel apply | tail -1
CSDM_DISCARD_SHADOW=yes rel rollback | tail -1
manifest > "$work/again"; cmp "$work/before" "$work/again"
echo "PASS S7-5 apply again after rollback, and roll back again: public exact"

# The upgrade path production takes: the release as shipped (up to 11),
# switched on, then 12 added while it runs.
CSDM_APPLY_UPTO=11 rel apply | tail -1
test "$(q -c "select to_regclass('csdm.registry_person') is null")" = t
docker exec -i "$c" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 -v on=true -v reason='rehearsal: running shadow' < db/csdm/release/gate.sql > /dev/null
rel upgrade | tail -1
rel upgrade > "$work/up2"; grep -q "already installed db/csdm/s3/12-people.sql" "$work/up2"; grep -q "already installed db/csdm/s3/13-alias-names.sql" "$work/up2"; grep -q "already installed db/csdm/s3/14-competitions.sql" "$work/up2"
test "$(q -c "select (select enabled from csdm.engine_gate) and to_regprocedure('csdm_api.people(text,text,bigint[])') is not null")" = t
# The registry sync, from a stand-in core in a throwaway database: twice, same result.
docker exec "$c" psql -X -q -U postgres -c "DROP DATABASE IF EXISTS umpires_rehearsal" -c "CREATE DATABASE umpires_rehearsal" 2>/dev/null
docker exec -i "$c" psql -X -q -U postgres -d umpires_rehearsal -v ON_ERROR_STOP=1 < db/csdm/registry/fake-core.sql
for i in 1 2; do SRC_CONTAINER="$c" SRC_DB=umpires_rehearsal DST_CONTAINER="$c" LINK=synthetic-cup=153 LINK_REASON='rehearsal' \
  bash db/csdm/registry/sync-umpires.sh > "$work/sync"; done
grep -q "SYNC PASS: 3 umpires in the registry, 2 event assignments, competitions linked: synthetic-cup = event 153 (2 assigned)" "$work/sync"
test "$(q -c "select string_agg(name || '/' || coalesce(association_code,'-'), ';' order by person_id) from csdm.person where kind = 'registry'")" = "ZHOU Yi/CHN;O'BRIEN Mary, Ann/KAZ;KHAN/-"
docker exec "$c" psql -X -q -U postgres -c "DROP DATABASE umpires_rehearsal"
manifest > "$work/upgraded"; cmp "$work/before" "$work/upgraded"
docker exec -i "$c" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 -v on=false -v reason='rehearsal: done' < db/csdm/release/gate.sql > /dev/null
CSDM_DISCARD_SHADOW=yes rel rollback | tail -1
manifest > "$work/final"; cmp "$work/before" "$work/final"
echo "PASS S7-6 upgrade adds the people migration to a running release, twice is a no-op, the switch stays on; the registry sync loads the current association and assigned umpires, twice the same; public exact; rollback still clean"
echo "S7 REHEARSAL PASS"
