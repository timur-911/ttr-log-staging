#!/usr/bin/env bash
# S7 release runner for the CSDM schedule engine (shadow mode).
#
#   release.sh preflight|apply|verify|upgrade|rollback
#
# Target, one of:
#   CSDM_CONTAINER=<docker container>          a local stack (rehearsal)
#   CSDM_DB_URL=postgresql://postgres:...       a remote database (production)
# For apply and rollback also:
#   CSDM_CONFIRM=<the same container name or the DB host>   typed, not defaulted
# For rollback, to empty and remove the bucket:
#   CSDM_API_URL, CSDM_SERVICE_KEY
#
# apply installs S2 (schema and backfill from public) and S3 (engine, API
# surface, retention, workbench reads) under the release marker
# csdm.release=csdm-v1, switched off. It never writes public.
# upgrade adds, to an installed release, each later migration it does not
# hold yet (12-people.sql), whether the engine is on or off, and checks it.
set -euo pipefail
cd "$(dirname "$0")/../../.."
cmd="${1:-}"
if [ -n "${CSDM_CONTAINER:-}" ]; then
  target="$CSDM_CONTAINER"
  psql_() { docker exec -i "$CSDM_CONTAINER" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
elif [ -n "${CSDM_DB_URL:-}" ]; then
  target="$(printf '%s' "$CSDM_DB_URL" | sed -E 's#^[^@]*@([^:/?]+).*#\1#')"
  psql_() { psql "$CSDM_DB_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }
else echo "set CSDM_CONTAINER or CSDM_DB_URL" >&2; exit 2; fi
confirm() { [ "${CSDM_CONFIRM:-}" = "$target" ] || { echo "Refusing: set CSDM_CONFIRM=$target to $cmd on $target" >&2; exit 2; }; }
files=(db/csdm/s2/foundation.sql db/csdm/s2/backfill.sql
  db/csdm/s3/01-duty-block-time.sql db/csdm/s3/02-batch-document-local-id.sql db/csdm/s3/03-receive.sql
  db/csdm/s3/04-resolve.sql db/csdm/s3/05-roles.sql db/csdm/s3/06-plan.sql db/csdm/s3/07-commit.sql
  db/csdm/s3/08-reverse.sql db/csdm/s3/09-api.sql db/csdm/s3/10-retention.sql db/csdm/s3/11-workbench.sql db/csdm/s3/12-people.sql db/csdm/s3/13-alias-names.sql db/csdm/s3/14-competitions.sql)
# Rehearsal only: install the release as it was before a later migration.
if [ -n "${CSDM_APPLY_UPTO:-}" ]; then
  keep=(); for f in "${files[@]}"; do keep+=("$f"); case "$f" in *"/$CSDM_APPLY_UPTO-"*) break;; esac; done; files=("${keep[@]}")
fi
# Later migrations and how to tell they are already installed.
upgrades=("db/csdm/s3/12-people.sql|csdm.registry_person" "db/csdm/s3/13-alias-names.sql|csdm.alias_printed_name" "db/csdm/s3/14-competitions.sql|csdm.competition")

verify() {
  # S2's own verification, restated for the tables S3 adds (44) and still
  # requiring revision 1 everywhere: nothing has been imported yet.
  # 39 tables as shipped, 44 once 12-people.sql is in, 46 with 13-alias-names.sql, 47 with 14-competitions.sql.
  n=$(psql_ -At -c "select 39 + case when to_regclass('csdm.registry_person') is null then 0 else 5 end + case when to_regclass('csdm.alias_printed_name') is null then 0 else 2 end + case when to_regclass('csdm.competition') is null then 0 else 1 end")
  # The engine's own tournaments have no counterpart in public: count the others.
  own=""; [ "$(psql_ -At -c "select to_regclass('csdm.competition') is not null")" = t ] && own=" WHERE competition_id NOT IN (SELECT competition_id FROM csdm.competition)"
  sed -e "s/schemaname='csdm')<>35/schemaname='csdm')<>$n/" -e "s/(SELECT count(\*) FROM csdm.competition_state)/(SELECT count(*) FROM csdm.competition_state$own)/g" db/csdm/s2/verify.sql | psql_ 2>&1 | sed -n 's/^NOTICE:  //p'
  psql_ < db/csdm/release/verify-release.sql
}

case "$cmd" in
  preflight) psql_ -At < db/csdm/release/preflight.sql ;;
  apply)
    confirm
    psql_ -At < db/csdm/release/preflight.sql
    # The release marker is set inside the session, not as a startup option,
    # so it also passes through Supabase's connection pooler.
    for f in "${files[@]}"; do { echo "SET csdm.release = 'csdm-v1';"; cat "$f"; } | psql_ > /dev/null; echo "applied $f"; done
    verify
    echo "APPLY PASS on $target: installed switched off; turn on with db/csdm/release/gate.sql" ;;
  verify) verify ;;
  upgrade)
    confirm
    test "$(psql_ -At -c "select to_regprocedure('csdm_api.queue(uuid)') is not null")" = t || { echo "Refusing: no installed release" >&2; exit 2; }
    for u in "${upgrades[@]}"; do
      f="${u%%|*}"; marker="${u#*|}"
      if [ "$(psql_ -At -c "select to_regclass('$marker') is null")" = t ]; then
        { echo "SET csdm.release = 'csdm-v1';"; cat "$f"; } | psql_ > /dev/null; echo "applied $f"
      else echo "already installed $f"; fi
    done
    # The release checks, except that the switch may be on: the shadow runs.
    test "$(psql_ -At -c "select count(*) from pg_tables where schemaname='csdm'")" = 47 || { echo "FAIL csdm table count" >&2; exit 1; }
    sed "/the engine is switched on/d" db/csdm/release/verify-release.sql | psql_
    echo "UPGRADE PASS on $target" ;;
  rollback)
    confirm
    # Every refusal comes before anything is deleted, the files included.
    psql_ ${CSDM_DISCARD_SHADOW:+-v discard_shadow=yes} -v check_only=yes < db/csdm/release/rollback-release.sql
    if [ -n "${CSDM_API_URL:-}" ]; then
      for step in "POST bucket/csdm-sources/empty" "DELETE bucket/csdm-sources"; do
        set -- $step
        body=$(curl -s -w ' HTTP%{http_code}' -X "$1" "$CSDM_API_URL/storage/v1/$2" -H "apikey: $CSDM_SERVICE_KEY" -H "authorization: Bearer $CSDM_SERVICE_KEY")
        case "$body" in *HTTP200|*'Bucket not found'*) ;; *) echo "storage $step: $body" >&2; exit 1;; esac
      done
    fi
    psql_ ${CSDM_DISCARD_SHADOW:+-v discard_shadow=yes} < db/csdm/release/rollback-release.sql ;;
  *) echo "usage: release.sh preflight|apply|verify|upgrade|rollback" >&2; exit 2 ;;
esac
