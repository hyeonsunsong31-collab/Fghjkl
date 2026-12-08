// Launch installed apps by name, Korean or English (Tools/AppCatalog.swift).
//
// The iPad could not list installed apps and kept a catalog of URL schemes. Windows can: every
// app in the Start menu (desktop programs and Store apps) is read once (Get-StartApps) and
// launched through shell:AppsFolder. The catalog stays for the names people say ("카톡", "크롬",
// "설정"), for Windows' own apps and for each service's website when its app is not installed —
// shown in Kyora's browser, as on the iPad. Matching is the original's: exact name, then without
// spaces, then fuzzy similarity ≥ 0.75.
import { execFile, spawn } from 'node:child_process';
import type { CoreAPI } from '../core/CoreAPI';
import { URLOpener } from './URLOpener';
import { runPowerShell, isWindows } from '../platform/PowerShell';
import { Log } from '../support/log';

export interface CatalogEntry {
  names: string[];
  /** Windows Start-menu names that are this app (matched case-insensitively). */
  start?: string[];
  /** A protocol or ms-settings URI that opens it without an installed program. */
  uri?: string;
  /** A program that is always present (notepad, calc …). */
  exe?: string;
  /** Website used when the app is not installed (shown in Kyora's browser). */
  web?: string;
}

export interface StartApp { name: string; appID: string }

export type OpenResult =
  | { kind: 'opened'; name: string }
  | { kind: 'web'; name: string; site: string }
  | { kind: 'failed'; message: string };

/** Proper casing for names that capitalisation gets wrong. */
const BRAND_TITLES: Record<string, string> = {
  youtube: 'YouTube', 'youtube music': 'YouTube Music', naver: 'NAVER', 'naver map': 'NAVER Map',
  'kakao map': 'KakaoMap', 'naver webtoon': 'NAVER Webtoon', 'naver cafe': 'NAVER Cafe',
  kakaotalk: 'KakaoTalk', whatsapp: 'WhatsApp', tiktok: 'TikTok', x: 'X', 'microsoft store': 'Microsoft Store',
  'vs code': 'VS Code', powerpoint: 'PowerPoint', onenote: 'OneNote', onedrive: 'OneDrive',
};

