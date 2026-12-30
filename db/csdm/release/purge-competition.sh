#!/usr/bin/env bash
# Removes one tournament's imported data from csdm, after saving a copy.
#
#   purge-competition.sh export <competition_id>     copy only: every csdm row of it, as CSV, into a .tar.gz
#   purge-competition.sh purge  <competition_id>     copy, then delete (purge-competition.sql)
#   purge-competition.sh imports <competition_id>    copy, then remove only its document imports and return a
#                                                    tournament of the app to its baseline (purge-imports.sql)
#
# Target as for release.sh: CSDM_CONTAINER or CSDM_DB_URL. For purge also
# CSDM_CONFIRM=<the container name or the DB host> and CSDM_PURGE=<competition_id>,
# both typed, not defaulted. A tournament added from the import page is removed
# entirely; for one of the app, set CSDM_KEEP_TOURNAMENT=1 to keep it at revision 0.
# The source PDFs stay in the bucket csdm-sources under <competition_id>/:
# delete that folder in the Supabase dashboard (Storage).
set -euo pipefail
cd "$(dirname "$0")/../../.."
cmd="${1:-}"; comp="${2:-}"
[ -n "$comp" ] && [[ "$comp" =~ ^[a-z0-9][a-z0-9-]{2,62}$ ]] || { echo "usage: purge-competition.sh export|purge|imports <competition_id>" >&2; exit 2; }
if [ -n "${CSDM_CONTAINER:-}" ]; then
  target="$CSDM_CONTAINER"
  psql_() { docker exec -i "$CSDM_CONTAINER" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
elif [ -n "${CSDM_DB_URL:-}" ]; then
  target="$(printf '%s' "$CSDM_DB_URL" | sed -E 's#^[^@]*@([^:/?]+).*#\1#')"
  psql_() { psql "$CSDM_DB_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }
else echo "set CSDM_CONTAINER or CSDM_DB_URL" >&2; exit 2; fi

export_copy() {
  [ "$(psql_ -At -c "select count(*) from csdm.competition_state where competition_id = '$comp'")" = 1 ] || { echo "no tournament $comp in csdm" >&2; exit 1; }
  dir="csdm-copy-$comp-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$dir"
  tables=$(psql_ -At -c "select c.table_name from information_schema.columns c join information_schema.tables x on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE' where c.table_schema = 'csdm' and c.column_name = 'competition_id' order by 1")
  for t in $tables; do
    n=$(psql_ -At -c "select count(*) from csdm.$t where competition_id = '$comp'")
    [ "$n" = 0 ] && continue
    psql_ -c "\\copy (select * from csdm.$t where competition_id = '$comp') to stdout with csv header" > "$dir/$t.csv"
    echo "$t $n" >> "$dir/counts.txt"
  done
  psql_ -c "\\copy (select a.* from csdm.alias_printed_name a join csdm.reference_alias r on r.id = a.alias_id where r.competition_id = '$comp') to stdout with csv header" > "$dir/alias_printed_name.csv" 2>/dev/null || rm -f "$dir/alias_printed_name.csv"
  tar czf "$HOME/Downloads/$dir.tar.gz" "$dir" && rm -rf "$dir"
  echo "copy saved: $HOME/Downloads/$dir.tar.gz"
}

case "$cmd" in
  export) export_copy ;;
  purge)
    [ "${CSDM_CONFIRM:-}" = "$target" ] || { echo "Refusing: set CSDM_CONFIRM=$target to purge on $target" >&2; exit 2; }
    [ "${CSDM_PURGE:-}" = "$comp" ] || { echo "Refusing: set CSDM_PURGE=$comp to purge it" >&2; exit 2; }
    export_copy
    drop=on; [ -n "${CSDM_KEEP_TOURNAMENT:-}" ] && drop=off
    psql_ -v comp="$comp" -v drop_tournament="$drop" < db/csdm/release/purge-competition.sql 2>&1 | sed -n -e 's/^NOTICE:  //p' -e '/ERROR/p'
    left=$(psql_ -At -c "select count(*) from csdm.competition_state where competition_id = '$comp'")
    echo "tournament rows left: $left (0 when removed, 1 when kept)"
    echo "Now delete the folder $comp in the Storage bucket csdm-sources (Supabase dashboard)."
    ;;
  imports)
    [ "${CSDM_CONFIRM:-}" = "$target" ] || { echo "Refusing: set CSDM_CONFIRM=$target to purge on $target" >&2; exit 2; }
    [ "${CSDM_PURGE:-}" = "$comp" ] || { echo "Refusing: set CSDM_PURGE=$comp to purge it" >&2; exit 2; }
    export_copy
    psql_ -v comp="$comp" < db/csdm/release/purge-imports.sql 2>&1 | sed -n -e 's/^NOTICE:  //p' -e '/ERROR/p'
    echo "revision now: $(psql_ -At -c "select revision_no from csdm.competition_state where competition_id = '$comp'")"
    echo "Now delete the folder $comp in the Storage bucket csdm-sources (Supabase dashboard)."
    ;;
  *) echo "usage: purge-competition.sh export|purge|imports <competition_id>" >&2; exit 2 ;;
esac
