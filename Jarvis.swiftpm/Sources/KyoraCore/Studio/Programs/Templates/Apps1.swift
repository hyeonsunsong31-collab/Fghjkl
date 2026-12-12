import Foundation

/// Everyday apps: to-do list, calculator, timer / stopwatch / focus timer and notes. Each keeps
/// its data on the device and exposes `window.__app.selfTest()`.
public enum AppsOne {
    public static let todo = #"""
    /* To-do list — add, tick off, filter, search and keep. Made by Kyora. */
    (function () {
      'use strict';
      var A = App;
      var L = A.ko
        ? { placeholder: '할 일을 입력하세요', add: '추가', all: '전체', active: '남은 일', done: '완료', left: '개 남음', clear: '완료 항목 지우기',
            empty: '할 일이 없습니다. 위에 입력해 보세요!', none: '찾는 할 일이 없습니다.', due: '마감', search: '검색', important: '중요 표시',
            export: '내보내기', category: '분류', cats: ['개인', '일', '장보기'] }
        : { placeholder: 'What needs doing?', add: 'Add', all: 'All', active: 'Active', done: 'Done', left: ' left', clear: 'Clear done',
            empty: 'Nothing to do yet. Add something above!', none: 'No matching tasks.', due: 'Due', search: 'Search', important: 'Mark important',
            export: 'Export', category: 'Category', cats: ['Personal', 'Work', 'Shopping'] };
      var withCategories = A.feature('categories');
      var items = A.store.get('items', []);
      var filter = 'all', query = '';
      var root = document.getElementById('app');
      var input = A.el('input', { type: 'text', id: 'new', placeholder: L.placeholder, 'aria-label': L.placeholder, maxlength: '300', autocomplete: 'off' });
      var due = A.el('input', { type: 'date', id: 'due', 'aria-label': L.due, title: L.due });
      var category = withCategories ? A.el('select', { id: 'category', 'aria-label': L.category }, L.cats.map(function (c) { return A.el('option', { value: c, text: c }); })) : null;
      input.addEventListener('keydown', function (e) { if (e.key === 'Enter') add(input.value); });
      root.appendChild(A.el('div', { class: 'card row' }, [input, due, category, A.el('button', { class: 'primary', id: 'add', text: L.add, onclick: function () { add(input.value); } })]));
      var search = A.el('input', { type: 'search', id: 'search', placeholder: L.search, 'aria-label': L.search });
      search.addEventListener('input', function () { query = search.value.trim().toLowerCase(); render(); });
      var tabs = A.el('div', { class: 'tabs' });
      root.appendChild(A.el('div', { class: 'row' }, [tabs, search]));
      var list = A.el('ul', { class: 'list', id: 'list' });
      root.appendChild(list);
      var footer = A.el('div', { class: 'row' });
      root.appendChild(footer);

      function save() { A.store.set('items', items); }
      function newId() { return A.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36); }
      function add(text) {
        text = String(text || '').trim();
        if (!text) return false;
        items.unshift({ id: newId(), text: text, done: false, due: due.value || '', high: false, category: category ? category.value : '' });
        input.value = ''; due.value = '';
        save(); render();
        return true;
      }
      function find(id) { for (var i = 0; i < items.length; i++) { if (items[i].id === id) return items[i]; } return null; }
      function toggle(id) { var it = find(id); if (it) { it.done = !it.done; if (it.done) A.beep(1046, 0.08, 0.05); save(); render(); } }
      function star(id) { var it = find(id); if (it) { it.high = !it.high; save(); render(); } }
      function remove(id) { items = items.filter(function (it) { return it.id !== id; }); save(); render(); }
      function clearDone() { items = items.filter(function (it) { return !it.done; }); save(); render(); }
      function visible() {
        var shown = items.filter(function (it) {
          if (filter === 'active' && it.done) return false;
          if (filter === 'done' && !it.done) return false;
          return !query || it.text.toLowerCase().indexOf(query) >= 0 || (it.category || '').toLowerCase().indexOf(query) >= 0;
        });
        return shown.sort(function (a, b) { return (a.done - b.done) || (b.high - a.high) || ((a.due || '9999') < (b.due || '9999') ? -1 : (a.due || '9999') > (b.due || '9999') ? 1 : 0); });
      }
      function exportList() {
        var lines = items.map(function (it) { return (it.done ? '[x] ' : '[ ] ') + it.text + (it.due ? '  (' + L.due + ' ' + it.due + ')' : ''); });
        A.download((A.ko ? '할일' : 'todo') + '.txt', lines.join('\n') + '\n');
      }
      function render() {
        tabs.innerHTML = '';
        [['all', L.all], ['active', L.active], ['done', L.done]].forEach(function (t) {
          tabs.appendChild(A.el('button', { class: 'tab' + (filter === t[0] ? ' on' : ''), text: t[1], onclick: function () { filter = t[0]; render(); } }));
        });
        list.innerHTML = '';
        var shown = visible();
        if (!shown.length) list.appendChild(A.el('li', { class: 'empty', text: items.length ? L.none : L.empty }));
        var today = new Date(A.now()).toISOString().slice(0, 10);
        shown.forEach(function (it) {
          var check = A.el('input', { type: 'checkbox', 'aria-label': it.text, onchange: function () { toggle(it.id); } });
          check.checked = it.done;
          var meta = [];
          if (it.category) meta.push(it.category);
          if (it.due) meta.push((it.due < today && !it.done ? '⚠ ' : '') + L.due + ' ' + it.due);
          list.appendChild(A.el('li', { class: 'item' + (it.done ? ' done' : '') + (it.high ? ' high' : '') }, [
            check,
            A.el('span', { class: 'text' }, [it.text, meta.length ? A.el('div', { class: 'meta', text: meta.join(' · ') }) : null]),
            A.el('button', { class: 'icon', 'aria-label': L.important, title: L.important, text: it.high ? '★' : '☆', onclick: function () { star(it.id); } }),
            A.el('button', { class: 'icon', 'aria-label': 'delete', text: '✕', onclick: function () { remove(it.id); } })
          ]));
        });
        var left = items.filter(function (it) { return !it.done; }).length;
        footer.innerHTML = '';
        footer.appendChild(A.el('span', { class: 'muted', id: 'left', text: left + L.left }));
        footer.appendChild(A.el('span', { style: 'flex:1' }));
        if (items.length) footer.appendChild(A.el('button', { class: 'ghost', id: 'export', text: L.export, onclick: exportList }));
        if (items.some(function (it) { return it.done; })) footer.appendChild(A.el('button', { class: 'ghost danger', id: 'clear', text: L.clear, onclick: clearDone }));
      }
      render();
      A.expose({
        state: function () { return { items: items.slice(), filter: filter }; },
        selfTest: function () {
          var out = [], ok = true;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          var kept = items; items = []; filter = 'all'; query = '';
          add('Buy milk'); add('Call the bank');
          check(items.length === 2 && list.querySelectorAll('li.item').length === 2, 'adding shows the tasks');
          check(!add('   '), 'an empty entry is ignored');
          var bank = items[0].id;
          toggle(bank);
          check(find(bank).done && document.getElementById('left').textContent.indexOf('1') === 0, 'ticking one off updates what is left');
          filter = 'active'; render();
          check(list.querySelectorAll('li.item').length === 1, 'the Active filter hides finished tasks');
          filter = 'all'; query = 'milk'; render();
          check(list.querySelectorAll('li.item').length === 1, 'search finds a task');
          query = ''; star(items[1].id);
          check(items[1].high, 'a task can be marked important');
          remove(items[1].id);
          check(items.length === 1 && A.store.get('items', []).length === 1, 'deleting removes a task and the list is saved');
          clearDone();
          check(items.length === 0, 'clearing finished tasks removes them');
          items = kept; save(); render();
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let calculator = #"""
    /* Calculator — keypad, keyboard and history, with its own safe parser (no eval). Made by Kyora. */
    (function () {
      'use strict';
      var A = App, C = A.config;
      var scientific = !!C.scientific || A.feature('scientific');
      var L = A.ko ? { history: '기록', clear: '기록 지우기', error: '오류', empty: '계산 기록이 여기에 남습니다.', copy: '결과를 복사했습니다', deg: '도(°)' }
                   : { history: 'History', clear: 'Clear history', error: 'Error', empty: 'Your calculations appear here.', copy: 'Result copied', deg: 'degrees' };
      var expr = '', justEvaluated = false;
      var history = A.store.get('history', []);
      var FUNCS = ['sqrt', 'sin', 'cos', 'tan', 'log', 'ln'];

      function tokenize(s) {
        var out = [], i = 0;
        while (i < s.length) {
          var ch = s[i];
          if (ch === ' ') { i++; continue; }
          if (/[0-9.]/.test(ch)) {
            var j = i;
            while (j < s.length && /[0-9.]/.test(s[j])) j++;
            var text = s.slice(i, j);
            if ((text.match(/\./g) || []).length > 1 || text === '.') throw new Error('number');
            out.push({ t: 'n', v: parseFloat(text) }); i = j; continue;
          }
          if (ch === 'π') { out.push({ t: 'n', v: Math.PI }); i++; continue; }
          if (ch === '√') { out.push({ t: 'f', v: 'sqrt' }); i++; continue; }
          var m = /^(sin|cos|tan|log|ln)/.exec(s.slice(i));
          if (m) { out.push({ t: 'f', v: m[1] }); i += m[1].length; continue; }
          var op = { '*': '×', '/': '÷', '−': '-', 'x': '×' }[ch] || ch;
          if ('+-×÷^%()'.indexOf(op) >= 0) { out.push({ t: 'o', v: op }); i++; continue; }
          throw new Error('symbol');
        }
        // Implicit multiplication: 2π, 3(4+1), (1+2)(3+4), 2√9.
        var withTimes = [];
        for (var k = 0; k < out.length; k++) {
          var prev = withTimes[withTimes.length - 1], cur = out[k];
          var prevEnds = prev && (prev.t === 'n' || prev.v === ')' || prev.v === '%');
          var curStarts = cur.t === 'n' || cur.t === 'f' || cur.v === '(';
          if (prevEnds && curStarts) withTimes.push({ t: 'o', v: '×' });
          withTimes.push(cur);
        }
        return withTimes;
      }
      function fn(name, x) {
        var rad = x * Math.PI / 180;
        if (name === 'sqrt') { if (x < 0) throw new Error('domain'); return Math.sqrt(x); }
        if (name === 'sin') return Math.sin(rad);
        if (name === 'cos') return Math.cos(rad);
        if (name === 'tan') return Math.tan(rad);
        if (name === 'log') { if (x <= 0) throw new Error('domain'); return Math.log(x) / Math.LN10; }
        if (x <= 0) throw new Error('domain');
        return Math.log(x);
      }
      function evaluate(s) {
        var tokens = tokenize(s), values = [], ops = [], prev = null;
        var prec = { '+': 1, '-': 1, '×': 2, '÷': 2, 'neg': 2.5, '^': 3 };
        function apply(op) {
          if (FUNCS.indexOf(op) >= 0 || op === 'neg') {
            var x = values.pop();
            if (x === undefined) throw new Error('syntax');
            values.push(op === 'neg' ? -x : fn(op, x));
            return;
          }
          var b = values.pop(), a = values.pop();
          if (a === undefined || b === undefined) throw new Error('syntax');
          if (op === '+') values.push(a + b);
          else if (op === '-') values.push(a - b);
          else if (op === '×') values.push(a * b);
          else if (op === '÷') { if (b === 0) throw new Error('divide by zero'); values.push(a / b); }
          else if (op === '^') values.push(Math.pow(a, b));
        }
        for (var i = 0; i < tokens.length; i++) {
          var tk = tokens[i];
          var afterValue = prev && (prev.t === 'n' || prev.v === ')' || prev.v === '%');
          if (tk.t === 'n') values.push(tk.v);
          else if (tk.t === 'f') ops.push(tk.v);
          else if (tk.v === '(') ops.push('(');
          else if (tk.v === ')') {
            while (ops.length && ops[ops.length - 1] !== '(') apply(ops.pop());
            if (!ops.length) throw new Error('brackets');
            ops.pop();
            if (ops.length && FUNCS.indexOf(ops[ops.length - 1]) >= 0) apply(ops.pop());
          } else if (tk.v === '%') {
            if (!afterValue) throw new Error('syntax');
            values.push(values.pop() / 100);
          } else if ((tk.v === '-' || tk.v === '+') && !afterValue) {
            if (tk.v === '-') ops.push('neg');
          } else {
            while (ops.length) {
              var top = ops[ops.length - 1];
              if (top === '(') break;
              var topPrec = FUNCS.indexOf(top) >= 0 ? 9 : prec[top];
              if (topPrec > prec[tk.v] || (topPrec === prec[tk.v] && tk.v !== '^')) apply(ops.pop()); else break;
            }
            ops.push(tk.v);
          }
          prev = tk;
        }
        while (ops.length) { var op = ops.pop(); if (op === '(') throw new Error('brackets'); apply(op); }
        if (values.length !== 1 || !isFinite(values[0])) throw new Error('syntax');
        return values[0];
      }
      function format(x) {
        if (x === 0) return '0';
        if (Math.abs(x) >= 1e12 || Math.abs(x) < 1e-9) return x.toExponential(8).replace(/\.?0+e/, 'e');
        return String(parseFloat(x.toPrecision(12)));
      }
      function calc(s) { try { return format(evaluate(s)); } catch (e) { return L.error; } }

      var root = document.getElementById('app');
      var exprLine = A.el('div', { class: 'muted', id: 'expr', style: 'min-height:24px;text-align:right;font-size:18px;word-break:break-all' });
      var result = A.el('div', { class: 'big', id: 'result', style: 'text-align:right;font-size:clamp(34px,10vw,60px);word-break:break-all', text: '0' });
      root.appendChild(A.el('div', { class: 'card' }, [exprLine, result]));
      var keys = [['C', '(', ')', '÷'], ['7', '8', '9', '×'], ['4', '5', '6', '-'], ['1', '2', '3', '+'], ['±', '0', '.', '='], ['⌫', '%', '^', '√']];
      if (scientific) keys.push(['sin', 'cos', 'tan', 'π'], ['log', 'ln', '(', ')']);
      var pad = A.el('div', { style: 'display:grid;grid-template-columns:repeat(4,1fr);gap:10px' });
      keys.forEach(function (row) {
        row.forEach(function (k) {
          var cls = k === '=' ? 'primary' : ('÷×-+^%√'.indexOf(k) >= 0 && k.length === 1 ? 'op' : '');
          pad.appendChild(A.el('button', { class: cls, 'data-key': k, style: 'min-height:58px;font-size:22px', text: k === '-' ? '−' : k, onclick: function () { press(k); } }));
        });
      });
      root.appendChild(pad);
      if (scientific) root.appendChild(A.el('div', { class: 'muted', text: 'sin · cos · tan: ' + L.deg }));
      var historyBox = A.el('ul', { class: 'list', id: 'history' });
      root.appendChild(A.el('div', { class: 'row' }, [A.el('strong', { text: L.history, style: 'flex:1' }),
        A.el('button', { class: 'ghost', id: 'clear-history', text: L.clear, onclick: function () { history = []; A.store.set('history', history); render(); } })]));
      root.appendChild(historyBox);

      function press(k) {
        if (k === 'C') { expr = ''; justEvaluated = false; }
        else if (k === '⌫') { expr = expr.slice(0, -1); }
        else if (k === '=') {
          if (!expr) return render();
          var value = calc(expr);
          if (value !== L.error) {
            history.unshift({ expr: expr, value: value });
            history = history.slice(0, 20);
            A.store.set('history', history);
          }
          exprLine.textContent = expr + ' =';
          expr = value === L.error ? '' : value;
          result.textContent = value;
          justEvaluated = true;
          renderHistory();
          return;
        } else if (k === '±') {
          if (/^-\(.*\)$/.test(expr)) expr = expr.slice(2, -1);
          else if (/^-[0-9.]+$/.test(expr)) expr = expr.slice(1);
          else if (/^[0-9.]+$/.test(expr)) expr = '-' + expr;
          else expr = expr ? '-(' + expr + ')' : '-';
          justEvaluated = false;
        } else {
          var token = { 'sin': 'sin(', 'cos': 'cos(', 'tan': 'tan(', 'log': 'log(', 'ln': 'ln(', '√': '√' }[k] || k;
          if (justEvaluated && /^[0-9.π√(]|^sin|^cos|^tan|^log|^ln/.test(token)) expr = '';
          expr += token;
          justEvaluated = false;
        }
        render();
      }
      function renderHistory() {
        historyBox.innerHTML = '';
        if (!history.length) historyBox.appendChild(A.el('li', { class: 'empty', text: L.empty }));
        history.forEach(function (h) {
          historyBox.appendChild(A.el('li', { class: 'item', style: 'cursor:pointer', onclick: function () { expr = h.value; justEvaluated = false; render(); } }, [
            A.el('span', { class: 'text muted', text: h.expr }), A.el('strong', { text: '= ' + h.value })
          ]));
        });
      }
      function render() {
        result.textContent = expr || '0';
        if (expr) {
          var preview = calc(expr);
          exprLine.textContent = preview !== L.error && preview !== expr ? '= ' + preview : '';
        }
        renderHistory();
      }
      document.addEventListener('keydown', function (e) {
        if (e.target && (e.target.tagName === 'INPUT' || e.target.tagName === 'TEXTAREA')) return;
        var map = { Enter: '=', '=': '=', Backspace: '⌫', Escape: 'C', '*': '×', '/': '÷', x: '×', '^': '^', '%': '%', '(': '(', ')': ')', '.': '.', ',': '.', '+': '+', '-': '-' };
        var k = /^[0-9]$/.test(e.key) ? e.key : map[e.key];
        if (k) { press(k); e.preventDefault(); }
      });
      render();
      A.expose({
        state: function () { return { expr: expr, shown: result.textContent, history: history.slice() }; },
        selfTest: function () {
          var out = [], ok = true;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          check(calc('2+3×4') === '14', 'multiplication before addition: 2+3×4 = 14');
          check(calc('(1+2)×3') === '9', 'brackets: (1+2)×3 = 9');
          check(calc('10÷4') === '2.5', 'division: 10÷4 = 2.5');
          check(calc('0.1+0.2') === '0.3', 'decimals are tidy: 0.1+0.2 = 0.3');
          check(calc('-2^2') === '-4' && calc('2^-1') === '0.5', 'signs and powers: -2^2 = -4, 2^-1 = 0.5');
          check(calc('50%') === '0.5' && calc('2π') === format(2 * Math.PI), 'percent and π');
          check(calc('1÷0') === L.error && calc('2++') === L.error, 'dividing by zero or a broken sum shows an error');
          check(calc('√9+sin(30)') === '3.5', 'square root and sine in degrees');
          var keptHistory = history;
          history = [];
          ['C', '7', '×', '6', '='].forEach(press);
          check(result.textContent === '42' && history.length === 1 && history[0].value === '42', 'the keypad works and remembers the result');
          press('+'); press('8'); press('=');
          check(result.textContent === '50', 'a result can be used in the next sum');
          history = keptHistory; A.store.set('history', history); press('C');
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let timer = #"""
    /* Timer — countdown, stopwatch with laps and a focus (pomodoro) timer. Made by Kyora. */
    (function () {
      'use strict';
      var A = App, C = A.config;
      var L = A.ko
        ? { countdown: '타이머', stopwatch: '스톱워치', focus: '뽀모도로', start: '시작', pause: '일시정지', resume: '계속', reset: '초기화', lap: '랩',
            minutes: '분', done: '시간이 다 됐습니다!', focusTime: '집중', breakTime: '휴식', longBreak: '긴 휴식', sessions: '완료한 집중', set: '설정',
            focusDone: '집중 시간이 끝났습니다. 쉬세요!', breakDone: '휴식이 끝났습니다. 다시 집중!' }
        : { countdown: 'Timer', stopwatch: 'Stopwatch', focus: 'Focus', start: 'Start', pause: 'Pause', resume: 'Resume', reset: 'Reset', lap: 'Lap',
            minutes: 'min', done: "Time's up!", focusTime: 'Focus', breakTime: 'Break', longBreak: 'Long break', sessions: 'Focus sessions', set: 'Set',
            focusDone: 'Focus time is over. Take a break!', breakDone: 'Break is over. Back to focus!' };
      var tab = C.mode === 'stopwatch' ? 'stopwatch' : (C.mode === 'pomodoro' ? 'focus' : 'countdown');
      var FOCUS = A.num('focus', 25) * 60, SHORT = 5 * 60, LONG = 15 * 60;
      var cd = { total: A.num('time', 300), left: A.num('time', 300), running: false, endsAt: 0, finished: false };
      var sw = { running: false, startedAt: 0, base: 0, laps: [] };
      var fo = { phase: 'focus', total: FOCUS, left: FOCUS, running: false, endsAt: 0, sessions: A.store.get('sessions', 0) };
      var root = document.getElementById('app');
      var tabs = A.el('div', { class: 'tabs' });
      var view = A.el('div', { class: 'card', style: 'display:flex;flex-direction:column;gap:16px;align-items:center' });
      root.appendChild(tabs); root.appendChild(view);

      function clock(seconds, hundredths) {
        var s = Math.max(0, seconds), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = Math.floor(s % 60);
        var text = (h ? h + ':' + String(m).padStart(2, '0') : String(m).padStart(2, '0')) + ':' + String(sec).padStart(2, '0');
        if (hundredths) text += '.' + String(Math.floor((s - Math.floor(s)) * 100)).padStart(2, '0');
        return text;
      }
      function ring(fraction) {
        var r = 92, c = 2 * Math.PI * r;
        return '<svg viewBox="0 0 220 220" width="220" height="220" aria-hidden="true"><circle cx="110" cy="110" r="' + r + '" fill="none" stroke="rgba(255,255,255,.08)" stroke-width="12"/>' +
               '<circle cx="110" cy="110" r="' + r + '" fill="none" stroke="var(--accent)" stroke-width="12" stroke-linecap="round" transform="rotate(-90 110 110)" ' +
               'stroke-dasharray="' + c.toFixed(1) + '" stroke-dashoffset="' + (c * (1 - Math.max(0, Math.min(1, fraction)))).toFixed(1) + '"/></svg>';
      }
      function alarm() { [0, 300, 600, 900].forEach(function (d) { setTimeout(function () { A.beep(988, 0.25, 0.18); }, d); }); }

      /* Countdown */
      function cdStart() { if (cd.left <= 0) cd.left = cd.total; cd.running = true; cd.finished = false; cd.endsAt = A.now() + cd.left * 1000; render(); }
      function cdPause() { cdTick(); cd.running = false; render(); }
      function cdReset() { cd.running = false; cd.finished = false; cd.left = cd.total; render(); }
      function cdSet(seconds) { cd.total = Math.max(1, Math.round(seconds)); cd.left = cd.total; cd.running = false; cd.finished = false; render(); }
      function cdTick() {
        if (!cd.running) return;
        cd.left = Math.max(0, (cd.endsAt - A.now()) / 1000);
        if (cd.left <= 0) { cd.running = false; cd.finished = true; alarm(); A.toast(L.done); }
      }
      /* Stopwatch */
      function swElapsed() { return (sw.base + (sw.running ? A.now() - sw.startedAt : 0)) / 1000; }
      function swStart() { if (!sw.running) { sw.running = true; sw.startedAt = A.now(); } render(); }
      function swStop() { if (sw.running) { sw.base += A.now() - sw.startedAt; sw.running = false; } render(); }
      function swLap() { if (sw.running) { sw.laps.unshift(swElapsed()); render(); } }
      function swReset() { sw.running = false; sw.base = 0; sw.laps = []; render(); }
      /* Focus (pomodoro) */
      function foStart() { fo.running = true; fo.endsAt = A.now() + fo.left * 1000; render(); }
      function foPause() { foTick(); fo.running = false; render(); }
      function foReset() { fo.running = false; fo.phase = 'focus'; fo.total = FOCUS; fo.left = FOCUS; render(); }
      function foTick() {
        if (!fo.running) return;
        fo.left = Math.max(0, (fo.endsAt - A.now()) / 1000);
        if (fo.left > 0) return;
        alarm();
        if (fo.phase === 'focus') {
          fo.sessions++; A.store.set('sessions', fo.sessions);
          fo.phase = fo.sessions % 4 === 0 ? 'long' : 'break';
          fo.total = fo.phase === 'long' ? LONG : SHORT;
          A.toast(L.focusDone);
        } else {
          fo.phase = 'focus'; fo.total = FOCUS;
          A.toast(L.breakDone);
        }
        fo.left = fo.total;
        fo.endsAt = A.now() + fo.left * 1000;
      }
      function tick() { cdTick(); foTick(); paint(); }

      var display = null, ringBox = null, laps = null;
      function button(text, cls, action, id) { return A.el('button', { class: cls || '', id: id || null, text: text, onclick: action, style: 'min-width:110px' }); }
      function render() {
        tabs.innerHTML = '';
        [['countdown', L.countdown], ['stopwatch', L.stopwatch], ['focus', L.focus]].forEach(function (t) {
          tabs.appendChild(A.el('button', { class: 'tab' + (tab === t[0] ? ' on' : ''), text: t[1], onclick: function () { tab = t[0]; render(); } }));
        });
        view.innerHTML = '';
        ringBox = A.el('div', { style: 'position:relative;width:220px;height:220px;display:flex;align-items:center;justify-content:center' });
        display = A.el('div', { class: 'big', id: 'display', style: 'position:absolute;font-size:44px' });
        ringBox.appendChild(display);
        view.appendChild(ringBox);
        var controls = A.el('div', { class: 'row', style: 'justify-content:center' });
        if (tab === 'countdown') {
          controls.appendChild(cd.running ? button(L.pause, '', cdPause, 'go') : button(cd.left < cd.total && !cd.finished ? L.resume : L.start, 'primary', cdStart, 'go'));
          controls.appendChild(button(L.reset, 'ghost', cdReset, 'reset'));
          view.appendChild(controls);
          var presets = A.el('div', { class: 'row', style: 'justify-content:center' });
          [1, 3, 5, 10, 15, 25].forEach(function (m) { presets.appendChild(A.el('button', { class: 'ghost', text: m + ' ' + L.minutes, onclick: function () { cdSet(m * 60); } })); });
          view.appendChild(presets);
          var custom = A.el('input', { type: 'number', min: '1', max: '1440', id: 'minutes', placeholder: L.minutes, style: 'width:110px', 'aria-label': L.minutes });
          view.appendChild(A.el('div', { class: 'row', style: 'justify-content:center' }, [custom, A.el('span', { class: 'muted', text: L.minutes }),
            button(L.set, 'ghost', function () { var v = parseFloat(custom.value); if (v > 0) cdSet(v * 60); }, 'set')]));
        } else if (tab === 'stopwatch') {
          controls.appendChild(sw.running ? button(L.pause, '', swStop, 'go') : button(sw.base ? L.resume : L.start, 'primary', swStart, 'go'));
          controls.appendChild(button(L.lap, 'ghost', swLap, 'lap'));
          controls.appendChild(button(L.reset, 'ghost', swReset, 'reset'));
          view.appendChild(controls);
          laps = A.el('ul', { class: 'list', id: 'laps', style: 'width:100%' });
          sw.laps.forEach(function (t, i) { laps.appendChild(A.el('li', { class: 'item' }, [A.el('span', { class: 'text', text: L.lap + ' ' + (sw.laps.length - i) }), A.el('strong', { text: clock(t, true) })])); });
          view.appendChild(laps);
        } else {
          var label = fo.phase === 'focus' ? L.focusTime : (fo.phase === 'long' ? L.longBreak : L.breakTime);
          view.insertBefore(A.el('div', { class: 'muted', id: 'phase', text: label + ' · ' + L.sessions + ' ' + fo.sessions }), ringBox);
          controls.appendChild(fo.running ? button(L.pause, '', foPause, 'go') : button(L.start, 'primary', foStart, 'go'));
          controls.appendChild(button(L.reset, 'ghost', foReset, 'reset'));
          view.appendChild(controls);
        }
        paint();
      }
      function paint() {
        if (!display) return;
        var text, fraction;
        if (tab === 'countdown') { text = clock(Math.ceil(cd.left)); fraction = cd.left / cd.total; }
        else if (tab === 'stopwatch') { text = clock(swElapsed(), true); fraction = (swElapsed() % 60) / 60; }
        else { text = clock(Math.ceil(fo.left)); fraction = fo.left / fo.total; }
        if (display.textContent !== text) display.textContent = text;
        var svg = ring(fraction);
        var old = ringBox.querySelector('svg');
        if (old) old.outerHTML = svg; else ringBox.insertAdjacentHTML('afterbegin', svg);
        document.title = (cd.running || fo.running ? text + ' · ' : '') + (C.title || 'Timer');
      }
      setInterval(tick, 100);
      render();
      A.expose({
        state: function () { return { tab: tab, countdown: cd.left, stopwatch: swElapsed(), focus: fo.left, phase: fo.phase }; },
        selfTest: function () {
          var out = [], ok = true;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          var shift = A.timeShift, sessions = fo.sessions;
          A.freeze(true);
          tab = 'countdown'; cdSet(3); cdStart();
          A.timeShift += 1200; tick();
          check(Math.ceil(cd.left) === 2 && display.textContent === '00:02', 'the countdown counts down');
          A.timeShift += 2000; tick();
          check(cd.finished && !cd.running, 'the countdown finishes and rings');
          tab = 'stopwatch'; swReset(); swStart();
          A.timeShift += 1500; tick();
          check(display.textContent === '00:01.50', 'the stopwatch counts up');
          swLap();
          check(sw.laps.length === 1, 'laps are recorded');
          swStop(); A.timeShift += 1000; tick();
          check(Math.abs(swElapsed() - 1.5) < 0.01, 'a stopped stopwatch stays still');
          tab = 'focus'; foReset(); foStart();
          A.timeShift += FOCUS * 1000 + 50; tick();
          check(fo.phase === 'break' || fo.phase === 'long', 'focus time is followed by a break');
          A.timeShift = shift; A.freeze(false); fo.sessions = sessions; A.store.set('sessions', sessions);
          swReset(); foReset(); cdSet(A.num('time', 300));
          tab = C.mode === 'stopwatch' ? 'stopwatch' : (C.mode === 'pomodoro' ? 'focus' : 'countdown'); render();
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let notes = #"""
    /* Notes — write, find and keep notes on the device; save one as a text file. Made by Kyora. */
    (function () {
      'use strict';
      var A = App;
      var L = A.ko
        ? { add: '새 메모', search: '메모 검색', untitled: '제목 없음', placeholder: '여기에 적으세요…', remove: '삭제', confirm: '이 메모를 지울까요?',
            export: '텍스트로 저장', all: '모두 내보내기', words: '단어', chars: '글자', saved: '저장됨', empty: '메모가 없습니다. 새 메모를 눌러 시작하세요.', none: '찾는 메모가 없습니다.' }
        : { add: 'New note', search: 'Search notes', untitled: 'Untitled', placeholder: 'Write here…', remove: 'Delete', confirm: 'Delete this note?',
            export: 'Save as text', all: 'Export all', words: 'words', chars: 'characters', saved: 'Saved', empty: 'No notes yet. Tap New note to begin.', none: 'No matching notes.' };
      var notes = A.store.get('notes', []);
      var current = notes.length ? notes[0].id : null;
      var query = '', saveTimer = null;
      var root = document.getElementById('app');
      var search = A.el('input', { type: 'search', id: 'search', placeholder: L.search, 'aria-label': L.search });
      search.addEventListener('input', function () { query = search.value.trim().toLowerCase(); renderList(); });
      root.appendChild(A.el('div', { class: 'row' }, [search, A.el('button', { class: 'primary', id: 'new', text: '+ ' + L.add, onclick: function () { create(''); } })]));
      var list = A.el('ul', { class: 'list', id: 'notes' });
      var editor = A.el('textarea', { id: 'editor', rows: '14', placeholder: L.placeholder, 'aria-label': L.placeholder });
      var status = A.el('span', { class: 'muted', id: 'count' });
      editor.addEventListener('input', function () {
        var n = find(current);
        if (!n) { create(editor.value); return; }
        n.text = editor.value; n.updated = A.now();
        clearTimeout(saveTimer);
        saveTimer = setTimeout(function () { save(); renderList(); }, 300);
        counts();
      });
      var tools = A.el('div', { class: 'row' }, [status, A.el('span', { style: 'flex:1' }),
        A.el('button', { class: 'ghost', id: 'export', text: L.export, onclick: exportCurrent }),
        A.el('button', { class: 'ghost', id: 'export-all', text: L.all, onclick: exportAll }),
        A.el('button', { class: 'ghost danger', id: 'delete', text: L.remove, onclick: function () { if (current && window.confirm(L.confirm)) remove(current); } })]);
      root.appendChild(A.el('div', { class: 'card', style: 'display:flex;flex-direction:column;gap:10px' }, [editor, tools]));
      root.appendChild(list);

      function save() { A.store.set('notes', notes); }
      function find(id) { for (var i = 0; i < notes.length; i++) { if (notes[i].id === id) return notes[i]; } return null; }
      function title(n) { var first = (n.text || '').split('\n')[0].trim(); return first ? first.slice(0, 60) : L.untitled; }
      function create(text) {
        var n = { id: A.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36), text: text || '', updated: A.now() };
        notes.unshift(n); current = n.id;
        save(); render(); editor.focus();
        return n;
      }
      function select(id) { current = id; render(); }
      function remove(id) {
        notes = notes.filter(function (n) { return n.id !== id; });
        current = notes.length ? notes[0].id : null;
        save(); render();
      }
      function counts() {
        var text = editor.value.trim();
        var words = text ? text.split(/\s+/).length : 0;
        status.textContent = words + ' ' + L.words + ' · ' + editor.value.length + ' ' + L.chars;
      }
      function exportCurrent() { var n = find(current); if (n) A.download(title(n).replace(/[\\/:*?"<>|]/g, '_') + '.txt', n.text); }
      function exportAll() { A.download((A.ko ? '메모' : 'notes') + '.json', JSON.stringify(notes, null, 2), 'application/json'); }
      function matches() {
        return notes.filter(function (n) { return !query || n.text.toLowerCase().indexOf(query) >= 0; })
                    .sort(function (a, b) { return b.updated - a.updated; });
      }
      function renderList() {
        list.innerHTML = '';
        var shown = matches();
        if (!shown.length) list.appendChild(A.el('li', { class: 'empty', text: notes.length ? L.none : L.empty }));
        shown.forEach(function (n) {
          var preview = (n.text || '').split('\n').slice(1).join(' ').trim().slice(0, 80);
          var when = new Date(n.updated);
          list.appendChild(A.el('li', { class: 'item' + (n.id === current ? ' high' : ''), style: 'cursor:pointer', onclick: function () { select(n.id); } }, [
            A.el('span', { class: 'text' }, [A.el('strong', { text: title(n) }), A.el('div', { class: 'meta', text: (preview ? preview + ' · ' : '') + when.toLocaleString(A.ko ? 'ko-KR' : undefined) })])
          ]));
        });
      }
      function render() {
        var n = find(current);
        editor.value = n ? n.text : '';
        counts();
        renderList();
      }
      render();
      A.expose({
        state: function () { return { count: notes.length, current: current }; },
        selfTest: function () {
          var out = [], ok = true;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          var kept = notes, keptCurrent = current;
          notes = []; current = null; query = '';
          var n = create('Shopping\nmilk and bread');
          check(notes.length === 1 && title(n) === 'Shopping', 'a new note takes its title from the first line');
          create('Ideas\nA game about planets');
          check(list.querySelectorAll('li.item').length === 2, 'notes are listed');
          editor.value = 'Ideas\nA game about planets and moons';
          editor.dispatchEvent(new Event('input'));
          check(find(current).text.indexOf('moons') > 0, 'typing changes the note');
          query = 'bread'; renderList();
          check(list.querySelectorAll('li.item').length === 1, 'search finds a note by its words');
          query = 'zzz'; renderList();
          check(list.querySelectorAll('li.item').length === 0, 'search hides notes that do not match');
          query = ''; save();
          check(A.store.get('notes', []).length === 2, 'notes are kept on the device');
          remove(current);
          check(notes.length === 1 && current === notes[0].id, 'deleting removes the note and opens the next');
          clearTimeout(saveTimer);
          notes = kept; current = keptCurrent; save(); render();
          return { ok: ok, details: out };
        }
      });
    })();
    """#
}
