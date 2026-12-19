'use strict';
// A reviewed list of competitions the operator chooses from, kept in the
// project rather than fetched.
//
// No official machine-readable ITTF or WTT calendar exists: the calendar is
// published as web pages, and the only API on offer is a commercial scraper.
// A run-time dependency on either would put an unpinned external service on the
// path of an import, which is the opposite of how RC12 ships its dependencies.
// So the list is curated once per season from the published calendar, carries
// the date it was checked, and is reviewed like any other change.
//
// What the choice supplies: a stable external key, the competition's name and
// dates for declaring scope, and the event type — which decides whether a crew
// of three in a cell is a rotating table reserve or a reserve shift.

export function loadCompetitions(json) {
  const list = (json && json.competitions) || [];
  const byKey = new Map(list.map(c => [c.key, c]));
  return {
    checked: json ? json.checked : null,
    source: json ? json.source : null,
    all: list,
    get: key => byKey.get(key) || null,
    find: text => {
      const needle = String(text || '').toLowerCase();
      return list.filter(c =>
        c.key.toLowerCase().includes(needle) ||
        c.name.toLowerCase().includes(needle) ||
        (c.city || '').toLowerCase().includes(needle));
    }
  };
}

// TEAM means a crew of three rotates; INDIVIDUAL means a third official in a
// cell is unexpected and is reported rather than given a role. Anything else,
// including a competition absent from the list, leaves the question open and
// the extractor falls back to what the document itself prints above the cell.
export function isTeamEvent(profile) {
  if (!profile || !profile.event_type) return null;
  const t = String(profile.event_type).toUpperCase();
  if (t === 'TEAM') return true;
  if (t === 'INDIVIDUAL') return false;
  return null;
}
