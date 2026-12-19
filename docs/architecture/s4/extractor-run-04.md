# S4 — extractor run 04: the reading moves into the browser

The extractor had been written to run in the browser from the first line, but it had only ever run in Node. That claim needed testing before more code accumulated on top of it, so this run put the reading where it will live and compared the two.

## One text model, not two

The normalization of page coordinates — the viewport transform that makes rotated pages come out upright — lived in `tools/csdm/pdf-items.mjs`, a development-only tool. A browser copy of it would have drifted from the one the tests measure, and the geometry is the whole basis of the extraction. It now lives in `csdm/text-model.mjs` and both sides call it: Node through `tools/csdm/pdf-items.mjs`, the browser through `csdm/pdf-browser.mjs`.

The browser entry reads a `File` the operator chose. Nothing is fetched and nothing is uploaded. The worker is the vendored, pinned `pdf.worker.min.js`, which meant bringing `vendor/` into this branch — it had arrived only on `refactor/env-config` — with its five pinned libraries verified against the manifest. Loading pdf.js from a CDN for the sake of a preview would have undone the point of pinning it.

A document with no text layer is reported as such rather than returned as an empty extraction. "Nothing was found" and "there was nothing to find" are different answers, and a scan deserves the second one.

## The page

`csdm-preview.html`: the operator picks the competition from the reviewed list, states the date, chooses the schedule and, where the schedule carries no roster, the roster alongside it. Out comes the assignment table with names and roles, the coverage ledger, the list of points needing a person, and the import envelope. Nothing is written to the database; the page is a reading, not an import.

The envelope is offered only when both a competition and a date are stated. Refusing is better than inventing either.

## What the comparison showed

`Day-3.pdf`, declared as the team event it is, read in the browser and in Node:

| | browser | Node |
|---|---|---|
| session blocks | 6 | 6 |
| assignment cells | 25 | 25 |
| officials named | 75 | 75 |
| references unresolved | 0 | 0 |
| crew rotations | 25 | 25 |
| roster entries | 42 | 42 |
| coverage seen / read / set aside / unread | 232 / 54 / 178 / 0 | 232 / 54 / 178 / 0 |
| issues | none | none |

The envelopes were then compared rather than merely counted: with `batch_id` removed, keys sorted and numbers written to one decimal so that neither language's JSON writer could account for a difference, both sides hash to `359cb83f7cfa96a864bdf4687dc30eca09032a5671d92619be22dbfbf0e92d39`. The browser's SHA-256 of the source document equals Node's. The envelope passes the transport contract.

## A defect the comparison found

The first comparison did not match: 25 candidates on both sides, but the browser named the officials and Node marked every one of them unresolved. The cause was call order. `buildEnvelope` accepted a roster, but only used it if the caller had already run `linkAssignments`; otherwise the references fell through to "unresolved" with the roster sitting right there. The preview page linked first and was correct. `emit-envelope.mjs` links too, so the envelopes emitted for the corpus were sound. But a third caller would have silently lost every name, and nothing would have failed.

Supplying a roster is a statement that these references belong to these people, so the envelope no longer depends on the order in which the caller does things: when a roster is given and the assignments have not been linked, `buildEnvelope` links them. Without a roster the references stay references and are marked unresolved, which is honest rather than broken. Three assertions hold this: an envelope built without linking now names the same people and is otherwise byte-identical, and a roster withheld still yields unresolved officials. Disabling the fix makes the first of them fail.

This is the second time the browser-versus-Node comparison has been worth more than either run alone, the first being the rotated-page coordinates. A single execution path would have hidden both.

## A known limit, found by a bad test document

The first attempt used a PDF assembled by hand in the page, with no table structure. pdf.js merged adjacent cells printed on the same baseline — `Start Time` and `Table 1` arrived as one item, with synthetic spaces inserted — and no header row could be found. The extractor reported that rather than inventing a reading, which is the correct behaviour, but the document was the problem.

Real schedules do not behave this way: all twenty in the corpus arrive as separate cells, because they come from tables. The limit is worth recording anyway, because a schedule exported to PDF without table structure would hit it, and the symptom would be `NO_HEADER_ROW` on a document that looks perfectly ordinary to a person.

## Standing

109 assertions in the CSDM suite, 515 across staging. The corpus is unchanged at 14 of 20 documents and 128 session blocks: nothing in this run was meant to read more, only to read in the right place.