export const ENTRIES: CatalogEntry[] = [
  // Windows (the iPad's Apple apps)
  { names: ['settings', '설정'], uri: 'ms-settings:' },
  { names: ['music', 'media player', '음악 앱', '뮤직', '미디어 플레이어'], start: ['Media Player', 'Windows Media Player'], uri: 'mswindowsmusic:' },
  { names: ['maps', '지도'], start: ['Maps'], uri: 'bingmaps:' },
  { names: ['mail', 'outlook', '메일', '아웃룩'], start: ['Outlook', 'Outlook (new)', 'Mail'], uri: 'outlookmail:' },
  { names: ['calendar', '캘린더', '달력'], start: ['Calendar', 'Outlook (new)'], uri: 'outlookcal:' },
  { names: ['photos', '사진', '갤러리'], start: ['Photos'], uri: 'ms-photos:' },
  { names: ['notes', 'sticky notes', '메모', '스티커 메모'], start: ['Sticky Notes'], uri: 'ms-stickynotes:' },
  { names: ['notepad', '메모장'], start: ['Notepad'], exe: 'notepad.exe' },
  { names: ['calculator', '계산기'], start: ['Calculator'], uri: 'calculator:' },
  { names: ['files', 'file explorer', 'explorer', '파일', '파일 탐색기', '탐색기'], exe: 'explorer.exe' },
  { names: ['microsoft store', 'store', 'app store', '스토어', '앱스토어', '앱 스토어', '마이크로소프트 스토어'], start: ['Microsoft Store'], uri: 'ms-windows-store:' },
  { names: ['clock', 'alarms', 'alarm clock', '시계', '알람'], start: ['Clock', 'Alarms & Clock'], uri: 'ms-clock:' },
  { names: ['weather', '날씨'], start: ['Weather', 'MSN Weather'], uri: 'msnweather:', web: 'https://www.msn.com/weather' },
  { names: ['camera', '카메라'], start: ['Camera'], uri: 'microsoft.windows.camera:' },
  { names: ['terminal', 'command prompt', 'powershell', '터미널', '명령 프롬프트'], start: ['Terminal', 'Windows Terminal', 'Windows PowerShell'], exe: 'wt.exe' },
  { names: ['task manager', '작업 관리자'], start: ['Task Manager'], exe: 'taskmgr.exe' },
  { names: ['control panel', '제어판'], start: ['Control Panel'], exe: 'control.exe' },
  { names: ['paint', '그림판'], start: ['Paint'], uri: 'ms-paint:' },
  { names: ['snipping tool', '캡처 도구', '스크린샷'], start: ['Snipping Tool'], uri: 'ms-screenclip:' },
  { names: ['edge', 'microsoft edge', '엣지'], start: ['Microsoft Edge'], uri: 'microsoft-edge:' },
  { names: ['phone link', 'phone', '휴대폰과 연결', '전화 앱'], start: ['Phone Link'], uri: 'ms-phone:' },
  { names: ['xbox', '엑스박스'], start: ['Xbox'], uri: 'xbox:' },
  { names: ['word', '워드'], start: ['Word'], web: 'https://www.office.com/launch/word' },
  { names: ['excel', '엑셀'], start: ['Excel'], web: 'https://www.office.com/launch/excel' },
  { names: ['powerpoint', '파워포인트', 'ppt'], start: ['PowerPoint'], web: 'https://www.office.com/launch/powerpoint' },
  { names: ['onenote', '원노트'], start: ['OneNote'], web: 'https://www.onenote.com/notebooks' },
  { names: ['onedrive', '원드라이브'], start: ['OneDrive'], web: 'https://onedrive.live.com' },
  { names: ['teams', '팀즈'], start: ['Microsoft Teams', 'Microsoft Teams (work or school)'], web: 'https://teams.microsoft.com' },
  { names: ['vs code', 'visual studio code', 'vscode', '비주얼 스튜디오 코드'], start: ['Visual Studio Code'] },
  // Korea
  { names: ['kakaotalk', 'kakao talk', '카카오톡', '카톡'], start: ['KakaoTalk', '카카오톡'], web: 'https://www.kakaocorp.com/page/service/service/KakaoTalk' },
  { names: ['naver', '네이버'], start: ['NAVER Whale', '네이버 웨일'], web: 'https://www.naver.com' },
  { names: ['naver map', '네이버 지도', '네이버지도'], web: 'https://map.naver.com' },
  { names: ['kakao map', '카카오맵', '카카오 맵'], web: 'https://map.kakao.com' },
  { names: ['tmap', '티맵'], web: 'https://www.tmap.co.kr' },
  { names: ['coupang', '쿠팡'], web: 'https://www.coupang.com' },
  { names: ['toss', '토스'], web: 'https://toss.im' },
  { names: ['baemin', '배민', '배달의민족', '배달의 민족'], web: 'https://www.baemin.com' },
  { names: ['melon', '멜론'], start: ['Melon', '멜론'], web: 'https://www.melon.com' },
  { names: ['genie', '지니'], start: ['genie', '지니뮤직'], web: 'https://www.genie.co.kr' },
  { names: ['naver webtoon', '네이버 웹툰', '웹툰'], web: 'https://comic.naver.com' },
  { names: ['naver cafe', '네이버 카페'], web: 'https://section.cafe.naver.com' },
  // Global
  { names: ['youtube', '유튜브'], start: ['YouTube'], web: 'https://www.youtube.com' },
  { names: ['youtube music', '유튜브 뮤직'], start: ['YouTube Music'], web: 'https://music.youtube.com' },
  { names: ['spotify', '스포티파이'], start: ['Spotify'], web: 'https://open.spotify.com' },
  { names: ['instagram', '인스타그램', '인스타'], start: ['Instagram'], web: 'https://www.instagram.com' },
  { names: ['x', 'twitter', '트위터', '엑스'], start: ['X'], web: 'https://x.com' },
  { names: ['facebook', '페이스북'], start: ['Facebook'], web: 'https://www.facebook.com' },
  { names: ['whatsapp', '왓츠앱'], start: ['WhatsApp'], web: 'https://web.whatsapp.com' },
  { names: ['line', '라인'], start: ['LINE'], web: 'https://line.me' },
  { names: ['telegram', '텔레그램'], start: ['Telegram Desktop', 'Telegram'], web: 'https://web.telegram.org' },
  { names: ['chrome', 'google chrome', '크롬'], start: ['Google Chrome'] },
  { names: ['firefox', '파이어폭스'], start: ['Firefox', 'Mozilla Firefox'] },
  { names: ['google maps', '구글 지도', '구글맵'], web: 'https://maps.google.com' },
  { names: ['gmail', '지메일'], web: 'https://mail.google.com' },
  { names: ['google drive', '구글 드라이브'], start: ['Google Drive'], web: 'https://drive.google.com' },
  { names: ['netflix', '넷플릭스'], start: ['Netflix'], web: 'https://www.netflix.com' },
  { names: ['discord', '디스코드'], start: ['Discord'], web: 'https://discord.com/app' },
  { names: ['slack', '슬랙'], start: ['Slack'], web: 'https://app.slack.com' },
  { names: ['notion', '노션'], start: ['Notion'], web: 'https://www.notion.so' },
  { names: ['zoom', '줌'], start: ['Zoom', 'Zoom Workplace'], web: 'https://zoom.us' },
  { names: ['reddit', '레딧'], web: 'https://www.reddit.com' },
  { names: ['tiktok', '틱톡'], start: ['TikTok'], web: 'https://www.tiktok.com' },
  { names: ['steam', '스팀'], start: ['Steam'], web: 'https://store.steampowered.com' },
];

