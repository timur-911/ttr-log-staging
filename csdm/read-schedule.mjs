'use strict';
// CSDM S4 — chooses which printed form a schedule is in.
//
// Two forms are read so far: the session grid, with resources across the top
// and crews in the cells, and the row-per-official table. They are told apart
// by what each reader manages to read, not by the file's name, because the same
// referee sends both and names them alike.
//
// The grid is tried first because it is the common form. A document that yields
// nothing there is offered to the row reader. A document neither reads is
// returned as the grid reader left it — with its issues intact — rather than as
// an empty success.

import { extractDocument } from './grid-extract.mjs';
import { readRowSchedule } from './row-extract.mjs';

const cells = r => r.blocks.reduce((a, b) => a + b.assignments.length, 0);

export function readSchedule(pages, options = {}) {
  if (options.form === 'grid') return { form: 'grid', ...extractDocument(pages, options) };
  if (options.form === 'row') return { form: 'row', ...readRowSchedule(pages, options) };

  const grid = extractDocument(pages, options);
  if (cells(grid) > 0) return { form: 'grid', ...grid };

  const row = readRowSchedule(pages, options);
  if (cells(row) > 0) return { form: 'row', ...row };

  return { form: 'grid', ...grid };
}
