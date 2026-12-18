# S4 — grid extractor, first corpus run

**Date:** 19 December 2026 (Asia/Almaty).
**Code:** `csdm/grid-extract.mjs`, harness `tools/csdm/run-corpus.mjs`, text model `tools/csdm/pdf-items.mjs`.
**Corpus:** the 19 PDFs and 1 photograph described in `source-layout-catalogue.md`, held outside the repository.
**Scope:** extraction only. The module resolves no identities, writes nothing and touches no database. Numbers below are a measurement of the extractor, not an acceptance.

## Result

| Measure | Value |
|---|---:|
| Documents yielding assignments | 10 of 20 |
| Session blocks | 105 |
| Assignment cells read | ~700 |
| Items seen / read / deliberately skipped / unread | 3770 / 1418 / 378 / 1974 |
| Documents with zero unread cells | 5 |

Session time provenance across the 105 blocks: stated on the same row 43, stated on an adjacent row of the same block 46, carried from an earlier block 16. Only the last group is an inference, and it is the group an operator needs to confirm.

## What the run established

The grid family parses. Resource columns are recovered from header anchors with a tolerance that absorbs centred cells, officials are read from cells carrying one, two or three reference numbers separated by comma or plus, and match identity is attached per column from the round, tie or player-matchup text standing above the cell.

Two defects were found and fixed during the run, both of which had produced wrong output rather than missing output:

**Rotated pages.** Reading `transform[4]`/`transform[5]` directly put landscape documents into negative coordinate space and scrambled their rows. Applying the viewport transform, as the browser does, fixed every landscape document in the corpus.

**Fabricated assignments on continuation pages.** Carrying a page's columns onto the next page produced assignments out of roster text on three documents, inflating the run to 172 blocks. A page now qualifies as a continuation only when several of its rows place officials under two or more resource columns. The honest figure is 105 blocks; the earlier 172 included invented data.

A third correction concerned provenance rather than data: a time standing on its own row between the match row and the officials row was being reported as inferred. It is stated, merely on an adjacent row, and is now distinguished from a time genuinely carried across blocks.

## What remains unread, and why

The 1974 unread items are not noise; they are whole families the extractor does not yet implement.

| Family | Documents | What is needed |
|---|---:|---|
| Reference roster, no schedule | 2 | a roster adapter; these are not grids and should be routed, not parsed here |
| Row per match, explicit U / AU rows | 3 | a second extractor shape |
| Columns headed by player matchups | 3 | resource recovery from a separate header row, and splitting the matchup text |
| Match schedule without officials | 1 | a general-schedule reading; it carries no assignments by design |
| Roster pages of multi-page schedules | 3 | the roster adapter again, applied per page |

## Not yet done

Reference numbers are not resolved to people: the roster is collected as raw text but not parsed, so assignments still name integers. Nothing is emitted in the CSDM envelope format yet. No XLSX path exists. No tests have been written, and the fixtures these tests will need must be synthetic, since the corpus carries real names.
