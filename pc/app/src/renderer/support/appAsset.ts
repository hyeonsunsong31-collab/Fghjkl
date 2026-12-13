// The address a page fetches one of the app's own files from. The pages are files on disk (file://)
// and fetch() cannot read file:// addresses, so the main process serves them as kyora-app://renderer/…
// (support/appProtocol.ts). From the development server (http://) a file is fetched where it is.

/** The renderer folder's file `url` (relative to the page, or file://), as an address fetch() can read. */
export function appAsset(url: string): string {
  const u = new URL(url, location.href);
  if (u.protocol !== 'file:') return u.href;
  const base = new URL('.', location.href).href; // the folder of index.html
  if (!u.href.startsWith(base)) return u.href;
  return `kyora-app://renderer/${u.href.slice(base.length)}`;
}
