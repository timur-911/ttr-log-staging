# S4 — Source layout catalogue v0.1 (umpire schedules)

**Date:** 18 December 2026 (Asia/Almaty).
**Purpose:** input to the adapter registry described in section 3 of the CSDM & Import Specification v1.0. This catalogue records what real umpire schedules actually look like, so adapters are built against observed structure rather than assumption. The specification notes that no new schedule had been parsed and no PDF corpus annotated when it was written; this closes part of that gap.
**Corpus:** 19 PDF documents and 1 photograph supplied by the owner, drawn from at least six distinct tournaments and issuing bodies, spanning 2024–2026. All 19 PDFs carry a usable text layer, so deterministic extraction applies and OCR is needed only for the photograph.
**Status:** observation only. No adapter was written, nothing was parsed into candidates, and no database was touched.

## 1. The dominant shape

Most documents are a grid: rows are sessions identified by start time, columns are tables, and each cell carries **reference numbers of officials rather than their names**. The numbers resolve through a roster that may sit beside the grid on the same page, on a later page of the same file, or in an entirely separate document.

This reframes the pairing problem. The owner expected the pairing to be "match schedule plus umpire schedule"; in this corpus the pairing that actually blocks resolution is "assignment grid plus numbered roster". A grid without its roster yields assignments to anonymous integers.

Match identity, where present, sits above the cell in one of three forms: a tie between associations (`AAA-BBB`), an event and round code (`WD R32`), or the full names of both players with their associations. Twelve of the nineteen documents carry some match identity, which supports the owner's observation that at top-level events the match schedule is folded into the umpire schedule rather than issued separately.

## 2. Families

| Family | Shape | Documents | Match identity |
|---|---|---|---|
| A. Assignment grid | session × table, cells hold official numbers, roster alongside | 5 | none — assignments only |
| B. Combined grid | same grid, with match identity above each cell | 7 | tie, round code, or player names |
| C. Row per match | one row per official with explicit U / AU role and full name | 3 | table, time, round, sometimes teams |
| D. Reference list | numbered roster of officials, no schedule | 4 | not applicable |
| E. Photograph | no text layer | 1 | unknown until OCR |

## 3. Parameters that vary within a family

An adapter per tournament is the wrong unit. The differences across families A and B reduce to a small set of profile parameters:

- **Cell separator between officials:** comma (`12,25`), plus with spaces (`17 + 21`), or comma with three entries (`28,4,10`) where a third official is present.
- **Table count and labelling:** one to ten columns, labelled `T1…Tn` or `Table 1…Table n`, sometimes grouped under hall headers that span several columns.
- **Non-table columns:** reserve (`RES`, `Re.`, `Reserve 1`), call area (`CA`, `Call Area`), and an unlabelled trailing column. These are duty blocks, not tables, and must not be read as resources.
- **Session identification:** explicit start and end times, a single start time, or relative wording (`starting at`, `followed by`, `Followed`) where the time of a row depends on the row above it.
- **Match identity format:** association tie, event plus round, or full player names; absent entirely in family A.
- **Roster location:** right of the grid, on a later page, or in a separate document.
- **Roster columns:** number and name and association at minimum; some add gender, a status code, or a group assignment that itself contains paired numbers.

## 4. Documents and measured fingerprints

Counts below come from regular-expression fingerprints over extracted text, not from parsed structure. They indicate shape and order of magnitude; they are not an extraction result and must not be quoted as coverage.

