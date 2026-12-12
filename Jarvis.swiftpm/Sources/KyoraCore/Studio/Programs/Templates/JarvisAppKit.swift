import Foundation

/// Shared pieces of every generated app (to-do list, calculator, timer, notes…): page shell,
/// stylesheet and a small JavaScript kit (settings, storage, themes, sounds, test hook).
public enum JarvisAppKit {
    public static func html(title: String, korean: Bool) -> String {
        let t = MarkdownFormat.escape(title)
        return """
        <!DOCTYPE html>
        <html lang="\(korean ? "ko" : "en")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <title>\(t)</title>
        <link rel="stylesheet" href="style.css">
        </head>
        <body>
        <header id="bar">
          <h1 id="title">\(t)</h1>
          <div class="tools"><button id="btn-theme" title="\(korean ? "밝게 / 어둡게" : "Light / dark")" aria-label="theme">◐</button></div>
        </header>
        <main id="app"></main>
        <div id="toast" class="toast hidden" role="status" aria-live="polite"></div>
        <script src="config.js"></script>
        <script src="appkit.js"></script>
        <script src="app.js"></script>
        </body>
        </html>

        """
    }

    public static let css = #"""
    :root { --bg: #0b1020; --panel: #141b33; --panel2: #1b2444; --fg: #e8ecff; --muted: #8f9bc7; --accent: #36d6ff; --danger: #ff5d73;
      --ok: #34d399; --line: rgba(255,255,255,.09); --radius: 14px; }
    * { box-sizing: border-box; }
    html, body { margin: 0; min-height: 100%; background: var(--bg); color: var(--fg);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Apple SD Gothic Neo", "Noto Sans KR", sans-serif; }
    body { display: flex; flex-direction: column; min-height: 100vh; -webkit-text-size-adjust: 100%; }
    #bar { display: flex; align-items: center; gap: 12px; padding: 12px 18px; background: var(--panel); border-bottom: 1px solid var(--line);
      position: sticky; top: 0; z-index: 5; }
    #bar h1 { font-size: 19px; margin: 0; flex: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    #btn-theme { font-size: 20px; line-height: 1; min-width: 44px; }
    main { width: 100%; max-width: 760px; margin: 0 auto; padding: 18px 16px 40px; display: flex; flex-direction: column; gap: 14px; }
    button { font: inherit; color: var(--fg); background: var(--panel2); border: 1px solid var(--line); border-radius: 10px; padding: 9px 14px;
      cursor: pointer; min-height: 40px; touch-action: manipulation; }
    button:hover { border-color: var(--accent); }
    button.primary { background: var(--accent); color: #04121a; border: none; font-weight: 700; }
    button.ghost { background: transparent; }
    button.danger { color: var(--danger); }
    button.icon { min-width: 40px; padding: 6px 10px; background: transparent; border-color: transparent; color: var(--muted); }
    button.on, .tab.on { background: var(--accent); color: #04121a; border-color: var(--accent); }
    input, textarea, select { font: inherit; color: var(--fg); background: var(--panel2); border: 1px solid var(--line); border-radius: 10px;
      padding: 10px 12px; min-height: 42px; outline: none; }
    input:focus, textarea:focus, select:focus { border-color: var(--accent); }
    textarea { width: 100%; resize: vertical; line-height: 1.55; }
    .card { background: var(--panel); border: 1px solid var(--line); border-radius: var(--radius); padding: 14px; }
    .row { display: flex; gap: 10px; align-items: center; flex-wrap: wrap; }
    .row > input[type=text], .row > input[type=search] { flex: 1; min-width: 160px; }
    .tabs { display: flex; gap: 8px; flex-wrap: wrap; }
    .muted { color: var(--muted); }
    .list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
    .item { display: flex; align-items: center; gap: 12px; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 10px 12px; }
    .item .text { flex: 1; word-break: break-word; }
    .item.done .text { text-decoration: line-through; color: var(--muted); }
    .item.high { border-color: rgba(251,191,36,.55); }
    .item input[type=checkbox] { width: 22px; height: 22px; min-height: 0; accent-color: var(--accent); }
    .meta { font-size: 12px; color: var(--muted); }
    .empty { color: var(--muted); text-align: center; padding: 26px 10px; }
    .big { font-size: clamp(40px, 12vw, 76px); font-weight: 700; font-variant-numeric: tabular-nums; letter-spacing: .02em; text-align: center; }
    .toast { position: fixed; left: 50%; bottom: calc(22px + env(safe-area-inset-bottom)); transform: translateX(-50%); background: var(--accent);
      color: #04121a; padding: 10px 18px; border-radius: 999px; font-weight: 700; box-shadow: 0 8px 30px rgba(0,0,0,.35); z-index: 10; }
    .toast.hidden { display: none; }
    body.theme-light { --bg: #eef1f8; --panel: #ffffff; --panel2: #f3f5fb; --fg: #1a2033; --muted: #66708f; --line: rgba(0,0,0,.09); }
    body.theme-neon { --bg: #05010f; --panel: #120526; --panel2: #1c0838; --accent: #39ff14; }
    body.theme-retro { --bg: #1d1a12; --panel: #2b2619; --panel2: #352f1f; --fg: #f3e7c3; --accent: #ffb000; font-family: "Courier New", monospace; }
    body.theme-pastel { --bg: #fff5f8; --panel: #ffffff; --panel2: #fff0f5; --fg: #4b3f56; --muted: #9b8fa6; --accent: #8fb8ff; --line: rgba(0,0,0,.07); }
    """#

    public static let js = #"""
    /* Kyora app kit — settings, storage, themes, sounds, downloads and the test hook. */
    (function () {
      'use strict';
      var C = window.CONFIG || {};
      C.features = C.features || {};
      C.colors = C.colors || {};
      C.strings = C.strings || {};
      var A = { config: C, ko: C.lang === 'ko', timeShift: 0, frozenAt: null };
      /* The app's clock. Self-tests freeze it and move it forward exactly. */
      A.now = function () { return (A.frozenAt === null ? Date.now() : A.frozenAt) + A.timeShift; };
      A.freeze = function (on) { A.frozenAt = on ? Date.now() : null; };
      A.feature = function (name, fallback) { return C.features[name] === undefined ? !!fallback : !!C.features[name]; };
      A.num = function (name, fallback) { return typeof C[name] === 'number' ? C[name] : fallback; };
      A.color = function (role, fallback) { return C.colors[role] || fallback; };
      A.tr = function (en, ko) { return A.ko ? ko : en; };

      var prefix = 'jarvis:' + (C.id || document.title) + ':';
      A.store = {
        get: function (k, d) { try { var v = window.localStorage.getItem(prefix + k); return v === null ? d : JSON.parse(v); } catch (e) { return d; } },
        set: function (k, v) { try { window.localStorage.setItem(prefix + k, JSON.stringify(v)); } catch (e) {} }
      };

      var themes = ['dark', 'light'];
      var theme = A.store.get('theme', null) || C.theme || 'dark';
      function applyTheme(t) {
        document.body.className = document.body.className.replace(/\btheme-\S+/g, '').trim();
        document.body.classList.add('theme-' + t);
        theme = t;
      }
      applyTheme(theme);
      if (C.colors.accent || C.colors.main) document.documentElement.style.setProperty('--accent', C.colors.accent || C.colors.main);
      if (C.colors.background) document.documentElement.style.setProperty('--bg', C.colors.background);
      var themeButton = document.getElementById('btn-theme');
      if (themeButton) themeButton.addEventListener('click', function () {
        var next = themes[(themes.indexOf(theme) + 1) % themes.length] || 'dark';
        applyTheme(next);
        A.store.set('theme', next);
      });

      A.el = function (tag, attrs, kids) {
        var e = document.createElement(tag);
        var a = attrs || {};
        Object.keys(a).forEach(function (k) {
          var v = a[k];
          if (v === null || v === undefined) return;
          if (k === 'text') e.textContent = v;
          else if (k === 'class') e.className = v;
          else if (k.slice(0, 2) === 'on' && typeof v === 'function') e.addEventListener(k.slice(2), v);
          else e.setAttribute(k, v);
        });
        (kids || []).forEach(function (c) { if (c !== null && c !== undefined) e.appendChild(typeof c === 'string' ? document.createTextNode(c) : c); });
        return e;
      };

      var toastTimer = null;
      A.toast = function (message) {
        var t = document.getElementById('toast');
        if (!t) return;
        t.textContent = message;
        t.classList.remove('hidden');
        clearTimeout(toastTimer);
        toastTimer = setTimeout(function () { t.classList.add('hidden'); }, 2600);
      };

      var audio = null;
      A.beep = function (freq, duration, volume) {
        if (C.features.sound === false) return;
        try {
          var AC = window.AudioContext || window.webkitAudioContext;
          if (!AC) return;
          if (!audio) audio = new AC();
          if (audio.state === 'suspended') audio.resume();
          var t = audio.currentTime, o = audio.createOscillator(), g = audio.createGain();
          o.type = 'sine';
          o.frequency.setValueAtTime(freq || 880, t);
          g.gain.setValueAtTime(volume || 0.12, t);
          g.gain.exponentialRampToValueAtTime(0.0001, t + (duration || 0.2));
          o.connect(g); g.connect(audio.destination);
          o.start(t); o.stop(t + (duration || 0.2) + 0.02);
        } catch (e) {}
      };

      A.download = function (name, text, type) {
        try {
          var blob = new Blob([text], { type: type || 'text/plain;charset=utf-8' });
          var link = document.createElement('a');
          link.href = URL.createObjectURL(blob);
          link.download = name;
          document.body.appendChild(link);
          link.click();
          setTimeout(function () { URL.revokeObjectURL(link.href); link.remove(); }, 500);
        } catch (e) { A.toast(A.tr('Could not save the file', '파일을 저장하지 못했습니다')); }
      };

      /* Automated checks call window.__app.selfTest(). */
      A.expose = function (api) { window.__app = api; };
      window.App = A;
    })();
    """#
}
