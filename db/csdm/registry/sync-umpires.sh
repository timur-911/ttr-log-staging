#!/usr/bin/env bash
# Copies the owner's umpire database (project Umpires, schema core) into the
# TTR Log registry (csdm.registry_person, csdm.registry_event_umpire).
# Reads core only, in a read-only session; writes only those csdm tables and
# csdm.registry_sync (and registry_event_link when LINK is given); never
# Umpires, never public. Safe to run again: people are updated in place and
# never deleted (an approved alias may name them); the event assignments are
# replaced as a whole by the current list.
#
#   UMPIRES_DB_URL=postgresql://...umpires...  CSDM_DB_URL=postgresql://...ttr-log...  bash sync-umpires.sh
# The two databases have different passwords: UMPIRES_PGPASSWORD and
# CSDM_PGPASSWORD (each falls back to PGPASSWORD).
# Optionally, say which core event a TTR competition is (kept until changed):
#   LINK=chengdu-2026=153 LINK_REASON='the same tournament'
# Rehearsal on local containers instead of URLs: SRC_CONTAINER (+ SRC_DB), DST_CONTAINER.
set -euo pipefail
if [ -n "${SRC_CONTAINER:-}" ]; then src() { docker exec -i "$SRC_CONTAINER" psql -X -q -U postgres -d "${SRC_DB:-postgres}" -v ON_ERROR_STOP=1 "$@"; }
else : "${UMPIRES_DB_URL:?set UMPIRES_DB_URL}"; src() { PGPASSWORD="${UMPIRES_PGPASSWORD:-${PGPASSWORD:-}}" psql "$UMPIRES_DB_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }; fi
if [ -n "${DST_CONTAINER:-}" ]; then dst() { docker exec -i "$DST_CONTAINER" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
else : "${CSDM_DB_URL:?set CSDM_DB_URL}"; dst() { PGPASSWORD="${CSDM_PGPASSWORD:-${PGPASSWORD:-}}" psql "$CSDM_DB_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }; fi
work="$(mktemp -d)"
cleanup() { rm -f "$work/persons.csv" "$work/event-umpires.csv"; rmdir "$work"; }
trap cleanup EXIT

# Both ends are what they should be before anything is read or written.
test "$(src -At -c "select to_regclass('core.officials') is not null and to_regclass('core.assignments') is not null")" = t \
  || { echo "Refusing: the source has no core.officials / core.assignments" >&2; exit 2; }
test "$(dst -At -c "select to_regclass('csdm.registry_person') is not null")" = t \
  || { echo "Refusing: the target has no csdm registry (apply 12-people.sql first)" >&2; exit 2; }
case "${LINK:-}" in ''|*=[0-9]*) ;; *) echo "LINK must look like competition=event_id" >&2; exit 2;; esac
if [ -n "${LINK:-}" ] && [ -z "${LINK_REASON:-}" ]; then echo "LINK needs LINK_REASON" >&2; exit 2; fi
case "${LINK:-}${LINK_REASON:-}" in *'$l$'*) echo "LINK and LINK_REASON may not contain \$l\$" >&2; exit 2;; esac

# Read: read-only sessions, two CSV files on this computer.
src -c "SET default_transaction_read_only = on" \
 -c "\copy (SELECT o.id, o.family_name, nullif(btrim(o.first_name),''), a.ittf_code, o.ittf_ump_id::text FROM core.officials o LEFT JOIN core.official_associations oa ON oa.official_id = o.id AND oa.date_to IS NULL LEFT JOIN core.associations a ON a.id = oa.assc_id WHERE btrim(coalesce(o.family_name,'')) <> '' ORDER BY o.id) TO STDOUT WITH (FORMAT csv)" \
 > "$work/persons.csv"
src -c "SET default_transaction_read_only = on" \
 -c "\copy (SELECT DISTINCT event_id, official_id, coalesce(role_code,'') FROM core.assignments WHERE official_id IS NOT NULL AND status = 'assigned' ORDER BY 1,2,3) TO STDOUT WITH (FORMAT csv)" \
 > "$work/event-umpires.csv"
echo "read $(wc -l < "$work/persons.csv" | tr -d ' ') umpires and $(wc -l < "$work/event-umpires.csv" | tr -d ' ') event assignments"
test -s "$work/persons.csv" || { echo "Refusing: the source returned no umpires" >&2; exit 1; }

# Write: one transaction. The rows go through stdin, so this works the same
# against a URL and a container.
link_comp="${LINK:-}"; link_comp="${link_comp%%=*}"; link_event="${LINK:-0}"; link_event="${link_event#*=}"
case "$link_event" in *[!0-9]*) echo "LINK must look like competition=event_id" >&2; exit 2;; esac
{
cat <<'SQL'
BEGIN;
SET LOCAL search_path = pg_catalog, public;
CREATE TEMP TABLE sp(umpire_id int, family_name text, first_name text, association_code text, ittf_ump_id text) ON COMMIT DROP;
CREATE TEMP TABLE se(event_id int, umpire_id int, role_code text) ON COMMIT DROP;
COPY sp FROM STDIN WITH (FORMAT csv);
SQL
cat "$work/persons.csv"; printf '\\.\n'
echo "COPY se FROM STDIN WITH (FORMAT csv);"
cat "$work/event-umpires.csv"; printf '\\.\n'
cat <<'SQL'
INSERT INTO csdm.registry_person(umpire_id, family_name, first_name, association_code, ittf_ump_id, synced_at)
SELECT umpire_id, btrim(family_name), first_name, association_code, ittf_ump_id, now() FROM sp
ON CONFLICT (umpire_id) DO UPDATE SET family_name = EXCLUDED.family_name, first_name = EXCLUDED.first_name,
  association_code = EXCLUDED.association_code, ittf_ump_id = EXCLUDED.ittf_ump_id, synced_at = EXCLUDED.synced_at;
DELETE FROM csdm.registry_event_umpire WHERE true;
INSERT INTO csdm.registry_event_umpire(event_id, umpire_id, role_code)
SELECT DISTINCT e.event_id, e.umpire_id, e.role_code FROM se e JOIN csdm.registry_person r ON r.umpire_id = e.umpire_id;
SQL
if [ -n "${LINK:-}" ]; then
  printf 'INSERT INTO csdm.registry_event_link(competition_id, event_id, reason) VALUES ($l$%s$l$, %s, $l$%s$l$)\n ON CONFLICT (competition_id) DO UPDATE SET event_id = EXCLUDED.event_id, reason = EXCLUDED.reason, linked_at = now();\n' \
    "$link_comp" "$link_event" "$LINK_REASON"
fi
cat <<'SQL'
INSERT INTO csdm.registry_sync(persons, event_umpires, source)
SELECT (SELECT count(*) FROM sp), (SELECT count(*) FROM csdm.registry_event_umpire), 'Umpires core';
COMMIT;
SELECT format('SYNC PASS: %s umpires in the registry, %s event assignments, competitions linked: %s',
  (SELECT count(*) FROM csdm.registry_person), (SELECT count(*) FROM csdm.registry_event_umpire),
  coalesce((SELECT string_agg(l.competition_id || ' = event ' || l.event_id || ' (' ||
     (SELECT count(*) FROM csdm.registry_event_umpire u WHERE u.event_id = l.event_id) || ' assigned)', ', ') FROM csdm.registry_event_link l), 'none'));
SQL
} | dst -At
