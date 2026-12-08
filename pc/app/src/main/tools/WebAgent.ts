// Kyora's own web browser with full agentic control: navigate, search, read page text, click,
// fill forms, scroll and save downloads as artefacts (Tools/WebAgent.swift). The WKWebView becomes
// an Electron WebContentsView: shown in the browser panel when it is open, working unseen when not.
import { WebContentsView, session, type WebContents } from 'electron';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths, ensure } from '../paths';
import type { RecordKeeper } from '../memory/RecordKeeper';
import { Log } from '../support/log';

export interface SearchResult { title: string; url: string; snippet: string }

/** A desktop Chrome user agent matching this Electron's Chromium (sites reject "Electron"). */
export function chromeUserAgent(): string {
  const major = (process.versions.chrome ?? '156').split('.')[0];
  return `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${major}.0.0.0 Safari/537.36`;
}

export class WebAgent extends EventEmitter {
  currentURL = '';
  title = '';
  isLoading = false;
  progress = 0;
  private view?: WebContentsView;
  private loadWaiters: (() => void)[] = [];

  constructor(private readonly records: RecordKeeper) { super(); }

  /** The browser view (created on first use). */
  get webView(): WebContentsView { return this.ensure(); }
  get webContents(): WebContents { return this.ensure().webContents; }

  private ensure(): WebContentsView {
    if (this.view) return this.view;
    const ses = session.fromPartition('persist:kyora-browser');
    const view = new WebContentsView({ webPreferences: { session: ses, sandbox: true, contextIsolation: true, backgroundThrottling: false } });
    const wc = view.webContents;
    wc.setUserAgent(chromeUserAgent());
    // New windows open in the same browser, as in a single-view in-app browser.
    wc.setWindowOpenHandler(({ url }) => { void this.load(url); return { action: 'deny' }; });
    wc.on('did-start-loading', () => { this.isLoading = true; this.progress = 0.1; this.emit('changed'); });
    wc.on('did-stop-loading', () => this.finishLoad());
    wc.on('did-fail-load', () => this.finishLoad());
    wc.on('page-title-updated', (_e, title) => { this.title = title; this.emit('changed'); });
    wc.on('did-navigate', (_e, url) => { this.currentURL = url; this.emit('changed'); });
    wc.on('did-navigate-in-page', (_e, url) => { this.currentURL = url; this.emit('changed'); });
    ses.on('will-download', (_e, item) => {
      const dir = ensure(path.join(JarvisPaths.artifacts, 'Downloads'));
      const file = path.join(dir, item.getFilename());
      try { fs.rmSync(file, { force: true }); } catch { /* replaced */ }
      item.setSavePath(file);
      item.once('done', (_ev, state) => {
        if (state === 'completed') this.records.registerArtifact(file, null, 'Web download');
        Log.tools.info(`Download ${state}: ${path.basename(file)}`);
      });
    });
    this.view = view;
    return view;
  }

  private finishLoad() {
    const wc = this.view?.webContents;
    this.isLoading = false;
    this.progress = 1;
    if (wc) { this.currentURL = wc.getURL(); this.title = wc.getTitle(); }
    this.emit('changed');
    const waiters = this.loadWaiters;
    this.loadWaiters = [];
    for (const w of waiters) w();
  }

  // MARK: Navigation

  async load(url: string): Promise<void> {
    const wc = this.webContents;
    this.isLoading = true;
    await new Promise<void>((resolve) => {
      const timer = setTimeout(() => { this.loadWaiters = this.loadWaiters.filter((w) => w !== done); this.finishLoad(); resolve(); }, 15_000);
      const done = () => { clearTimeout(timer); resolve(); };
      this.loadWaiters.push(done);
      wc.loadURL(url).catch(() => { /* did-fail-load finishes it */ });
    });
  }

  goBack() { const h = this.webContents.navigationHistory; if (h.canGoBack()) h.goBack(); }
  goForward() { const h = this.webContents.navigationHistory; if (h.canGoForward()) h.goForward(); }
  reload() { this.webContents.reload(); }

  // MARK: Agent actions

  async evaluate(script: string): Promise<unknown> {
    try { return await this.webContents.executeJavaScript(script, true); } catch { return null; }
  }

  /** Search the web (DuckDuckGo HTML endpoint: no account or API key) and parse the results. */
  async search(query: string): Promise<SearchResult[]> {
    await this.load(`https://html.duckduckgo.com/html/?q=${encodeURIComponent(query)}`);
    const js = `(function(){
      var out=[]; var items=document.querySelectorAll('.result');
      for (var i=0;i<items.length && out.length<6;i++){
        var a=items[i].querySelector('.result__a'); var s=items[i].querySelector('.result__snippet');
        if(!a) continue;
        var href=a.getAttribute('href')||'';
        var m=href.match(/uddg=([^&]+)/); if(m){ href=decodeURIComponent(m[1]); }
        out.push([a.innerText, href, s? s.innerText : '']);
      }
      return JSON.stringify(out);
    })()`;
    const json = await this.evaluate(js);
    if (typeof json !== 'string') return [];
    try {
      const rows = JSON.parse(json) as string[][];
      return rows.filter((r) => r.length === 3).map((r) => ({ title: r[0], url: r[1], snippet: r[2] }));
    } catch { return []; }
  }

  /** Readable text of the current (or given) page, trimmed for the language model. */
  async readPage(urlString?: string, limit = 3000): Promise<string> {
    if (urlString && urlString !== 'current') await this.load(urlString.startsWith('http') ? urlString : 'https://' + urlString);
    const js = `(function(){
      var main=document.querySelector('article')||document.querySelector('main')||document.body;
      var t=(main?main.innerText:'')||''; return t.replace(/\\n{3,}/g,'\\n\\n');
    })()`;
    const text = (await this.evaluate(js)) as string | null ?? '';
    const header = this.title ? `${this.title}\n` : '';
    return [...(header + text)].slice(0, limit).join('');
  }

  /** Click the first link/button whose visible text contains `text`. */
  async click(text: string): Promise<boolean> {
    const safe = JSON.stringify(text.toLowerCase());
    const js = `(function(){
      var els=document.querySelectorAll('a,button,input[type=submit],[role=button]');
      for (var i=0;i<els.length;i++){ var t=(els[i].innerText||els[i].value||'').toLowerCase();
        if(t.indexOf(${safe})>=0){ els[i].click(); return true; } }
      return false;
    })()`;
    return (await this.evaluate(js)) === true;
  }

  /** Fill the first input matching a CSS selector (or the first text field). */
  async fill(selector: string | null, value: string): Promise<boolean> {
    const sel = JSON.stringify(selector ?? 'input[type=text],input[type=search],textarea');
    const js = `(function(){ var el=document.querySelector(${sel}); if(!el) return false;
      el.focus(); el.value=${JSON.stringify(value)}; el.dispatchEvent(new Event('input',{bubbles:true})); return true; })()`;
    return (await this.evaluate(js)) === true;
  }

  async scroll(down: boolean) { await this.evaluate(`window.scrollBy(0, ${down ? 600 : -600});`); }

  async openFirstResult(): Promise<boolean> {
    return (await this.evaluate("(function(){var a=document.querySelector('.result__a'); if(a){a.click(); return true;} return false;})()")) === true;
  }
}
