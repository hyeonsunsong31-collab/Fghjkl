// Plays requested music from the web (YouTube search → the matching result) in a dedicated web
// player, with the user's own music as an alternative (Tools/MusicService.swift). The player is a
// hidden window that keeps playing in the background; "my library" is the Music folder.
import { BrowserWindow, app } from 'electron';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import type { CoreAPI } from '../core/CoreAPI';
import type { RecordKeeper } from '../memory/RecordKeeper';
import { Log } from '../support/log';

export interface Video { id: string; title: string }

/** Keep playback going when the page thinks it is hidden. */
const KEEP_ALIVE = `
Object.defineProperty(document, 'hidden', {get: function(){ return false; }});
Object.defineProperty(document, 'visibilityState', {get: function(){ return 'visible'; }});
document.addEventListener('visibilitychange', function(e){ e.stopImmediatePropagation(); }, true);
`;

const MOBILE_UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1';
const AUDIO_EXTENSIONS = new Set(['.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.wma']);

export class MusicService extends EventEmitter {
  nowPlaying: string | null = null;
  isPlaying = false;
  lastQuery: string | null = null;
  private window?: BrowserWindow;
  private results: Video[] = [];
  private resultIndex = 0;

  constructor(private readonly core: CoreAPI, private readonly records: RecordKeeper) { super(); }

  private changed() { this.emit('changed'); }

  private player(): BrowserWindow {
    if (this.window && !this.window.isDestroyed()) return this.window;
    const w = new BrowserWindow({
      show: false, width: 320, height: 180, skipTaskbar: true,
      webPreferences: { partition: 'persist:kyora-music', backgroundThrottling: false, autoplayPolicy: 'no-user-gesture-required', sandbox: true, contextIsolation: true },
    });
    w.webContents.setUserAgent(MOBILE_UA);
    w.webContents.setAudioMuted(false);
    w.webContents.on('dom-ready', () => { void w.webContents.executeJavaScript(KEEP_ALIVE, true).catch(() => {}); });
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    this.window = w;
    return w;
  }

  private async load(url: string) {
    const w = this.player();
    await Promise.race([w.webContents.loadURL(url).catch(() => {}), new Promise((r) => setTimeout(r, 12_000))]);
  }

  /** Find the requested song on YouTube and play exactly that video. */
  async play(query: string | null): Promise<[boolean, string]> {
    if (query == null && this.nowPlaying != null) return this.resume();
    const q = query ? query : (this.lastQuery ?? 'relaxing jazz');
    this.lastQuery = q;
    this.resultIndex = 0;
    // Deterministic: read the search results data itself (in result order), not a half-rendered page.
    this.results = await this.searchYouTube(q);
    if (!this.results.length) return this.playByScraping(q, 0);
    const pick = (await this.core.call<Video | null>('youtube.bestMatch', { videos: this.results, query: q }).catch(() => null)) ?? this.results[0];
    this.resultIndex = Math.max(0, this.results.findIndex((v) => v.id === pick.id));
    return this.playVideo(pick, q);
  }

  /** YouTube search results for a query (video results only), best first. */
  async searchYouTube(query: string): Promise<Video[]> {
    const url = `https://www.youtube.com/results?search_query=${encodeURIComponent(query)}&sp=${encodeURIComponent('EgIQAQ==')}`;
    try {
      const r = await fetch(url, {
        headers: {
          'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15',
          'Accept-Language': 'ko-KR,ko;q=0.9,en-US;q=0.8,en;q=0.7',
          Cookie: 'CONSENT=YES+cb; SOCS=CAI',
        },
        signal: AbortSignal.timeout(12_000),
      });
      if (r.status !== 200) return [];
      const html = await r.text();
      return await this.core.call<Video[]>('youtube.parse', { html });
    } catch { return []; }
  }

  private async playVideo(video: Video, q: string): Promise<[boolean, string]> {
    const title = video.title || q;
    this.nowPlaying = [...title].slice(0, 80).join('');
    this.isPlaying = true;
    this.changed();
    Log.tools.info(`Music: ${q} -> ${title} [${video.id}]`);
    await this.load(`https://m.youtube.com/watch?v=${video.id}`);
    await this.startPlayback();
    this.records.setSetting('music.last', q);
    return [true, this.nowPlaying ?? q];
  }

  /** Start the video; for the first minute also press YouTube's own "Skip ad" button when it
   *  appears (what a person would do), so the requested song follows quickly. */
  private async startPlayback() {
    const js = `(function(){
      window.__jarvisUserPaused = false;
      function kick(){
        var v=document.querySelector('video');
        if(v && !window.__jarvisUserPaused){ v.muted=false; if(v.paused){ v.play(); } }
        var s=document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-container button');
        if(s){ s.click(); }
        if(++window.__jarvisKicks > 40){ clearInterval(window.__jarvisKick); window.__jarvisKick = null; }
      }
      window.__jarvisKicks = 0;
      if(window.__jarvisKick){ clearInterval(window.__jarvisKick); }
      window.__jarvisKick = setInterval(kick, 1500);
      kick();
      return !!document.querySelector('video');
    })()`;
    for (let i = 0; i < 6; i++) {
      const ok = await this.player().webContents.executeJavaScript(js, true).catch(() => false);
      if (ok === true) break;
      await new Promise((r) => setTimeout(r, 700));
    }
  }

