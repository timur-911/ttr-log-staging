# S4 — extractor run 06: tables headed by the bare number, matches printed above

The last unread family, three documents, is a session grid with four differences from the one the reader already knew:

* the playing tables are headed by the bare number — `1`, `2`, `3` — with the word "Table" nowhere on the page;
* two duty headings are printed as two words each, `FoP` `Rev.` and `Racket` `Control`, because the writer broke the text run;
* the crews sit on the row *below* the time, while the duty columns' officials sit on the time row itself;
* above each session the document prints the matches, one per table, as a run of words — `CHANG Yu-An TPE vs WONG Chun Ting HKG`.

That last one is what the owner hoped for: at these events the match schedule is printed inside the umpire schedule, so the pairing needs no second file.

This meant changing the reader the other fourteen documents depend on, so every step was measured against them.

## Reading the header

A bare number is also the commonest thing in the body of these documents, so it is read as a column heading only where three things hold at once: the word "Table" appears nowhere in the row, a time heading stands to the left of the numbers, and the numbers ascend. Any one of them alone is data. A single numbered column counts where the row also names a duty column — one corpus document is a single-table final.

Headings that all but touch are one heading. A real gap between columns is an order of magnitude wider than the space between two words, so `FoP` and `Rev.` fold together and `CA`, seventeen points further along, does not.

## What "Rev." is not read as

`Rev.` abbreviates both **review** and **reserve**, and here the two are opposites: a reserve is off the playing area and cannot be the calling official of a review. One document heads a single-official column `FoP Rev.` and another `CA.Rev.`, which fits either reading.

Guessing would put the wrong people on the duty this whole application exists for, so the column is carried with its printed heading, no claimed meaning, and an issue — `DUTY_COLUMN_NOT_CLASSIFIED` — naming the heading for a referee to settle. The officials in it are still read and still carried; what is withheld is only the claim about what they were doing.

## Reading the match printed above the session

The match overflows the column it is centred on at both ends. Matched against the column edges, the first and last word fall outside and the match came out beheaded — `Yu - An TPE vs WONG Chun Ting HKG`. Matched against the nearest column centre instead, the overflow at the far end reaches past the midpoint and attaches to the neighbour, which cost the last association.

What works is the structure of the printing itself: the words of one cell run together, and the gap to the next cell is several times a word space. A row that names matches is cut at its wide gaps, and each piece is a cell. The same cut recovers a match printed as a single item, which is how the other two documents of this family print it.

Such a row is read as identity only: it names what the session below plays and carries no officials. Each piece is classified on its own, so a round or a team tie printed on that row is still read as what it is.

## A defect this family exposed

These documents print the roster below the grid in two columns, and the second column's reference numbers fall inside the range of a playing table. Read on past the roster's heading, a list of officials becomes a list of assignments: twelve duties on table 3, every one of them invented, all at the last session's time.

The grid now ends where the roster begins — no schedule resumes below its own roster — detected by a row that names two or more roster headings and carries neither officials nor a time. This is the third time a roster next to or below a grid has produced phantom assignments, after the continuation-page case and the stacked-names case; it is the failure this layer is most prone to, because a reference number and a crew are written identically.

## Standing

| | before | after |
|---|---|---|
| documents yielding assignments | 14 / 20 | 17 / 20 |
| assignment cells | 817 | 909 |
| documents whose reading changed | — | 3, all of them intended |
| coverage ledgers balancing | all | all |

153 assertions in the CSDM suite, 559 across staging. All 20 documents emit envelopes the contract accepts. Disabling either new guard — the roster boundary or the cut at wide gaps — makes a named assertion fail.

The fixture for this family carries invented players and officials and the real geometry: the overflowing match runs, the two-word headings, the crews a row below the time, and a roster underneath whose numbers sit inside a resource column.

## What is left

Three documents still yield nothing, and all three are rosters rather than schedules — two group lists and one duty roster. They are not unread so much as not schedules; whether they should emit roster entries instead of assignments is a question for S3, since the envelope's entity kinds do not include officials.
