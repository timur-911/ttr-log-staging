'use strict';
// Node-side text model for the CSDM extractor.
//
// Uses pdfjs-dist pinned to 3.11.174 — the same version vendored in RC12 — so
// that coordinates measured in tests match what the browser will produce.
// Install for development only:  npm i pdfjs-dist@3.11.174
//
// The viewport transform is applied to every item, which is what makes rotated
// pages come out upright. Reading transform[4]/[5] directly silently breaks on
// landscape documents, and several real umpire schedules are landscape.

import { createRequire } from 'module';
import fs from 'fs';
const require = createRequire(import.meta.url);
const pdfjs = require('pdfjs-dist/legacy/build/pdf.js');

export async function pageItems(file) {
  const doc = await pdfjs.getDocument({
    data: new Uint8Array(fs.readFileSync(file)),
    isEvalSupported: false,
    useSystemFonts: false
  }).promise;
  const pages = [];
  for (let n = 1; n <= doc.numPages; n++) {
    const page = await doc.getPage(n);
    const vp = page.getViewport({ scale: 1 });
    const content = await page.getTextContent();
    const items = [];
    for (const i of content.items) {
      if (!i.str || !i.str.trim()) continue;
      const m = pdfjs.Util.transform(vp.transform, i.transform);
      items.push({
        text: i.str.trim(),
        x: +m[4].toFixed(1),
        y: +m[5].toFixed(1),
        w: +(i.width || 0).toFixed(1),
        h: +(i.height || 0).toFixed(1)
      });
    }
    pages.push({ page: n, width: +vp.width.toFixed(1), height: +vp.height.toFixed(1), rotate: page.rotate, items });
  }
  return pages;
}
