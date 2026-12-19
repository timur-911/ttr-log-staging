# S4 — the interchange envelope

**Date:** 19 December 2026 (Asia/Almaty).
**Code added:** `csdm/envelope.mjs`, `tools/csdm/emit-envelope.mjs`, `tools/csdm/validate-envelope.py`; `csdm/grid-extract.mjs` now keeps the location of the match identity.
**Scope:** extraction and transport only. The envelope is untrusted candidate data: it carries no actor, no approval and no database identity, and nothing was written anywhere.

## What this closes

The extractor's output is now expressed in the interchange envelope of section 4 of the specification, and checked against the transport schema and semantic rules written during the design phase. The checker is reused rather than restated, so the envelope is judged by the contract instead of by the code that produced it.

All twenty documents of the corpus produce envelopes the contract accepts, 768 candidates in total. That includes the eight documents whose layout the extractor does not yet read: their envelope is valid and states plainly that nothing was read out of what was seen. A document that cannot be parsed still has to account for itself.

## What the contract caught

Evidence must match the asserted fields exactly — every field asserted, and nothing else, must say where it was read. The extractor kept the match identity as a value but not its location, so a tie or round could be asserted without evidence. Identity locators are now carried through from the cell they were read in.

Scope is a statement by the operator, not an inference. The builder refuses to produce an envelope without a competition and without either explicit dates or an explicit declaration that the batch covers all of them. A schedule rarely states its competition in machine-readable form, and guessing it would put the batch against the wrong event.

## Shape of a candidate

One assignment cell becomes one candidate: a cell reading two reference numbers is a single statement about one duty, not two unrelated ones. Identity carries the resource, its kind, the panel and the session time together with how that time was established — stated on the row, read from an adjacent row, or carried from an earlier block. Officials are one asserted field listing each reference with the name and association the roster gave it, and marked unresolved where the roster did not define it. Match identity and lettered group are separate asserted fields, present only when the document stated them.

## Tests

`tests/csdm-extract.test.js` now carries 62 assertions. The envelope cases check that evidence keys equal the asserted fields plus identity, that every locator names a declared source document, that coverage adds up, that no actor or approval can appear, and that a missing scope is refused rather than filled in.

## Not yet done

Two layout families remain unread: the row-per-match table with explicit U and AU roles, and the schedule whose header spans several lines with role sub-columns. Roles are not modelled at all yet — the envelope says who is assigned, not whether they are the umpire or the assistant, because the grid layouts carry role only by position within a cell and that convention is not documented. The XLSX path does not exist. Nothing here resolves a candidate against the database; that is S3.

## Addendum — roles, separators, and a defect the tests caught

The owner has stated the convention the documents rely on but never print: inside a cell, the first official is the umpire and the second is the assistant umpire, and this holds for every separator in use — comma, plus, hyphen and slash. The extractor previously understood only the comma and the plus, so a duty written `8-7` or `8/7` was not recognised as an assignment at all. All four are now read, and the position is recorded as a role code that reaches the envelope.

A third entry in a cell, which several issuers use, has no stated meaning. It is read as an official and left without a role rather than assumed to be a second assistant or a reserve. That question is still open.

No document in the present corpus uses the hyphen or the slash, so those two separators are covered by the fixtures and not yet by real data. The corpus figures are unchanged by the addition, which is the evidence that nothing else was swept up by the wider pattern.

Writing the role test exposed a defect in the envelope builder. An envelope assembled without a roster — extraction alone, no linking step — emitted candidates whose list of officials was empty: the references were dropped in silence rather than carried as unresolved. The builder now distinguishes three states and refuses to let any of them collapse into nothing: officials linked to people, references the roster has not defined, and names written out in the cell itself.

The suite stands at 75 assertions, and the whole staging suite at 481.

## Addendum — the reserve and the team-tie rotation

The owner has stated what the third number in a cell means: a reserve held for that particular table, and only in team ties. Within a tie the crew of three rotates between individual matches — reserve to assistant, assistant to umpire, umpire back to reserve — so a role is not a property of the session but of the individual match.

The extractor records what the document states and no more: the crew in its stated order, roles `U`, `AU` and `RES` by position, and the rotation itself as a separate asserted field. Which role each official holds in a given individual match follows from the rotation and belongs to the application, not to a reader of documents. The existing TTR rule for a crew of two — odd matches as scheduled, even matches reversed — is the same kind of derivation and already lives there.

Two conditions are checked rather than assumed. A rotation is asserted only when the cell holds three officials **and** the document states a tie above it, since the convention applies to team ties alone; three officials without a stated tie are reported as an issue. A crew larger than three is reported too: no role convention covers it.

This carries a consequence for TTR that the application will need to enforce: a reserve is not on the playing area, so a reserve cannot be the calling official of a review. The extractor states the roles; it does not police them.

Verified on a real team-tie document: table 1 at 10:00 for the tie KAZ-PRK, read as umpire 28, assistant 4, reserve 10, each resolved to a name and association, with the rotation asserted on 19 of that document's 25 candidates.

The suite stands at 83 assertions, the whole staging suite at 489. Two expectations in the suite were wrong when first written — both mine, both caught before they reached the code.
