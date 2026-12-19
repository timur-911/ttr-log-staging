# S4 — roster reading, panels and paired documents

**Date:** 19 December 2026 (Asia/Almaty).
**Code added:** `csdm/roster-extract.mjs`, harness `tools/csdm/run-pair.mjs`; `csdm/grid-extract.mjs` extended.
**Scope:** extraction and linking only. Nothing is resolved against the database, nothing is written, no envelope is emitted yet.

## What this round delivers

Assignments now name people. Where a schedule identifies officials by reference number, the roster is read from wherever it sits — beside the grid, below it, on a later page — and the numbers are replaced by names and associations, each carrying the place in the document it came from.

Where a schedule and its roster are separate documents, the pair is linked on the operator's explicit statement that the two belong together. Reference numbers are only comparable inside one competition, so rosters are never merged by guesswork; a reference that two documents describe differently is left unresolved rather than overwritten.

| Measure | Value |
|---|---:|
| Documents yielding assignments | 12 of 20 |
| Session blocks | 114 |
| Roster entries read across the corpus | 417 |
| Assignment positions linked within a single document | 794 |
| Positions still unnamed within a single document | 224 |

Of those 224, all but two belong to one schedule whose roster is a separate file. Linking that declared pair resolves 222 of 222, leaving none. A second pair, where the schedule names lettered groups rather than numbers, resolves 70 of 70.

A linked assignment reads as, for example, a session at 10:00 on table 1 in round MS R32 served by two named officials with their associations — assembled from two documents that share nothing but a numbering scheme.

## Three defects found by running real documents

**Side-by-side grids were merged.** One issuer prints two days on one page, each with its own time, table and reserve columns, both tables labelled "Table 1". Keyed by label, the left panel's match identity overwrote the right panel's. Columns now carry their own identity, a time column reappearing after a resource column opens a new panel, and each panel keeps its own session time. This was silent corruption, not a gap.

**Gender was read as a group.** Several issuers roster officials into lettered groups and print the letter in the schedule instead of numbers. The roster also prints gender as a single capital letter, so group "F" collected every female official and resolved one cell to eleven people. Position decides: the group is the rightmost single-letter column. Groups now come out as pairs, which is what they are.

**Trailing roster columns were discarded.** An entry closed at the association, so gender, status and the group letter — everything printed to the right — was dropped. Those columns are now kept with the entry, which is what made lettered groups readable at all.

## Reference gaps are not necessarily errors

Several rosters skip numbers: one runs 1, 2, 3, 10, 11, 12 and omits 4 to 9 entirely. Checked against the document, the gap is real — those references simply do not appear. The reader reports gaps without treating them as failures, and separately reports a reference used by a schedule that the roster does not define, which is a genuine problem for an operator to resolve.

## What remains

Eight documents still yield no assignments: reference rosters that are not schedules, the row-per-match family with explicit U and AU rows, and schedules whose columns are headed by player matchups rather than table numbers. Each needs its own reading shape; none is blocked by what was built here.

Nothing is emitted in the CSDM envelope format yet, no XLSX path exists, and there are no tests. The fixtures those tests require must be synthetic: the corpus carries the names of real officials and stays outside the repository.

## Addendum, same day — schedules that write names instead of numbers

One more layout now reads: a grid whose cells carry the umpires' names directly, with the roster printed beside it. Reading names as officials is decided for the document as a whole, never cell by cell, because a roster printed underneath a numeric grid would otherwise turn into assignments that were never made.

Reaching a correct reading took three corrections, and the first two each fixed one thing while breaking another — which is the clearest argument yet for fixtures and tests.

**Column width was a constant.** Columns were bounded at a fixed margin around their heading, which is fine for a two-digit number and far too narrow for a surname: the first umpire of every pair fell outside the column and was dropped. Boundaries now come from the neighbouring headings, including headings this module does not otherwise recognise, which also stops the last resource column from swallowing an adjacent roster.

**The gutter was taken from the header row.** One issuer prints the time heading on a line of its own, so the header row offered no anchor on the left and the fixed margin applied again. The gutter is now measured from where session times are actually printed in the body of the document.

**Folding stacked names was unbounded.** An umpire and an assistant printed one under the other belong to one assignment, so consecutive name rows are folded into the block above. Without a limit this swallowed the whole document — eight names in a single assignment. Folding is now confined to the one or two rows printed directly beneath the block's own row, which is what an assistant and a reserve are.

State after the addendum: 14 of 20 documents yield assignments, 123 session blocks. Session time is stated on the assignment's own row in 48 blocks, on an adjacent row in 56, and carried from an earlier block in 19.

Two documents of this family remain unread: a true row-per-match table with explicit U and AU rows, where the two teams of a tie are split across the pair of rows, and a schedule whose header spans several lines with role sub-columns. One further document reads its pairs correctly but recovers only the first session time; the later blocks are honestly marked as carried.

## Regression tests

`tests/csdm-extract.test.js` with `tests/csdm-fixtures.js`, 51 assertions, added to the staging workflow alongside the existing suites; the workflow's trigger paths now include `csdm/**`, which they did not, so a change to the extractor could previously have been pushed without the tests running.

The fixtures are synthetic page models rather than PDFs: the extractor's actual input, hand-written with invented names and coordinates that reproduce the geometry of each layout family. No PDF engine is needed, the suite runs in milliseconds, and no real official appears in the repository.

Each case exists because that structure once produced wrong output rather than missing output — a dropped half of an umpire pair, assignments invented from a roster page, two side-by-side grids merged into one, gender read as a group letter, and a whole document folded into a single cell.

The suite was checked by reintroducing one of the fixed defects: taking the first single-letter column of a roster entry instead of the rightmost. The assertion written for that defect failed and no other, and the suite passed again once the code was restored. A test that has never failed proves nothing.

One expectation in the suite was wrong on first run — a reference count taken from one row of a two-row fixture — and the tests caught the author rather than the code, which is the ordinary case and the reason to write them before extending coverage further.
