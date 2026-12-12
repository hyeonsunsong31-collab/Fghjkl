import Foundation

/// Puzzle and board games: card memory, tic-tac-toe / five in a row, tile merging and falling
/// blocks. Same kit and test hooks as the other games.
public enum GamesThree {
    public static let memory = #"""
    /* Memory Match — turn two cards over, find every pair. Made by Kyora. */
    (function () {
      'use strict';
      var K = Kit;
      var W = 560, H = 640;
      var ctx = K.setup(W, H);
      var SHAPES = ['circle', 'square', 'triangle', 'diamond', 'star', 'ring'];
      var PALETTE = ['#ef4444', '#3b82f6', '#22c55e', '#facc15', '#a855f7', '#f97316', '#14b8a6', '#ec4899', '#e2e8f0'];
      var s;
      function pairCount() {
        var items = K.num('items', 0), grid = K.num('grid', 0);
        if (items > 0) return Math.max(2, Math.min(18, items));
        if (grid > 0) return Math.max(2, Math.min(18, Math.floor(grid * grid / 2)));
        return [6, 8, 12][K.num('difficulty', 1)] || 8;
      }
      function start() {
        var pairs = pairCount(), total = pairs * 2;
        var cols = Math.ceil(Math.sqrt(total)), rows = Math.ceil(total / cols);
        var deck = [];
        for (var i = 0; i < pairs; i++) { deck.push(i); deck.push(i); }
        for (var j = deck.length - 1; j > 0; j--) { var k = Math.floor(K.random() * (j + 1)); var t = deck[j]; deck[j] = deck[k]; deck[k] = t; }
        var cards = deck.map(function (sym, n) { return { sym: sym, up: false, done: false, turn: 0, col: n % cols, row: Math.floor(n / cols) }; });
        s = { cards: cards, cols: cols, rows: rows, pairs: pairs, found: 0, open: [], wait: 0, moves: 0, score: 0, streak: 0, time: 0,
              limit: K.num('time', 0), lives: K.num('lives', 0), useLives: K.num('lives', 0) > 0, cursor: 0, showCursor: false, over: false };
      }
      function rect(card) {
        var gap = 10, side = 18, top = 18;
        var cw = (W - side * 2 - gap * (s.cols - 1)) / s.cols, ch = (H - top * 2 - gap * (s.rows - 1)) / s.rows;
        return { x: side + card.col * (cw + gap), y: top + card.row * (ch + gap), w: cw, h: ch };
      }
      function cardAt(x, y) {
        for (var i = 0; i < s.cards.length; i++) {
          var r = rect(s.cards[i]);
          if (x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h) return i;
        }
        return -1;
      }
      function flip(i) {
        if (!K.running || !s || s.over || s.wait > 0) return false;
        var c = s.cards[i];
        if (!c || c.up || c.done) return false;
        c.up = true;
        K.sfx.click();
        s.open.push(i);
        if (s.open.length < 2) return true;
        s.moves++;
        var a = s.cards[s.open[0]], b = s.cards[s.open[1]];
        if (a.sym === b.sym) {
          a.done = true; b.done = true;
          s.found++; s.streak++;
          s.score += 10 * s.streak;
          s.open = [];
          K.sfx.coin();
          var r = rect(b);
          K.burst(r.x + r.w / 2, r.y + r.h / 2, PALETTE[b.sym % PALETTE.length], 14);
          if (s.found === s.pairs) finish();
        } else {
          s.streak = 0;
          s.wait = 0.8;
          K.sfx.hit();
          if (s.useLives) {
            s.lives--;
            if (s.lives <= 0) { s.over = true; s.endIn = 0.9; s.result = 'lose'; }
          }
        }
        return true;
      }
      function finish() {
        s.over = true;
        s.score += Math.max(0, s.pairs * 20 - s.moves * 2);
        if (s.limit > 0) s.score += Math.max(0, Math.ceil(s.limit - s.time)) * 2;
        s.endIn = 0.7;
        s.result = 'win';
      }
      K.onPointer = function (type, x, y) {
        if (type !== 'down' || !K.running || !s) return;
        var i = cardAt(x, y);
        if (i >= 0) { s.cursor = i; flip(i); }
      };
      K.onPress = function (name) {
        if (!K.running || !s) return;
        var n = s.cards.length;
        s.showCursor = true;
        if (name === 'left') s.cursor = (s.cursor + n - 1) % n;
        else if (name === 'right') s.cursor = (s.cursor + 1) % n;
        else if (name === 'up') s.cursor = (s.cursor - s.cols + n * s.cols) % n;
        else if (name === 'down') s.cursor = (s.cursor + s.cols) % n;
        else if (name === 'action') flip(s.cursor);
      };
      function update(dt) {
        if (!K.running || !s) return;
        for (var i = 0; i < s.cards.length; i++) {
          var c = s.cards[i], goal = c.up || c.done ? 1 : 0;
          c.turn += (goal - c.turn) * Math.min(1, dt * 14);
        }
        if (s.over) {
          s.endIn -= dt;
          if (s.endIn <= 0 && !s.reported) {
            s.reported = true;
            var moves = K.t('moves', 'Moves') + ': ' + s.moves;
            if (s.result === 'win') K.win(s.score, moves);
            else K.gameOver(s.score, s.result === 'time' ? K.t('timeUp', "Time's up") : moves);
          }
          return;
        }
        s.time += dt;
        if (s.limit > 0 && s.time >= s.limit) { s.over = true; s.endIn = 0.1; s.result = 'time'; return; }
        if (s.wait > 0) {
          s.wait -= dt;
          if (s.wait <= 0) { s.open.forEach(function (j) { s.cards[j].up = false; }); s.open = []; }
        }
      }
      function drawShape(shape, x, y, r, color) {
        ctx.fillStyle = color; ctx.strokeStyle = color; ctx.lineWidth = r * 0.28;
        ctx.beginPath();
        if (shape === 'circle') { ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill(); }
        else if (shape === 'square') { K.roundRect(ctx, x - r * 0.85, y - r * 0.85, r * 1.7, r * 1.7, r * 0.25); ctx.fill(); }
        else if (shape === 'triangle') { ctx.moveTo(x, y - r); ctx.lineTo(x + r * 0.95, y + r * 0.8); ctx.lineTo(x - r * 0.95, y + r * 0.8); ctx.closePath(); ctx.fill(); }
        else if (shape === 'diamond') { ctx.moveTo(x, y - r); ctx.lineTo(x + r * 0.8, y); ctx.lineTo(x, y + r); ctx.lineTo(x - r * 0.8, y); ctx.closePath(); ctx.fill(); }
        else if (shape === 'star') {
          for (var k = 0; k < 10; k++) { var a = -Math.PI / 2 + k * Math.PI / 5, rr = k % 2 ? r * 0.45 : r; ctx.lineTo(x + Math.cos(a) * rr, y + Math.sin(a) * rr); }
          ctx.closePath(); ctx.fill();
        } else { ctx.arc(x, y, r * 0.8, 0, Math.PI * 2); ctx.stroke(); }
      }
      function render() {
        ctx.fillStyle = K.color('background', '#0f172a');
        ctx.fillRect(0, 0, W, H);
        if (!s) return;
        var back = K.color('cards', K.color('accent', '#36d6ff'));
        for (var i = 0; i < s.cards.length; i++) {
          var c = s.cards[i], r = rect(c);
          var squeeze = Math.abs(Math.cos(c.turn * Math.PI));
          var w = Math.max(2, r.w * squeeze), x = r.x + (r.w - w) / 2;
          ctx.globalAlpha = c.done ? 0.55 : 1;
          if (c.turn < 0.5) {
            ctx.fillStyle = back;
            K.roundRect(ctx, x, r.y, w, r.h, 10); ctx.fill();
            ctx.fillStyle = 'rgba(255,255,255,0.18)';
            K.roundRect(ctx, x + w * 0.18, r.y + r.h * 0.18, w * 0.64, r.h * 0.64, 8); ctx.fill();
          } else {
            ctx.fillStyle = '#f8fafc';
            K.roundRect(ctx, x, r.y, w, r.h, 10); ctx.fill();
            ctx.save();
            ctx.translate(x + w / 2, r.y + r.h / 2); ctx.scale(squeeze, 1);
            drawShape(SHAPES[c.sym % SHAPES.length], 0, 0, Math.min(r.w, r.h) * 0.3, PALETTE[c.sym % PALETTE.length]);
            ctx.restore();
          }
          ctx.globalAlpha = 1;
        }
        if (s.showCursor && s.cards[s.cursor]) {
          var cr = rect(s.cards[s.cursor]);
          ctx.strokeStyle = 'rgba(255,255,255,' + (0.55 + 0.4 * Math.sin(K.frame / 6)) + ')';
          ctx.lineWidth = 4;
          K.roundRect(ctx, cr.x - 4, cr.y - 4, cr.w + 8, cr.h + 8, 12); ctx.stroke();
        }
        K.drawParticles(ctx);
        var hud = K.t('pairs', 'Pairs') + ' ' + s.found + '/' + s.pairs + '   ' + K.t('moves', 'Moves') + ' ' + s.moves;
        if (s.useLives) hud += '   ♥ ' + Math.max(0, s.lives);
        hud += '   ⏱ ' + (s.limit > 0 ? Math.max(0, Math.ceil(s.limit - s.time)) : Math.floor(s.time));
        K.hud(hud + '   ' + K.t('best', 'Best') + ' ' + K.best());
      }
      start();
      K.flow({ start: start, intro: K.t('intro', 'Turn over two cards at a time and find the matching pairs.\nFind them all to win!') });
      K.loop(update, render);
      K.expose({
        state: function () { return { found: s.found, pairs: s.pairs, moves: s.moves, score: s.score, over: s.over, running: !!K.running }; },
        selfTest: function () {
          var out = [], ok = true;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          K.seed(21); K.begin();
          var b = -1;
          for (var i = 1; i < s.cards.length; i++) { if (s.cards[i].sym === s.cards[0].sym) { b = i; break; } }
          flip(0); flip(b);
          check(s.cards[0].done && s.cards[b].done && s.found === 1, 'a matching pair stays face up');
          check(s.score > 0, 'finding a pair scores');
          var d = -1, e = -1;
          for (var j = 0; j < s.cards.length && e < 0; j++) {
            if (s.cards[j].done) continue;
            if (d < 0) d = j; else if (s.cards[j].sym !== s.cards[d].sym) e = j;
          }
          flip(d); flip(e);
          check(s.cards[d].up && s.cards[e].up, 'two different cards show their faces');
          K.step(60);
          check(!s.cards[d].up && !s.cards[e].up, 'different cards turn back over');
          check(s.moves === 2, 'moves are counted');
          var bySym = {};
          s.cards.forEach(function (card, n) { if (!card.done) { (bySym[card.sym] = bySym[card.sym] || []).push(n); } });
          Object.keys(bySym).forEach(function (key) { flip(bySym[key][0]); flip(bySym[key][1]); });
          K.step(60);
          check(s.found === s.pairs && !K.running, 'finding every pair wins');
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let tictactoe = #"""
    /* Tic-tac-toe and five in a row — against the computer or a friend. Made by Kyora. */
    (function () {
      'use strict';
      var K = Kit;
      var W = 600, H = 660;
      var ctx = K.setup(W, H);
      var N = Math.max(3, Math.min(19, K.num('grid', 3)));
      var WIN = Math.max(3, Math.min(N, K.num('win', N >= 9 ? 5 : 3)));
      var SMALL = N === 3 && WIN === 3;
      var twoPlayers = K.num('players', 1) >= 2 || K.feature('twoplayer');
      var level = K.num('difficulty', 1);
      var BOARD = { x: 36, y: 84, size: 528 };
      var DIRS = [[1, 0], [0, 1], [1, 1], [1, -1]];
      var s;
      function blank() { var c = []; for (var i = 0; i < N * N; i++) c.push(0); return c; }
      function start() {
        s = { cells: blank(), turn: 1, winner: 0, line: null, over: false, think: 0, cursor: Math.floor(N * N / 2), last: -1,
              streak: s ? s.streak : 0, showCursor: false, moves: 0 };
      }
      function at(cells, r, c) { return r < 0 || c < 0 || r >= N || c >= N ? -1 : cells[r * N + c]; }
      function lineAt(cells, idx) {
        var p = cells[idx];
        if (!p) return null;
        var r0 = Math.floor(idx / N), c0 = idx % N;
        for (var d = 0; d < 4; d++) {
          var dc = DIRS[d][0], dr = DIRS[d][1], a = 0, b = 0;
          while (at(cells, r0 - dr * (a + 1), c0 - dc * (a + 1)) === p) a++;
          while (at(cells, r0 + dr * (b + 1), c0 + dc * (b + 1)) === p) b++;
          if (a + b + 1 >= WIN) return { from: [r0 - dr * a, c0 - dc * a], to: [r0 + dr * b, c0 + dc * b] };
        }
        return null;
      }
      function winnerOf(cells) { for (var i = 0; i < cells.length; i++) { if (cells[i] && lineAt(cells, i)) return cells[i]; } return 0; }
      function full(cells) { for (var i = 0; i < cells.length; i++) { if (!cells[i]) return false; } return true; }
      function empties(cells) { var out = []; for (var i = 0; i < cells.length; i++) { if (!cells[i]) out.push(i); } return out; }
      function play(idx) {
        if (!K.running || !s || s.over || idx < 0 || s.cells[idx] !== 0) return false;
        s.cells[idx] = s.turn; s.last = idx; s.moves++;
        K.sfx.click();
        var line = lineAt(s.cells, idx);
        if (line) { s.line = line; s.winner = s.turn; end(); return true; }
        if (full(s.cells)) { s.winner = 0; end(); return true; }
        s.turn = 3 - s.turn;
        if (!twoPlayers && s.turn === 2) s.think = 0.35;
        return true;
      }
      function end() {
        s.over = true; s.endIn = 1.0;
        if (s.winner === 1 && !twoPlayers) { K.sfx.coin(); var c = center(s.last); K.burst(c.x, c.y, K.color('player', '#22d3ee'), 24); }
        else if (s.winner === 2 && !twoPlayers) K.sfx.die();
      }
      function report() {
        var stones = N > 3;
        if (twoPlayers) {
          var who = s.winner === 1 ? (stones ? K.t('blackWins', 'Black wins!') : K.t('xWins', 'X wins!')) : (stones ? K.t('whiteWins', 'White wins!') : K.t('oWins', 'O wins!'));
          K.gameOver(undefined, s.winner === 0 ? K.t('draw', 'Draw') : who);
        } else if (s.winner === 1) {
          s.streak++;
          K.win(s.streak, K.t('streak', 'Winning streak') + ': ' + s.streak);
        } else if (s.winner === 2) {
          var had = s.streak; s.streak = 0;
          K.gameOver(had, K.t('computerWins', 'The computer wins'));
        } else {
          K.gameOver(undefined, K.t('draw', 'Draw'));
        }
      }
      /* The computer: perfect play on 3×3 (minimax), a threat-based search on larger boards. */
      function minimax(cells, player, depth, alpha, beta) {
        var w = winnerOf(cells);
        if (w === 2) return 10 - depth;
        if (w === 1) return depth - 10;
        if (full(cells)) return 0;
        var best = player === 2 ? -99 : 99, list = empties(cells);
        for (var i = 0; i < list.length; i++) {
          cells[list[i]] = player;
          var v = minimax(cells, 3 - player, depth + 1, alpha, beta);
          cells[list[i]] = 0;
          if (player === 2) { if (v > best) best = v; if (best > alpha) alpha = best; }
          else { if (v < best) best = v; if (best < beta) beta = best; }
          if (beta <= alpha) break;
        }
        return best;
      }
      function bestSmall(cells) {
        var list = empties(cells), best = -999, move = list[0];
        for (var i = 0; i < list.length; i++) {
          cells[list[i]] = 2;
          var v = minimax(cells, 1, 1, -99, 99);
          cells[list[i]] = 0;
          if (v > best) { best = v; move = list[i]; }
        }
        return move;
      }
      function near(cells, idx) {
        var r0 = Math.floor(idx / N), c0 = idx % N;
        for (var dr = -2; dr <= 2; dr++) for (var dc = -2; dc <= 2; dc++) { if ((dr || dc) && at(cells, r0 + dr, c0 + dc) > 0) return true; }
        return false;
      }
      function scoreCell(cells, idx, player) {
        var r0 = Math.floor(idx / N), c0 = idx % N, total = 0;
        for (var d = 0; d < 4; d++) {
          var dc = DIRS[d][0], dr = DIRS[d][1], count = 1, open = 0, k = 1;
          while (at(cells, r0 - dr * k, c0 - dc * k) === player) { count++; k++; }
          if (at(cells, r0 - dr * k, c0 - dc * k) === 0) open++;
          k = 1;
          while (at(cells, r0 + dr * k, c0 + dc * k) === player) { count++; k++; }
          if (at(cells, r0 + dr * k, c0 + dc * k) === 0) open++;
          if (count >= WIN) total += 1000000;
          else if (open > 0) total += Math.pow(10, count) * (open === 2 ? 2 : 1);
        }
        return total;
      }
      function bestLarge(cells) {
        var best = -1, move = -1, any = false;
        for (var i = 0; i < cells.length; i++) {
          if (cells[i]) { any = true; continue; }
          if (!near(cells, i)) continue;
          var v = scoreCell(cells, i, 2) * 1.1 + scoreCell(cells, i, 1);
          if (v > best) { best = v; move = i; }
        }
        if (!any || move < 0) {
          var mid = Math.floor(N / 2) * N + Math.floor(N / 2);
          return cells[mid] ? empties(cells)[0] : mid;
        }
        return move;
      }
      function computerMove() {
        var list = empties(s.cells);
        if (!list.length) return;
        var move;
        if (SMALL) {
          var careless = level === 0 ? 0.55 : (level === 1 ? 0.12 : 0);
          move = K.random() < careless ? K.pick(list) : bestSmall(s.cells.slice());
        } else {
          move = bestLarge(s.cells);
          if (level === 0 && K.random() < 0.35) {
            var options = list.filter(function (i) { return near(s.cells, i); });
            if (options.length) move = K.pick(options);
          }
        }
        play(move);
      }
      function center(idx) {
        var size = BOARD.size / N;
        return { x: BOARD.x + (idx % N + 0.5) * size, y: BOARD.y + (Math.floor(idx / N) + 0.5) * size };
      }
      function cellAt(x, y) {
        var size = BOARD.size / N;
        var c = Math.floor((x - BOARD.x) / size), r = Math.floor((y - BOARD.y) / size);
        return r < 0 || c < 0 || r >= N || c >= N ? -1 : r * N + c;
      }
      K.onPointer = function (type, x, y) {
        if (type !== 'down' || !K.running || !s || s.over) return;
        if (!twoPlayers && s.turn === 2) return;
        var i = cellAt(x, y);
        if (i >= 0) { s.cursor = i; play(i); }
      };
      K.onPress = function (name) {
        if (!K.running || !s || s.over) return;
        s.showCursor = true;
        var r = Math.floor(s.cursor / N), c = s.cursor % N;
        if (name === 'left') c = (c + N - 1) % N;
        else if (name === 'right') c = (c + 1) % N;
        else if (name === 'up') r = (r + N - 1) % N;
        else if (name === 'down') r = (r + 1) % N;
        else if (name === 'action') { if (twoPlayers || s.turn === 1) play(s.cursor); return; }
        else return;
        s.cursor = r * N + c;
      };
      function update(dt) {
        if (!K.running || !s) return;
        if (s.over) {
          s.endIn -= dt;
          if (s.endIn <= 0 && !s.reported) { s.reported = true; report(); }
          return;
        }
        if (!twoPlayers && s.turn === 2) { s.think -= dt; if (s.think <= 0) computerMove(); }
      }
      function drawMark(p, cx, cy, size, alpha) {
        ctx.globalAlpha = alpha === undefined ? 1 : alpha;
        if (N > 3) {
          var g = ctx.createRadialGradient(cx - size * 0.15, cy - size * 0.15, size * 0.05, cx, cy, size * 0.45);
          if (p === 1) { g.addColorStop(0, '#6b7280'); g.addColorStop(1, '#0b0f19'); } else { g.addColorStop(0, '#ffffff'); g.addColorStop(1, '#cbd5e1'); }
          ctx.fillStyle = g;
          ctx.beginPath(); ctx.arc(cx, cy, size * 0.42, 0, Math.PI * 2); ctx.fill();
        } else if (p === 1) {
          var xc = K.color('player', '#22d3ee'), d = size * 0.28;
          K.glow(ctx, xc, 16);
          ctx.strokeStyle = xc; ctx.lineWidth = size * 0.11; ctx.lineCap = 'round';
          ctx.beginPath(); ctx.moveTo(cx - d, cy - d); ctx.lineTo(cx + d, cy + d); ctx.moveTo(cx + d, cy - d); ctx.lineTo(cx - d, cy + d); ctx.stroke();
          K.noGlow(ctx);
        } else {
          var oc = K.color('enemy', '#fbbf24');
          K.glow(ctx, oc, 16);
          ctx.strokeStyle = oc; ctx.lineWidth = size * 0.11;
          ctx.beginPath(); ctx.arc(cx, cy, size * 0.3, 0, Math.PI * 2); ctx.stroke();
          K.noGlow(ctx);
        }
        ctx.globalAlpha = 1;
      }
      function render() {
        ctx.fillStyle = K.color('background', N > 3 ? '#17130d' : '#0f172a');
        ctx.fillRect(0, 0, W, H);
        if (!s) return;
        var size = BOARD.size / N, i;
        if (N > 3) {
          ctx.fillStyle = K.color('board', '#c9a46a');
          K.roundRect(ctx, BOARD.x - 12, BOARD.y - 12, BOARD.size + 24, BOARD.size + 24, 12); ctx.fill();
          ctx.strokeStyle = 'rgba(60, 40, 20, 0.75)'; ctx.lineWidth = 1.5;
          for (i = 0; i <= N; i++) {
            ctx.beginPath(); ctx.moveTo(BOARD.x + i * size, BOARD.y); ctx.lineTo(BOARD.x + i * size, BOARD.y + BOARD.size); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(BOARD.x, BOARD.y + i * size); ctx.lineTo(BOARD.x + BOARD.size, BOARD.y + i * size); ctx.stroke();
          }
        } else {
          ctx.strokeStyle = K.color('grid', 'rgba(148, 163, 184, 0.55)'); ctx.lineWidth = 5; ctx.lineCap = 'round';
          for (i = 1; i < N; i++) {
            ctx.beginPath(); ctx.moveTo(BOARD.x + i * size, BOARD.y + 10); ctx.lineTo(BOARD.x + i * size, BOARD.y + BOARD.size - 10); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(BOARD.x + 10, BOARD.y + i * size); ctx.lineTo(BOARD.x + BOARD.size - 10, BOARD.y + i * size); ctx.stroke();
          }
        }
        for (i = 0; i < s.cells.length; i++) {
          if (!s.cells[i]) continue;
          var c = center(i);
          drawMark(s.cells[i], c.x, c.y, size);
          if (i === s.last && N > 3) { ctx.fillStyle = '#ef4444'; ctx.beginPath(); ctx.arc(c.x, c.y, size * 0.08, 0, Math.PI * 2); ctx.fill(); }
        }
        if (s.line) {
          var a = { x: BOARD.x + (s.line.from[1] + 0.5) * size, y: BOARD.y + (s.line.from[0] + 0.5) * size };
          var b = { x: BOARD.x + (s.line.to[1] + 0.5) * size, y: BOARD.y + (s.line.to[0] + 0.5) * size };
          ctx.strokeStyle = 'rgba(255,255,255,' + (0.6 + 0.35 * Math.sin(K.frame / 5)) + ')';
          ctx.lineWidth = Math.max(6, size * 0.09); ctx.lineCap = 'round';
          ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
        }
        if (s.showCursor && !s.over) {
          var cc = center(s.cursor);
          ctx.strokeStyle = 'rgba(255,255,255,' + (0.5 + 0.4 * Math.sin(K.frame / 6)) + ')'; ctx.lineWidth = 3;
          K.roundRect(ctx, cc.x - size / 2 + 4, cc.y - size / 2 + 4, size - 8, size - 8, 8); ctx.stroke();
        }
        var label;
        if (s.over) label = s.winner === 0 ? K.t('draw', 'Draw') : '';
        else if (twoPlayers) label = N > 3 ? (s.turn === 1 ? K.t('blackTurn', 'Black to play') : K.t('whiteTurn', 'White to play')) : (s.turn === 1 ? K.t('xTurn', 'X to play') : K.t('oTurn', 'O to play'));
        else label = s.turn === 1 ? K.t('yourTurn', 'Your move') : K.t('thinking', 'The computer is thinking…');
        var dots = s.turn === 2 && !twoPlayers && !s.over ? '.'.repeat(1 + Math.floor(K.frame / 15) % 3) : '';
        K.text(ctx, label + dots, W / 2, 44, 22, '#e2e8f0');
        K.drawParticles(ctx);
        var hud = twoPlayers ? K.t('twoPlayers', 'Two players') : K.t('streak', 'Winning streak') + ' ' + s.streak + '   ' + K.t('best', 'Best') + ' ' + K.best();
        K.hud(hud + '   ' + N + '×' + N + (WIN !== N ? ' · ' + WIN : ''));
      }
      start();
      K.flow({ start: start, intro: N > 3 ? K.t('intro5', 'Place your stones and be the first to make five in a row!')
                                          : K.t('intro', 'Tap a square to place your X.\nMake a line of three before the computer does!') });
      K.loop(update, render);
      K.expose({
        state: function () { return { cells: s.cells.slice(), turn: s.turn, winner: s.winner, over: s.over, running: !!K.running }; },
        selfTest: function () {
          var out = [], ok = true, cells, i, k;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          K.seed(5); K.begin();
          var mid = Math.floor(N / 2) * N + Math.floor(N / 2);
          check(play(mid) && s.cells[mid] === 1, 'a move places a mark');
          if (!twoPlayers) {
            K.step(40);
            check(s.cells.filter(function (v) { return v === 2; }).length === 1, 'the computer answers');
          } else {
            check(s.turn === 2, 'the turn passes to the other player');
          }
          cells = blank();
          for (k = 0; k < WIN; k++) cells[k] = 1;
          check(winnerOf(cells) === 1, WIN + ' in a row wins');
          cells = blank();
          for (k = 0; k < WIN; k++) cells[k * N + k] = 2;
          check(winnerOf(cells) === 2, 'a diagonal line wins');
          cells = blank();
          for (k = 0; k < WIN - 1; k++) cells[N + k] = 1;
          cells[N * (N - 1)] = 2;
          var block = SMALL ? bestSmall(cells.slice()) : bestLarge(cells);
          check(block === N + WIN - 1, 'the computer blocks a winning line');
          cells = blank();
          cells[0] = 1; cells[1] = 1;
          for (k = 0; k < WIN - 1; k++) cells[2 * N + k] = 2;
          var take = SMALL ? bestSmall(cells.slice()) : bestLarge(cells);
          check(take === 2 * N + WIN - 1, 'the computer takes a win');
          if (SMALL) {
            cells = [1, 2, 1, 1, 2, 2, 2, 1, 1];
            check(winnerOf(cells) === 0 && full(cells), 'a full board without a line is a draw');
          }
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let merge = #"""
    /* Merge Tiles — slide the tiles, join equal numbers, reach the target. Made by Kyora. */
    (function () {
      'use strict';
      var K = Kit;
      var W = 520, H = 600;
      var ctx = K.setup(W, H);
      var N = Math.max(3, Math.min(8, K.num('grid', 4)));
      var TARGET = K.num('target', 0) || [1024, 2048, 4096][K.num('difficulty', 1)] || 2048;
      var FOUR = [0.05, 0.1, 0.2][K.num('difficulty', 1)] || 0.1;
      var BOARD = { x: 20, y: 70, size: 480 };
      var s;
      function blank() { var b = []; for (var i = 0; i < N * N; i++) b.push(0); return b; }
      function start() {
        s = { board: blank(), score: 0, over: false, won: false, pop: {}, moves: 0, endIn: 0 };
        spawn(); spawn();
      }
      function spawn() {
        var free = [];
        for (var i = 0; i < s.board.length; i++) { if (!s.board[i]) free.push(i); }
        if (!free.length) return -1;
        var at = K.pick(free);
        s.board[at] = K.random() < FOUR ? 4 : 2;
        s.pop[at] = { age: 0, kind: 'new' };
        return at;
      }
      /* Slide one line toward its first cell; each tile merges at most once. */
      function slide(line) {
        var vals = line.filter(function (v) { return v; }), out = [], gained = 0, merged = [];
        for (var i = 0; i < vals.length; i++) {
          if (i + 1 < vals.length && vals[i] === vals[i + 1]) { out.push(vals[i] * 2); gained += vals[i] * 2; merged.push(out.length - 1); i++; }
          else out.push(vals[i]);
        }
        while (out.length < line.length) out.push(0);
        return { line: out, gained: gained, merged: merged };
      }
      function lineCells(dir, k) {
        var out = [];
        for (var j = 0; j < N; j++) {
          if (dir === 'left') out.push(k * N + j);
          else if (dir === 'right') out.push(k * N + (N - 1 - j));
          else if (dir === 'up') out.push(j * N + k);
          else out.push((N - 1 - j) * N + k);
        }
        return out;
      }
      function move(dir) {
        if (!K.running || !s || s.over) return false;
        var changed = false, gained = 0, popped = {};
        for (var k = 0; k < N; k++) {
          var idx = lineCells(dir, k);
          var r = slide(idx.map(function (i) { return s.board[i]; }));
          for (var j = 0; j < N; j++) { if (s.board[idx[j]] !== r.line[j]) changed = true; s.board[idx[j]] = r.line[j]; }
          r.merged.forEach(function (m) { popped[idx[m]] = { age: 0, kind: 'merge' }; });
          gained += r.gained;
        }
        if (!changed) return false;
        s.score += gained; s.moves++; s.pop = popped;
        if (gained) K.sfx.coin(); else K.sfx.click();
        spawn();
        var top = Math.max.apply(null, s.board);
        if (!s.won && top >= TARGET) { s.won = true; s.over = true; s.endIn = 0.6; s.result = 'win'; K.sfx.power(); }
        else if (!canMove()) { s.over = true; s.endIn = 0.8; s.result = 'lose'; K.sfx.die(); }
        return true;
      }
      function canMove() {
        for (var i = 0; i < s.board.length; i++) {
          if (!s.board[i]) return true;
          var c = i % N;
          if (c + 1 < N && s.board[i] === s.board[i + 1]) return true;
          if (i + N < s.board.length && s.board[i] === s.board[i + N]) return true;
        }
        return false;
      }
      K.onPress = function (name) { if (name === 'left' || name === 'right' || name === 'up' || name === 'down') move(name); };
      function update(dt) {
        if (!K.running || !s) return;
        for (var key in s.pop) { if (Object.prototype.hasOwnProperty.call(s.pop, key)) s.pop[key].age += dt; }
        if (s.over) {
          s.endIn -= dt;
          if (s.endIn <= 0 && !s.reported) {
            s.reported = true;
            if (s.result === 'win') K.win(s.score, K.t('reached', 'You reached') + ' ' + TARGET);
            else K.gameOver(s.score, K.t('noMoves', 'No moves left'));
          }
        }
      }
      /* Tile colours: a cool-to-warm ramp of our own, tinted by the request's colour if it gave one. */
      var RAMP = ['#334155', '#1e40af', '#2563eb', '#0891b2', '#0d9488', '#16a34a', '#65a30d', '#ca8a04', '#ea580c', '#dc2626', '#db2777', '#9333ea', '#4f46e5'];
      function tileColor(v) {
        var step = Math.round(Math.log(v) / Math.LN2);
        var custom = K.color('tiles', null);
        if (custom && step <= 3) return custom;
        return RAMP[Math.min(RAMP.length - 1, step)];
      }
      function render() {
        ctx.fillStyle = K.color('background', '#0b1020');
        ctx.fillRect(0, 0, W, H);
        if (!s) return;
        var top = 0, i;
        for (i = 0; i < s.board.length; i++) top = Math.max(top, s.board[i]);
        var progress = Math.min(1, Math.log(Math.max(2, top)) / Math.log(TARGET));
        ctx.fillStyle = 'rgba(255,255,255,0.08)';
        K.roundRect(ctx, BOARD.x, 16, BOARD.size, 14, 7); ctx.fill();
        var bar = K.color('accent', '#36d6ff');
        K.glow(ctx, bar, 10 + 6 * Math.sin(K.frame / 12));
        ctx.fillStyle = bar;
        K.roundRect(ctx, BOARD.x, 16, Math.max(14, BOARD.size * progress), 14, 7); ctx.fill();
        K.noGlow(ctx);
        K.text(ctx, top + ' / ' + TARGET, W / 2, 49, 15, '#cbd5e1');
        ctx.fillStyle = 'rgba(255,255,255,0.06)';
        K.roundRect(ctx, BOARD.x, BOARD.y, BOARD.size, BOARD.size, 16); ctx.fill();
        var gap = 10, size = (BOARD.size - gap * (N + 1)) / N;
        for (i = 0; i < s.board.length; i++) {
          var x = BOARD.x + gap + (i % N) * (size + gap), y = BOARD.y + gap + Math.floor(i / N) * (size + gap);
          ctx.fillStyle = 'rgba(255,255,255,0.05)';
          K.roundRect(ctx, x, y, size, size, 10); ctx.fill();
          var v = s.board[i];
          if (!v) continue;
          var p = s.pop[i], scale = 1;
          if (p) scale = p.kind === 'new' ? Math.min(1, 0.4 + p.age * 6) : 1 + 0.14 * Math.max(0, 1 - p.age * 6);
          var w = size * scale, ox = x + (size - w) / 2, oy = y + (size - w) / 2;
          ctx.fillStyle = tileColor(v);
          if (v === top && top >= 64) K.glow(ctx, tileColor(v), 8 + 6 * Math.sin(K.frame / 10));
          K.roundRect(ctx, ox, oy, w, w, 10); ctx.fill();
          K.noGlow(ctx);
          var digits = String(v).length;
          K.text(ctx, String(v), x + size / 2, y + size / 2 + 1, size * (digits <= 2 ? 0.42 : digits === 3 ? 0.34 : 0.27) * scale, '#f8fafc');
        }
        K.drawParticles(ctx);
        K.hud(K.t('score', 'Score') + ' ' + s.score + '   ' + K.t('best', 'Best') + ' ' + K.best() + '   ' + K.t('target', 'Target') + ' ' + TARGET);
      }
      start();
      K.flow({ start: start, intro: K.t('intro', 'Slide the tiles with the arrow keys or a swipe.\nEqual numbers join — reach the target!') });
      K.loop(update, render);
      K.expose({
        state: function () { return { board: s.board.slice(), score: s.score, over: s.over, won: s.won, running: !!K.running }; },
        selfTest: function () {
          var out = [], ok = true, i;
          function check(c, label) { out.push((c ? '✓ ' : '✗ ') + label); if (!c) ok = false; }
          function zeros() { var a = []; for (var z = 0; z < N; z++) a.push(0); return a; }
          function set(firstRow) { s.board = firstRow.slice(); for (var r = 1; r < N; r++) s.board = s.board.concat(zeros()); }
          function row() { return s.board.slice(0, N); }
          function count() { return s.board.filter(function (v) { return v; }).length; }
          K.seed(9); K.begin();
          var r0 = zeros(); r0[0] = 2; r0[1] = 2;
          set(r0); s.score = 0;
          move('left');
          check(row()[0] === 4 && s.score === 4, 'two equal tiles join');
          check(count() === 2, 'a new tile appears after a move');
          var r1 = zeros(); for (i = 0; i < Math.min(4, N); i++) r1[i] = 2;
          set(r1);
          move('left');
          check(row()[0] === 4 && row()[1] === (N >= 4 ? 4 : 2), 'a tile joins only once per move');
          var r2 = zeros(); r2[0] = 8;
          set(r2);
          check(!move('left') && count() === 1, 'a move that changes nothing adds no tile');
          s.board = [];
          for (i = 0; i < N * N; i++) s.board.push((Math.floor(i / N) + i % N) % 2 ? 2 : 4);
          check(!canMove(), 'a full board without pairs has no moves');
          var r3 = zeros(); r3[0] = TARGET / 2; r3[1] = TARGET / 2;
          set(r3); s.over = false; s.won = false;
          move('left');
          K.step(60);
          check(s.won && !K.running, 'reaching ' + TARGET + ' wins');
          return { ok: ok, details: out };
        }
      });
    })();
    """#

    public static let blocks = #"""
    /* Block Drop — turn and fit the falling pieces, clear full rows. Made by Kyora. */
    (function () {
      'use strict';
      var K = Kit;
      var COLS = 10, ROWS = 20, CELL = 28;
      var W = 480, H = 600, BX = 20, BY = 20;
      var ctx = K.setup(W, H);
      var SHAPES = {
        I: [[0, 1], [1, 1], [2, 1], [3, 1]], O: [[1, 0], [2, 0], [1, 1], [2, 1]], T: [[1, 0], [0, 1], [1, 1], [2, 1]],
        S: [[1, 0], [2, 0], [0, 1], [1, 1]], Z: [[0, 0], [1, 0], [1, 1], [2, 1]], J: [[0, 0], [0, 1], [1, 1], [2, 1]], L: [[2, 0], [0, 1], [1, 1], [2, 1]]
      };
      var NAMES = ['I', 'O', 'T', 'S', 'Z', 'J', 'L'];
      var OWN = { I: '#38bdf8', O: '#f472b6', T: '#34d399', S: '#fbbf24', Z: '#818cf8', J: '#fb7185', L: '#a3e635' };
      var s, bag = [];
      function color(name) {
        var base = K.color('blocks', null);
        if (!base) return OWN[name];
        var shade = [1, 0.85, 0.7, 1.15, 0.95, 0.78, 1.08][NAMES.indexOf(name)];
        var n = parseInt(base.slice(1), 16), r = Math.min(255, ((n >> 16) & 255) * shade), g = Math.min(255, ((n >> 8) & 255) * shade), b = Math.min(255, (n & 255) * shade);
        return 'rgb(' + Math.round(r) + ',' + Math.round(g) + ',' + Math.round(b) + ')';
      }
      function nextName() {
        if (!bag.length) {
          bag = NAMES.slice();
          for (var i = bag.length - 1; i > 0; i--) { var j = Math.floor(K.random() * (i + 1)); var t = bag[i]; bag[i] = bag[j]; bag[j] = t; }
        }
        return bag.pop();
      }
      function make(name) { return { name: name, cells: SHAPES[name].map(function (c) { return c.slice(); }), x: 3, y: 0, box: name === 'I' || name === 'O' ? 4 : 3 }; }
      function emptyBoard() { var b = []; for (var r = 0; r < ROWS; r++) { var row = []; for (var c = 0; c < COLS; c++) row.push(null); b.push(row); } return b; }
      function start() {
        bag = [];
        var first = 1 + (K.num('difficulty', 1) === 2 ? 3 : 0);
        s = { board: emptyBoard(), piece: null, next: nextName(), score: 0, lines: 0, level: first, startLevel: first, fall: 0, over: false,
              flash: [], flashT: 0, time: 0, limit: K.num('time', 0), goal: K.num('target', 0), held: { left: 0, right: 0 }, rep: 0, drag: null };
        spawn();
      }
      function fits(cells, x, y) {
        for (var i = 0; i < cells.length; i++) {
          var cx = x + cells[i][0], cy = y + cells[i][1];
          if (cx < 0 || cx >= COLS || cy >= ROWS) return false;
          if (cy >= 0 && s.board[cy][cx]) return false;
        }
        return true;
      }
      function spawn() {
        var p = make(s.next);
        s.next = nextName();
        p.x = Math.floor((COLS - p.box) / 2);
        p.y = p.name === 'I' ? -1 : 0;
        s.piece = p; s.fall = 0;
        if (!fits(p.cells, p.x, p.y)) { s.over = true; s.endIn = 0.6; s.result = 'lose'; K.sfx.die(); return false; }
        return true;
      }
      function shift(dx) {
        var p = s.piece;
        if (p && !s.over && fits(p.cells, p.x + dx, p.y)) { p.x += dx; K.sfx.click(); return true; }
        return false;
      }
      function rotate() {
        var p = s.piece;
        if (!p || s.over || p.name === 'O') return false;
        var n = p.box, turned = p.cells.map(function (c) { return [n - 1 - c[1], c[0]]; });
        var kicks = [[0, 0], [-1, 0], [1, 0], [-2, 0], [2, 0], [0, -1]];
        for (var i = 0; i < kicks.length; i++) {
          if (fits(turned, p.x + kicks[i][0], p.y + kicks[i][1])) { p.cells = turned; p.x += kicks[i][0]; p.y += kicks[i][1]; K.sfx.bounce(); return true; }
        }
        return false;
      }
      function drop() { var p = s.piece; if (p && fits(p.cells, p.x, p.y + 1)) { p.y++; return true; } return false; }
      function hardDrop() {
        if (!s.piece || s.over) return;
        var n = 0;
        while (drop()) n++;
        s.score += n * 2;
        settle();
      }
      function settle() {
        var p = s.piece;
        if (!p) return;
        var above = false, tint = color(p.name);
        p.cells.forEach(function (c) { var x = p.x + c[0], y = p.y + c[1]; if (y < 0) above = true; else s.board[y][x] = tint; });
        s.piece = null;
        if (above) { s.over = true; s.endIn = 0.6; s.result = 'lose'; K.sfx.die(); return; }
        var full = [];
        for (var r = 0; r < ROWS; r++) { if (s.board[r].every(function (v) { return !!v; })) full.push(r); }
        if (full.length) {
          full.forEach(function (row) {
            s.board.splice(row, 1);
            var fresh = []; for (var c = 0; c < COLS; c++) fresh.push(null);
            s.board.unshift(fresh);
          });
          s.score += [0, 100, 300, 500, 800][full.length] * s.level;
          s.lines += full.length;
          s.flash = full; s.flashT = 0.3;
          K.sfx.coin();
          K.burst(BX + COLS * CELL / 2, BY + full[full.length - 1] * CELL, '#ffffff', 22);
          var level = s.startLevel + Math.floor(s.lines / 10);
          if (level > s.level && K.feature('levels', true)) { s.level = level; K.sfx.power(); }
          if (s.goal > 0 && s.lines >= s.goal) { s.over = true; s.endIn = 0.5; s.result = 'win'; return; }
        }
        spawn();
      }
      K.onPointer = function (type, x, y) {
        if (!K.running || !s || s.over) return;
        if (type === 'down') { s.drag = { x0: x, y0: y, lastX: x, moved: false }; return; }
        if (!s.drag) return;
        if (type === 'move') {
          while (x - s.drag.lastX >= CELL) { shift(1); s.drag.lastX += CELL; s.drag.moved = true; }
          while (s.drag.lastX - x >= CELL) { shift(-1); s.drag.lastX -= CELL; s.drag.moved = true; }
          if (Math.abs(y - s.drag.y0) > 24) s.drag.moved = true;
        } else if (type === 'up') {
          var dy = y - s.drag.y0, dx = x - s.drag.x0;
          if (dy > 70 && Math.abs(dy) > Math.abs(dx)) hardDrop();
          else if (!s.drag.moved || (dy < -50 && Math.abs(dy) > Math.abs(dx))) rotate();
          s.drag = null;
        }
      };
      K.onPress = function (name) {
        if (!K.running || !s || s.over || s.drag) return;
        if (name === 'left') { shift(-1); s.held.left = 0; }
        else if (name === 'right') { shift(1); s.held.right = 0; }
        else if (name === 'up' || name === 'action2') rotate();
        else if (name === 'action') hardDrop();
      };
      function update(dt) {
        if (!K.running || !s) return;
        if (s.flashT > 0) s.flashT -= dt;
        if (s.over) {
          s.endIn -= dt;
          if (s.endIn <= 0 && !s.reported) {
            s.reported = true;
            var lines = K.t('lines', 'Lines') + ': ' + s.lines;
            if (s.result === 'win') K.win(s.score, lines);
            else K.gameOver(s.score, s.result === 'time' ? K.t('timeUp', "Time's up") + ' · ' + lines : lines);
          }
          return;
        }
        s.time += dt;
        if (s.limit > 0 && s.time >= s.limit) { s.over = true; s.endIn = 0.1; s.result = 'time'; return; }
        ['left', 'right'].forEach(function (k) {
          if (K.keys[k]) {
            s.held[k] += dt;
            if (s.held[k] > 0.18) { s.rep += dt; if (s.rep > 0.06) { s.rep = 0; shift(k === 'left' ? -1 : 1); } }
          } else s.held[k] = 0;
        });
        if (!s.piece) return;
        var interval = Math.max(0.05, 0.8 * Math.pow(0.85, s.level - 1)) / K.speed;
        if (K.keys.down) interval = Math.min(interval, 0.045);
        s.fall += dt;
        if (s.fall >= interval) {
          s.fall = 0;
          if (drop()) { if (K.keys.down) s.score += 1; }
          else settle();
        }
      }
      function block(x, y, tint, alpha) {
        ctx.globalAlpha = alpha === undefined ? 1 : alpha;
        ctx.fillStyle = tint;
        K.roundRect(ctx, x + 1.5, y + 1.5, CELL - 3, CELL - 3, 6); ctx.fill();
        ctx.fillStyle = 'rgba(255,255,255,0.22)';
        K.roundRect(ctx, x + 5, y + 4, CELL - 10, 5, 2.5); ctx.fill();
        ctx.globalAlpha = 1;
      }
      function render() {
        ctx.fillStyle = K.color('background', '#0b1020');
        ctx.fillRect(0, 0, W, H);
        if (!s) return;
        ctx.fillStyle = 'rgba(255,255,255,0.04)';
        K.roundRect(ctx, BX - 6, BY - 6, COLS * CELL + 12, ROWS * CELL + 12, 10); ctx.fill();
        ctx.strokeStyle = 'rgba(255,255,255,0.05)'; ctx.lineWidth = 1;
        for (var gx = 1; gx < COLS; gx++) { ctx.beginPath(); ctx.moveTo(BX + gx * CELL, BY); ctx.lineTo(BX + gx * CELL, BY + ROWS * CELL); ctx.stroke(); }
        for (var gy = 1; gy < ROWS; gy++) { ctx.beginPath(); ctx.moveTo(BX, BY + gy * CELL); ctx.lineTo(BX + COLS * CELL, BY + gy * CELL); ctx.stroke(); }
        for (var r = 0; r < ROWS; r++) for (var c = 0; c < COLS; c++) { if (s.board[r][c]) block(BX + c * CELL, BY + r * CELL, s.board[r][c]); }
        if (s.flashT > 0) {
          ctx.fillStyle = 'rgba(255,255,255,' + Math.min(0.8, s.flashT * 3) + ')';
          s.flash.forEach(function (row) { ctx.fillRect(BX, BY + row * CELL, COLS * CELL, CELL); });
        }
        var p = s.piece;
        if (p) {
          var gyy = p.y;
          while (fits(p.cells, p.x, gyy + 1)) gyy++;
          var tint = color(p.name);
          p.cells.forEach(function (cc) { if (gyy + cc[1] >= 0) block(BX + (p.x + cc[0]) * CELL, BY + (gyy + cc[1]) * CELL, tint, 0.22); });
          K.glow(ctx, tint, 10);
          p.cells.forEach(function (cc) { if (p.y + cc[1] >= 0) block(BX + (p.x + cc[0]) * CELL, BY + (p.y + cc[1]) * CELL, tint); });
          K.noGlow(ctx);
        }
        var px = BX + COLS * CELL + 24;
        K.text(ctx, K.t('next', 'Next'), px + 64, 40, 16, '#94a3b8');
        var nxt = make(s.next), small = 22;
        nxt.cells.forEach(function (cc) {
          ctx.fillStyle = color(nxt.name);
          K.roundRect(ctx, px + 20 + cc[0] * small, 62 + cc[1] * small, small - 3, small - 3, 5); ctx.fill();
        });
        var rows = [[K.t('score', 'Score'), s.score], [K.t('lines', 'Lines'), s.lines], [K.t('level', 'Level'), s.level], [K.t('best', 'Best'), K.best()]];
        rows.forEach(function (item, i) {
          K.text(ctx, String(item[0]), px + 64, 170 + i * 64, 14, '#94a3b8');
          K.text(ctx, String(item[1]), px + 64, 194 + i * 64, 22, '#e2e8f0');
        });
        if (s.limit > 0) K.text(ctx, '⏱ ' + Math.max(0, Math.ceil(s.limit - s.time)), px + 64, 440, 22, '#fbbf24');
        K.drawParticles(ctx);
        K.hud(K.t('score', 'Score') + ' ' + s.score + '   ' + K.t('lines', 'Lines') + ' ' + s.lines + '   ' + K.t('level', 'Level') + ' ' + s.level);
      }
      start();
      K.flow({ start: start, intro: K.t('intro', 'Turn and move the falling pieces to fill whole rows.\nFull rows disappear — keep the stack low!') });
      K.loop(update, render);
      K.expose({
        state: function () { return { score: s.score, lines: s.lines, level: s.level, over: s.over, running: !!K.running }; },
        selfTest: function () {
          var out = [], ok = true, r, c;
          function check(cond, label) { out.push((cond ? '✓ ' : '✗ ') + label); if (!cond) ok = false; }
          K.seed(3); K.begin();
          var y0 = s.piece.y;
          K.step(120);
          check(s.piece && s.piece.y > y0, 'pieces fall');
          var x0 = s.piece.x;
          K.press('left'); K.release('left');
          check(s.piece.x === x0 - 1, 'a piece moves sideways');
          s.piece = make('T'); s.piece.x = 4; s.piece.y = 5;
          var before = JSON.stringify(s.piece.cells);
          rotate();
          check(JSON.stringify(s.piece.cells) !== before, 'a piece turns');
          s.board = emptyBoard();
          for (c = 4; c < COLS; c++) s.board[ROWS - 1][c] = '#888888';
          s.piece = make('I'); s.piece.x = 0; s.piece.y = ROWS - 2;
          var lines = s.lines, score = s.score;
          hardDrop();
          check(s.lines === lines + 1 && s.score > score, 'a full row clears and scores');
          check(s.board[ROWS - 1].every(function (v) { return !v; }), 'the cleared row is gone');
          for (r = 0; r < ROWS; r++) for (c = 0; c < COLS; c++) s.board[r][c] = c % 2 ? '#555555' : null;
          s.piece = null;
          spawn();
          K.step(60);
          check(s.over && !K.running, 'the game ends when the pieces reach the top');
          return { ok: ok, details: out };
        }
      });
    })();
    """#
}
