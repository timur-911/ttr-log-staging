'use strict';
// The page text model the extractor reads.
//
// One copy, shared by Node and the browser, because the geometry is the whole
// basis of the extraction: two copies would drift and the tests would stop
// saying anything about what the application does.
//
// The viewport transform is applied to every item, which is what makes rotated
// pages come out upright. Reading transform[4]/[5] directly silently breaks on
// landscape documents, and several real umpire schedules are landscape.

export async function normalizePages(pdfjs, doc) {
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
    pages.push({
      page: n,
      width: +vp.width.toFixed(1),
      height: +vp.height.toFixed(1),
      rotate: page.rotate,
      items
    });
  }
  return pages;
}

// A document with no text layer at all. Reported rather than returned as an
// empty extraction, because "nothing found" and "nothing to find" are
// different answers and the operator needs to know which one they got.
export function hasTextLayer(pages) {
  return pages.some(p => p.items.length > 0);
}