  /** Fallback when the results data could not be read: wait for the rendered results list. */
  private async playByScraping(q: string, index: number): Promise<[boolean, string]> {
    await this.load(`https://m.youtube.com/results?search_query=${encodeURIComponent(q)}&sp=EgIQAQ%253D%253D`);
    const js = `(function(){
      var links=[].slice.call(document.querySelectorAll('ytm-video-with-context-renderer a[href^="/watch"], ytm-compact-video-renderer a[href^="/watch"], ytm-search a[href^="/watch"]'));
      var seen={}, out=[];
      links.forEach(function(a){ var h=a.getAttribute('href').split('&')[0]; if(!seen[h]){ seen[h]=1;
        var t=(a.getAttribute('aria-label')||a.innerText||'').trim(); out.push([h,t]); } });
      return JSON.stringify(out.slice(0,10));
    })()`;
    let rows: string[][] = [];
    for (let i = 0; i < 10; i++) { // results render after the page loads: poll for up to ~7 s
      await new Promise((r) => setTimeout(r, 700));
      const json = await this.player().webContents.executeJavaScript(js, true).catch(() => null);
      try { const parsed = JSON.parse(String(json)); if (Array.isArray(parsed) && parsed.length) { rows = parsed; break; } } catch { /* poll */ }
    }
    if (!rows.length) return [false, `No playable results were found for “${q}”.`];
    const videos: Video[] = rows.flatMap((row) => {
      const href = row[0] ?? '';
      const at = href.indexOf('v=');
      return at < 0 ? [] : [{ id: href.slice(at + 2, at + 13), title: row[1] ?? '' }];
    });
    if (!videos.length) return [false, `No playable results were found for “${q}”.`];
    this.results = videos;
    const best = (await this.core.call<Video | null>('youtube.bestMatch', { videos, query: q }).catch(() => null)) ?? videos[0];
    const pick = index === 0 ? best : videos[Math.min(index, videos.length - 1)];
    return this.playVideo(pick, q);
  }

  async pause(): Promise<[boolean, string]> {
    await this.window?.webContents.executeJavaScript("(function(){window.__jarvisUserPaused=true; var v=document.querySelector('video')||document.querySelector('audio'); if(v){v.pause();}})()", true).catch(() => {});
    this.isPlaying = false;
    this.changed();
    return [true, ''];
  }

  async resume(): Promise<[boolean, string]> {
    await this.window?.webContents.executeJavaScript("(function(){window.__jarvisUserPaused=false; var v=document.querySelector('video')||document.querySelector('audio'); if(v){v.play();}})()", true).catch(() => {});
    this.isPlaying = this.nowPlaying != null;
    this.changed();
    return [this.nowPlaying != null, this.nowPlaying ?? 'Nothing to resume.'];
  }

  async stop(): Promise<[boolean, string]> {
    await this.pause();
    await this.window?.webContents.loadURL('about:blank').catch(() => {});
    this.nowPlaying = null;
    this.changed();
    return [true, ''];
  }

  async next(): Promise<[boolean, string]> {
    const q = this.lastQuery;
    if (!q) return [false, 'Nothing is playing.'];
    this.resultIndex += 1;
    if (this.resultIndex < this.results.length) return this.playVideo(this.results[this.resultIndex], q);
    return this.playByScraping(q, this.resultIndex);
  }

  /** Songs in the user's Music folder whose name contains the query. */
  private librarySongs(query: string): string[] {
    const root = app.getPath('music');
    const q = query.trim().toLowerCase();
    const out: string[] = [];
    const walk = (dir: string, depth: number) => {
      if (depth > 4 || out.length >= 200) return;
      let entries: fs.Dirent[];
      try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
      for (const e of entries) {
        const full = path.join(dir, e.name);
        if (e.isDirectory()) walk(full, depth + 1);
        else if (AUDIO_EXTENSIONS.has(path.extname(e.name).toLowerCase()) && (!q || e.name.toLowerCase().includes(q) || dir.toLowerCase().includes(q))) out.push(full);
      }
    };
    walk(root, 0);
    return out.sort();
  }

  /** Play matching songs from the user's own music (the Music folder). */
  async playFromLibrary(query: string): Promise<[boolean, string]> {
    const songs = this.librarySongs(query);
    if (!songs.length) return [false, `No songs matching “${query.trim()}” in your library.`];
    const list = JSON.stringify(songs.map((s) => pathToFileURL(s).href));
    const html = `<!doctype html><meta charset="utf-8"><audio id="a" autoplay></audio><script>
      var list=${list}, i=0, a=document.getElementById('a');
      function play(){ a.src=list[i]; a.play(); }
      a.addEventListener('ended', function(){ i=(i+1)%list.length; play(); });
      play();</script>`;
    const file = path.join(app.getPath('temp'), 'kyora-library-player.html');
    fs.writeFileSync(file, html);
    await this.load(pathToFileURL(file).href);
    this.nowPlaying = path.basename(songs[0], path.extname(songs[0]));
    this.isPlaying = true;
    this.lastQuery = null;
    this.changed();
    return [true, this.nowPlaying];
  }

  close() { if (this.window && !this.window.isDestroyed()) this.window.destroy(); }
}