| Document | Table columns | Cells, comma | Cells, plus | Ties | Round codes | Roster lines |
|---|---:|---:|---:|---:|---:|---:|
| Combined grid, Japanese issuer, day 5 | 9 | 45 | 0 | 35 | 34 | 20 |
| Combined grid, Japanese issuer, day 7 | 4 | 40 | 0 | 33 | 32 | 20 |
| Combined grid, Japanese issuer, days 8–9 | 1 | 24 | 0 | 10 | 12 | 19 |
| Combined grid, Asian Teams, day 3 | 6 | 25 | 0 | 23 | 0 | 42 |
| Combined grid, Asian Championships, day 6 | 10 | 0 | 103 | 0 | 54 | 0 |
| Combined grid, player names, day 4 morning | — | 28 | 0 | 0 | 0 | 12 |
| Combined grid, player names, day 5 morning | — | 12 | 0 | 0 | 0 | 16 |
| Combined grid, player names, day 5 evening | — | 20 | 0 | 0 | 0 | 16 |
| Assignment grid, main draw day 1 | 5 | 26 | 0 | 0 | 0 | 0 |
| Assignment grid, main draw day 4 | 1 | 4 | 0 | 0 | 0 | 0 |
| Assignment grid, youth contender | 10 | 0 | 0 | 0 | 0 | 28 |
| Assignment grid, contender qualifying day 1 | 4 | 0 | 0 | 0 | 0 | 5 |
| Assignment grid, contender main draw day 1 | 4 | 0 | 0 | 0 | 0 | 6 |
| Row per match, finals | — | 0 | 0 | 0 | 0 | 6 |
| Row per match, Asian Championships day 7 | 1 | 0 | 0 | 0 | 4 | 0 |
| Row per match, contender final day | 1 | 0 | 0 | 0 | 0 | 7 |
| Reference list with groups | 8 | 20 | 0 | 1 | 0 | 20 |
| Reference roster, day 1 | — | 0 | 0 | 0 | 0 | 39 |
| Reference roster, day 6 | — | 0 | 0 | 0 | 0 | 40 |
| Match schedule, day 1 | 10 | 0 | 0 | 0 | 0 | 0 |

The table-column figure is a count of distinct table labels found anywhere in the text, so documents whose columns are headed by player names rather than table numbers show no value.

## 5. Cases that will need explicit handling

**Relative session times.** Several documents give one absolute start and then `followed by` for each subsequent row. A row's time is therefore not self-contained, and a dropped or reordered row silently shifts every time after it. The extractor must carry the running time forward and record it as derived rather than asserted.

**Three officials in one cell.** At least one issuer records three numbers where others record two. Role assignment within a cell is positional and undocumented; it cannot be inferred from the grid alone and needs a profile rule or an operator decision.

**Hall grouping.** Column headers spanning several tables under a hall name mean the table number alone is not unique within the document.

**Player-name columns.** Where the column header is a full matchup rather than a table number, the resource must be recovered from a separate header row, and the matchup text itself has to be split into two players with associations.

**Reserve and call-area columns.** These carry official numbers in the same visual shape as table columns but are duty blocks rather than match assignments. Treating them as tables would fabricate assignments to matches that do not exist.

**Roster in a separate file.** Resolution of numbers to people fails closed when the roster is absent. The adapter must emit the assignment candidates with unresolved identity and record them in the coverage ledger, never discard them and never guess.

## 6. Gaps in the corpus

No spreadsheet was supplied. The owner has since scoped the input formats: PDF is the normal delivery; XLSX matters only as a contingency, when a referee forwards the source file of the same schedule to the TTR Match Official; CSV is not expected in the foreseeable future and is out of scope for v1.

That scoping makes the spreadsheet path cheaper rather than more expensive. An XLSX of this kind is the same document before it was printed to PDF: the same layout and the same profile parameters, but with the grid already given as cells, so no column reconstruction from text coordinates is required and evidence resolves to a sheet and range, which the envelope already supports. CSV is a poor fit for this shape in any case, since merged headers, hall spans and the match row above the officials row do not survive flattening.

No standalone match schedule from an ITTF or WTT site is present except the two day-level documents in the grouped subfolder, so the independent pairing path cannot yet be tested end to end. One photograph is present and remains outside deterministic extraction; under the specification's staging rule it belongs to the later assisted-extraction phase and requires its own privacy and security review.

## 7. Handling of the corpus itself

These documents carry the names and associations of real officials. They are held locally for development and are not committed to the public staging repository. Fixtures derived from them must preserve layout while replacing personal data with synthetic values, consistent with the specification's requirement not to expose personal data to public viewers.
