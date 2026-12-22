'use strict';
// Writes a real PDF (text layer, Helvetica) from a synthetic page model in
// tests/csdm-fixtures.js, so the workbench can be tested in a real browser on
// a file the readers have to read. No real document or name is involved.
//
//   node tools/csdm/fixture-pdf.mjs <fixture name> <out.pdf>

import { createRequire } from 'node:module';
import fs from 'node:fs';
const require = createRequire(import.meta.url);
const F = require('../../tests/csdm-fixtures.js');

export function pdfFromPages(pages) {
  const objs = [];
  const add = s => { objs.push(s); return objs.length; };
  const font = add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>');
  const pagesId = objs.length + 1 + pages.length * 2;
  const kids = [];
  for (const p of pages) {
    const lit = t => t.replace(/[\\()]/g, c => '\\' + c);
    // The model's y is the baseline measured from the top; PDF measures from the bottom.
    const ops = p.items.map(i => `BT /F1 ${Math.max(6, Math.round(i.h || 8))} Tf ${i.x} ${(p.height - i.y).toFixed(1)} Td (${lit(i.text)}) Tj ET`).join('\n');
    const content = add(`<< /Length ${Buffer.byteLength(ops, 'latin1')} >>\nstream\n${ops}\nendstream`);
    kids.push(add(`<< /Type /Page /Parent ${pagesId} 0 R /MediaBox [0 0 ${p.width} ${p.height}] /Resources << /Font << /F1 ${font} 0 R >> >> /Contents ${content} 0 R >>`));
  }
  add(`<< /Type /Pages /Kids [${kids.map(k => `${k} 0 R`).join(' ')}] /Count ${kids.length} >>`);
  const catalog = add(`<< /Type /Catalog /Pages ${pagesId} 0 R >>`);
  let out = '%PDF-1.4\n%\xe2\xe3\xcf\xd3\n';
  const offsets = [];
  objs.forEach((o, k) => { offsets.push(Buffer.byteLength(out, 'latin1')); out += `${k + 1} 0 obj\n${o}\nendobj\n`; });
  const xref = Buffer.byteLength(out, 'latin1');
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n${offsets.map(o => String(o).padStart(10, '0') + ' 00000 n \n').join('')}`;
  out += `trailer\n<< /Size ${objs.length + 1} /Root ${catalog} 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [name, out] = process.argv.slice(2);
  if (!F[name] || !out) { console.error('usage: fixture-pdf.mjs <fixture name> <out.pdf>'); process.exit(2); }
  fs.writeFileSync(out, pdfFromPages(F[name]));
}
