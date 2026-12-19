'use strict';
// Node entry to the page text model.
//
// pdfjs-dist is pinned to 3.11.174 — the same version vendored in RC12 — so
// that coordinates measured in tests match what the browser produces.
// Install for development only:  npm i pdfjs-dist@3.11.174
//
// The normalization itself lives in csdm/text-model.mjs, shared with the
// browser.

import { createRequire } from 'module';
import fs from 'fs';
import { normalizePages } from '../../csdm/text-model.mjs';
const require = createRequire(import.meta.url);
const pdfjs = require('pdfjs-dist/legacy/build/pdf.js');

export async function pageItems(file) {
  const doc = await pdfjs.getDocument({
    data: new Uint8Array(fs.readFileSync(file)),
    isEvalSupported: false,
    useSystemFonts: false
  }).promise;
  return normalizePages(pdfjs, doc);
}
