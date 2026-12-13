// Attached PDFs (AttachmentReader's PDFKit side on the iPad): the text of each page, and pages drawn as
// pictures for a scan that has no text layer. pdf.js runs here, in the camera page; its worker comes
// from the app's own files as a blob (a worker must be same-origin with the page).
import * as pdfjs from 'pdfjs-dist';
import workerURL from 'pdfjs-dist/build/pdf.worker.min.mjs?url';
import { appAsset } from '../support/appAsset';

let worker: Promise<void> | null = null;

function ensureWorker(): Promise<void> {
  worker ??= (async () => {
    const code = await (await fetch(appAsset(workerURL))).text();
    const blob = URL.createObjectURL(new Blob([code], { type: 'text/javascript' }));
    pdfjs.GlobalWorkerOptions.workerPort = new Worker(blob, { type: 'module' });
  })();
  return worker;
}

async function open(bytes: Uint8Array) {
  await ensureWorker();
  return pdfjs.getDocument({ data: bytes, useSystemFonts: true }).promise;
}

/** The page count and the text of the first `maxPages` pages, line by line. */
export async function pdfText(bytes: Uint8Array, maxPages: number): Promise<{ pageCount: number; pages: (string | null)[] }> {
  const doc = await open(bytes);
  try {
    const pages: (string | null)[] = [];
    for (let n = 1; n <= Math.min(doc.numPages, maxPages); n++) {
      try {
        const page = await doc.getPage(n);
        const content = await page.getTextContent();
        let text = '';
        for (const item of content.items) {
          if (!('str' in item)) continue;
          text += item.str + (item.hasEOL ? '\n' : '');
        }
        pages.push(text.replace(/[ \t]+\n/g, '\n').trim());
      } catch {
        pages.push(null);
      }
    }
    return { pageCount: doc.numPages, pages };
  } finally {
    void doc.destroy();
  }
}

/** The first `count` pages drawn about 1600 px wide, as PNG data URLs (a scan, for the text reader). */
export async function pdfRender(bytes: Uint8Array, count: number): Promise<string[]> {
  const doc = await open(bytes);
  try {
    const out: string[] = [];
    for (let n = 1; n <= Math.min(doc.numPages, count); n++) {
      const page = await doc.getPage(n);
      const base = page.getViewport({ scale: 1 });
      const viewport = page.getViewport({ scale: Math.min(4, 1600 / base.width) });
      const canvas = new OffscreenCanvas(Math.round(viewport.width), Math.round(viewport.height));
      const g = canvas.getContext('2d')!;
      g.fillStyle = '#fff';
      g.fillRect(0, 0, canvas.width, canvas.height);
      await page.render({ canvas: canvas as unknown as HTMLCanvasElement, canvasContext: g as unknown as CanvasRenderingContext2D, viewport }).promise;
      const blob = await canvas.convertToBlob({ type: 'image/png' });
      out.push(await new Promise<string>((resolve, reject) => {
        const fr = new FileReader();
        fr.onload = () => resolve(String(fr.result));
        fr.onerror = () => reject(fr.error);
        fr.readAsDataURL(blob);
      }));
    }
    return out;
  } finally {
    void doc.destroy();
  }
}
