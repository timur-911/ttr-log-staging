'use strict';
// Browser entry to the page text model.
//
// Expects the vendored, pinned pdf.js to have been loaded by the page, which
// puts pdfjsLib on the window. Nothing here reaches the network: the worker is
// the vendored file and the document is a local File the operator chose.

import { normalizePages, hasTextLayer } from './text-model.mjs';

export function pdfjsOrThrow() {
  const lib = globalThis.pdfjsLib;
  if (!lib || !lib.getDocument) {
    throw new Error('pdf.js is not loaded on this page');
  }
  return lib;
}

export function configureWorker(workerSrc) {
  pdfjsOrThrow().GlobalWorkerOptions.workerSrc = workerSrc;
}

// A File or Blob from an <input type="file">, never a URL: the schedule stays
// on the operator's machine.
export async function pageItemsFromFile(file) {
  const pdfjs = pdfjsOrThrow();
  const bytes = new Uint8Array(await file.arrayBuffer());
  const doc = await pdfjs.getDocument({
    data: bytes,
    isEvalSupported: false,
    useSystemFonts: false
  }).promise;
  const pages = await normalizePages(pdfjs, doc);
  if (!hasTextLayer(pages)) {
    const err = new Error('this PDF carries no text layer — it looks like a scan or a photograph');
    err.code = 'NO_TEXT_LAYER';
    throw err;
  }
  return pages;
}

export async function sha256Hex(file) {
  const digest = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
  return Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2, '0')).join('');
}