function displayName(e: CatalogEntry): string {
  const first = e.names[0];
  if (BRAND_TITLES[first]) return BRAND_TITLES[first];
  return /^[\x00-\x7f]*$/.test(first) ? first.replace(/\b\w/g, (c) => c.toUpperCase()) : first;
}

class AppCatalogImpl {
  private installed: StartApp[] = [];
  private loadedAt = 0;
  private loading?: Promise<StartApp[]>;
  core?: CoreAPI;

  /** Every app in the Start menu (refreshed every 10 minutes). */
  async startApps(force = false): Promise<StartApp[]> {
    if (!isWindows) return [];
    if (!force && this.installed.length && Date.now() - this.loadedAt < 600_000) return this.installed;
    this.loading ??= runPowerShell('Get-StartApps | Select-Object Name, AppID | ConvertTo-Json -Compress', 30_000)
      .then((out) => {
        const parsed = JSON.parse(out || '[]');
        const list: StartApp[] = (Array.isArray(parsed) ? parsed : [parsed])
          .filter((a: any) => a?.Name && a?.AppID)
          .map((a: any) => ({ name: String(a.Name), appID: String(a.AppID) }));
        this.installed = list;
        this.loadedAt = Date.now();
        Log.tools.info(`Start menu: ${list.length} apps`);
        return list;
      })
      .catch((e) => { Log.tools.error(`Start menu apps: ${e?.message ?? e}`); return this.installed; })
      .finally(() => { this.loading = undefined; });
    return this.loading;
  }

  /** Names the grammar should know as apps ("open X"): the catalog and every installed app. */
  async knownNames(): Promise<string[]> {
    const names = new Set<string>();
    for (const e of ENTRIES) for (const n of e.names) names.add(n);
    for (const a of await this.startApps()) names.add(a.name.toLowerCase());
    return [...names];
  }

  private async similarity(a: string, b: string): Promise<number> {
    if (this.core) {
      try { return (await this.core.call<{ value: number }>('fuzzy.similarity', { a, b })).value; } catch { /* below */ }
    }
    return a === b ? 1 : 0;
  }

