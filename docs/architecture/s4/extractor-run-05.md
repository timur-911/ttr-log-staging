# S4 — extractor run 05: the row-per-official schedule

The corpus holds two printed forms. The session grid puts resources across the top and crews in the cells; this run reads the other one, where each row is one official and the columns are fields:

```
Time | Table | ID | U/AU | Umpire | Ass. | Match
```

Three differences decide the design. The role is printed, so it is read rather than inferred from the order in a cell. The reference number and the name are both printed, so the document names people without a roster. And the time and table appear once per match, on the first of its rows, with the rows that follow belonging to the same duty.

The output is the same assignment shape the grid reader emits, so the envelope builder, the coverage ledger and the preview page all work unchanged. That was the point of fixing that shape early.

## Choosing the form

`csdm/read-schedule.mjs` tries the grid first, because it is the common form, and offers a document that yields nothing there to the row reader. The forms are told apart by what each reader manages to read, not by the file's name: the same referee sends both and names them alike. A document neither reads is returned as the grid reader left it, with its issues intact, rather than as an empty success.

On the corpus: 14 of 20 documents yielded assignments before, 15 now, and every one of the 14 reads exactly as it did. The grid reader's own figures are unchanged — 128 session blocks, coverage 3770 seen / 1511 read / 338 set aside / 1921 unread.

## What the new document gives

`Umpires-Final-27.pdf`, a finals schedule, reads completely: six duties, twelve officials by name, association, reference and printed role, the match for each, and a coverage ledger that balances exactly — 108 items seen, 72 read, 36 set aside, none unread. The three printed blank rows, which the document fills with placeholder glyphs rather than leaving out, are recognised as blanks and set aside.

## Two things the document says that a person should see

The reader reports, rather than resolves, a contradiction in the document itself: one table carries two crews at the same time. Only the referee knows which line is the typing error, so the duty is emitted and the clash is named (`RESOURCE_DOUBLE_BOOKED`), once per clash rather than once per crew.

A match between two players of one association reads as that association twice. Collapsing `JPN-JPN` to `JPN` loses half the statement, so it is not collapsed. A value repeated on every row that is *not* an association is treated as the match's own label instead, since that is what a repeated non-association value means.

## A defect found while emitting

The first envelope for this document named the assistant "AU OTEN Zholaman". The cause was not in the new reader: the emitter reads a roster from the document it is given, and a row-per-official page read *as a roster* yields the role glued to the name, because the roster reader opens an entry on a bare number and closes it on an association — which is exactly the shape of these rows. `linkAssignments` then overwrote the names the rows had already stated.

What a document states about itself is not improved by guessing, so `linkAssignments` now leaves alone any official the document named itself, and counts those separately as stated rather than resolved. This also removes a latent hazard in the grid form, where a second linking pass could have overwritten good names with worse ones.

## Standing

135 assertions in the CSDM suite, 541 across staging. All 20 documents still emit envelopes the contract accepts. The fixture for this family carries invented names and the same geometry as the real document, including its printed blanks and its double booking.

## Next

Three documents remain unread, and they are one family: a session grid whose resource columns are headed by bare numbers rather than the word "Table", whose officials sit on the row *below* the time, and which prints the match schedule above each session as pairs of players — `CHANG Yu-An TPE vs WONG Chun Ting HKG`. It also has a `Rev.` column, which is the review official. Reading it means changing the grid reader rather than adding a new one, so the 14 working documents are the thing to watch.