  /** Best catalog match for a spoken/typed app name. */
  async find(name: string): Promise<CatalogEntry | null> {
    const q = name.toLowerCase().trim();
    if (!q) return null;
    const exact = ENTRIES.find((e) => e.names.includes(q));
    if (exact) return exact;
    const compact = q.replaceAll(' ', '');
    const c = ENTRIES.find((e) => e.names.some((n) => n.replaceAll(' ', '') === compact));
    if (c) return c;
    let best: [CatalogEntry, number] | null = null;
    for (const e of ENTRIES) {
      for (const n of e.names) {
        const s = await this.similarity(n, q);
        if (s > (best?.[1] ?? 0)) best = [e, s];
      }
    }
    return best && best[1] >= 0.75 ? best[0] : null;
  }

  /** An installed app by its Start-menu name (same matching rules). */
  async findInstalled(name: string, wanted?: string[]): Promise<StartApp | null> {
    const apps = await this.startApps();
    if (!apps.length) return null;
    const lower = (s: string) => s.toLowerCase().trim();
    if (wanted?.length) {
      for (const w of wanted) {
        const hit = apps.find((a) => lower(a.name) === lower(w));
        if (hit) return hit;
      }
    }
    const q = lower(name);
    if (!q) return null;
    const exact = apps.find((a) => lower(a.name) === q);
    if (exact) return exact;
    const compact = q.replaceAll(' ', '');
    const c = apps.find((a) => lower(a.name).replaceAll(' ', '') === compact);
    if (c) return c;
    let best: [StartApp, number] | null = null;
    for (const a of apps) {
      const s = await this.similarity(lower(a.name), q);
      if (s > (best?.[1] ?? 0)) best = [a, s];
    }
    return best && best[1] >= 0.75 ? best[0] : null;
  }

  private launch(app: StartApp): Promise<boolean> {
    return new Promise((resolve) => {
      execFile('explorer.exe', [`shell:AppsFolder\\${app.appID}`], { windowsHide: true }, () => resolve(true));
    });
  }

  private runExe(exe: string): Promise<boolean> {
    return new Promise((resolve) => {
      try {
        const child = spawn(exe, [], { detached: true, stdio: 'ignore', windowsHide: false });
        child.on('error', () => resolve(false));
        child.unref();
        setTimeout(() => resolve(true), 300);
      } catch { resolve(false); }
    });
  }

  /** Open an app by name. */
  async open(name: string, ko: boolean): Promise<OpenResult> {
    const entry = await this.find(name);
    if (entry) {
      const display = displayName(entry);
      const app = entry.start ? await this.findInstalled(entry.names[0], entry.start) : null;
      if (app && await this.launch(app)) return { kind: 'opened', name: display };
      if (entry.uri && await URLOpener.open(entry.uri)) return { kind: 'opened', name: display };
      if (entry.exe && await this.runExe(entry.exe)) return { kind: 'opened', name: display };
      if (entry.web) return { kind: 'web', name: display, site: entry.web };
      return {
        kind: 'failed',
        message: ko ? `${display} 앱이 이 PC에 설치되어 있지 않습니다.` : `${display} doesn't seem to be installed on this PC.`,
      };
    }
    // Not in the catalog: any installed program by that name.
    const app = await this.findInstalled(name);
    if (app && await this.launch(app)) return { kind: 'opened', name: app.name };
    const store = `ms-windows-store://search/?query=${encodeURIComponent(name)}`;
    if (await URLOpener.open(store)) {
      return {
        kind: 'failed',
        message: ko ? `“${name}” 앱을 바로 여는 방법을 몰라 Microsoft Store에서 검색했습니다.`
          : `I don't know how to open “${name}” directly, so I searched the Microsoft Store.`,
      };
    }
    return { kind: 'failed', message: ko ? `“${name}” 앱을 찾지 못했습니다.` : `I couldn't find an app called “${name}”.` };
  }
}

export const AppCatalog = new AppCatalogImpl();
