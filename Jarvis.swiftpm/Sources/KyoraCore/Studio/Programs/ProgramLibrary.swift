import Foundation

/// A generated product: its files and what of the request it covers.
public struct ProgramBuild {
    public var files: [String: String]
    public var entry: String
    public var title: String
    public var template: String
    public var kind: String
    public var handled: [String]
    public var unhandled: [String]
    public var howTo: String

    public init(files: [String: String], entry: String, title: String, template: String, kind: String, handled: [String], unhandled: [String], howTo: String) {
        self.files = files
        self.entry = entry
        self.title = title
        self.template = template
        self.kind = kind
        self.handled = handled
        self.unhandled = unhandled
        self.howTo = howTo
    }
}

public struct TemplateInfo {
    public let id: String
    public let kind: String
    public let nameEN: String
    public let nameKO: String
    /// Request features this template implements (beyond the ones every product has).
    public let features: Set<String>
    /// On-screen buttons for touch screens (games).
    public let pad: [String]
    public let controlsEN: String
    public let controlsKO: String
    public let defaults: [String: Double]

    public init(id: String, kind: String, nameEN: String, nameKO: String, features: Set<String>, pad: [String], controlsEN: String, controlsKO: String, defaults: [String: Double]) {
        self.id = id
        self.kind = kind
        self.nameEN = nameEN
        self.nameKO = nameKO
        self.features = features
        self.pad = pad
        self.controlsEN = controlsEN
        self.controlsKO = controlsKO
        self.defaults = defaults
    }
}

/// Tested, parametric templates that turn a brief into a working product without a language
/// model. Each honours colours, speed, lives, levels, timers, sound and the other options it lists,
/// and exposes `window.__game.selfTest()` (games) or `window.__app.selfTest()` (apps) for verification.
public enum ProgramLibrary {
    /// Every product has these (kit or page features).
    public static let universal: Set<String> = ["sound", "highscore", "score", "pause", "touch", "fullscreen", "darkmode", "menu", "animation",
                                         "responsive", "particles"]

    public static let catalog: [TemplateInfo] = [
        TemplateInfo(id: "snake", kind: "game", nameEN: "Snake", nameKO: "스네이크", features: ["levels", "lives", "timer", "powerups", "enemies", "music"],
                     pad: ["left", "up", "down", "right"], controlsEN: "Arrow keys / WASD or swipe to steer · P pause",
                     controlsKO: "방향키 / WASD 또는 스와이프로 조종 · P 일시정지", defaults: ["grid": 20, "lives": 1]),
        TemplateInfo(id: "breakout", kind: "game", nameEN: "Brick Breaker", nameKO: "벽돌깨기", features: ["levels", "lives", "powerups", "music"],
                     pad: ["left", "action", "right"], controlsEN: "← → or drag to move · Space / tap to launch · P pause",
                     controlsKO: "← → 또는 드래그로 이동 · 스페이스 / 탭으로 발사 · P 일시정지", defaults: ["lives": 3]),
        TemplateInfo(id: "pong", kind: "game", nameEN: "Paddle Duel", nameKO: "패들 대결", features: ["twoplayer", "ai", "difficulty", "music"],
                     pad: ["up", "down"], controlsEN: "↑ ↓ or drag · two players: W/S and ↑/↓", controlsKO: "↑ ↓ 또는 드래그 · 2인용: W/S 와 ↑/↓",
                     defaults: ["target": 7]),
        TemplateInfo(id: "hopper", kind: "game", nameEN: "Sky Hopper", nameKO: "스카이 호퍼", features: ["lives", "powerups", "difficulty", "music"],
                     pad: ["action"], controlsEN: "Space, click or tap to flap", controlsKO: "스페이스, 클릭 또는 탭으로 날갯짓", defaults: ["lives": 1]),
        TemplateInfo(id: "shooter", kind: "game", nameEN: "Star Defender", nameKO: "스타 디펜더",
                     features: ["levels", "lives", "powerups", "boss", "enemies", "difficulty", "music"],
                     pad: ["left", "action", "right"], controlsEN: "← → or drag to move · hold Space or touch to fire · P pause",
                     controlsKO: "← → 또는 드래그로 이동 · 스페이스를 누르거나 화면을 눌러 발사 · P 일시정지", defaults: ["lives": 3]),
        TemplateInfo(id: "runner", kind: "game", nameEN: "Dash Runner", nameKO: "대시 러너", features: ["lives", "powerups", "enemies", "music"],
                     pad: ["down", "action"], controlsEN: "Space, ↑ or tap to jump · ↓ to duck · P pause",
                     controlsKO: "스페이스, ↑ 또는 탭으로 점프 · ↓ 로 숙이기 · P 일시정지", defaults: ["lives": 1]),
        TemplateInfo(id: "dodge", kind: "game", nameEN: "Star Dodge", nameKO: "스타 닷지", features: ["lives", "timer", "enemies", "music"],
                     pad: ["left", "right"], controlsEN: "← → or drag to move · P pause", controlsKO: "← → 또는 드래그로 이동 · P 일시정지",
                     defaults: ["lives": 3]),
        TemplateInfo(id: "platformer", kind: "game", nameEN: "Pixel Quest", nameKO: "픽셀 퀘스트", features: ["levels", "lives", "enemies", "music"],
                     pad: ["left", "right", "action"], controlsEN: "← → to run · Space / ↑ to jump (hold for higher) · P pause",
                     controlsKO: "← → 로 달리기 · 스페이스 / ↑ 로 점프 (길게 누르면 더 높이) · P 일시정지", defaults: ["lives": 3, "levels": 3]),
        TemplateInfo(id: "memory", kind: "game", nameEN: "Memory Match", nameKO: "기억력 카드", features: ["timer", "lives", "difficulty"],
                     pad: [], controlsEN: "Tap two cards to turn them over · arrow keys and Space work too · P pause",
                     controlsKO: "카드 두 장을 눌러 뒤집으세요 · 방향키와 스페이스도 됩니다 · P 일시정지", defaults: [:]),
        TemplateInfo(id: "tictactoe", kind: "game", nameEN: "Tic-Tac-Toe", nameKO: "틱택토", features: ["twoplayer", "ai", "difficulty"],
                     pad: [], controlsEN: "Tap a square to play · arrow keys and Space work too",
                     controlsKO: "칸을 눌러 두세요 · 방향키와 스페이스도 됩니다", defaults: [:]),
        TemplateInfo(id: "merge", kind: "game", nameEN: "Merge Tiles", nameKO: "숫자 합치기", features: ["difficulty"],
                     pad: ["left", "up", "down", "right"], controlsEN: "Arrow keys / WASD or swipe to slide the tiles",
                     controlsKO: "방향키 / WASD 또는 스와이프로 타일을 미세요", defaults: ["grid": 4]),
        TemplateInfo(id: "blocks", kind: "game", nameEN: "Block Drop", nameKO: "블록 드롭", features: ["levels", "timer", "difficulty", "music"],
                     pad: ["left", "up", "down", "right", "action"],
                     controlsEN: "← → move · ↑ turn · ↓ drop faster · Space drop · tap to turn, swipe down to drop · P pause",
                     controlsKO: "← → 이동 · ↑ 회전 · ↓ 빨리 내리기 · 스페이스 바로 내리기 · 탭하면 회전, 아래로 스와이프하면 내리기 · P 일시정지", defaults: [:]),
        TemplateInfo(id: "todo", kind: "app", nameEN: "To-Do List", nameKO: "할 일 목록", features: ["save", "search", "categories", "export"],
                     pad: [], controlsEN: "Type a task and press Enter · tick it when done · ☆ marks it important",
                     controlsKO: "할 일을 입력하고 Enter · 끝나면 체크 · ☆로 중요 표시", defaults: [:]),
        TemplateInfo(id: "calculator", kind: "app", nameEN: "Calculator", nameKO: "계산기", features: ["history", "save"],
                     pad: [], controlsEN: "Tap the keys or type · Enter = · Esc clears", controlsKO: "버튼을 누르거나 키보드로 입력 · Enter는 = · Esc는 지우기",
                     defaults: [:]),
        TemplateInfo(id: "timer", kind: "app", nameEN: "Timer", nameKO: "타이머", features: ["timer", "sound", "save"],
                     pad: [], controlsEN: "Countdown, stopwatch with laps, and a focus timer", controlsKO: "타이머, 랩 기록 스톱워치, 뽀모도로 집중 타이머",
                     defaults: [:]),
        TemplateInfo(id: "notes", kind: "app", nameEN: "Notes", nameKO: "메모장", features: ["save", "search", "export"],
                     pad: [], controlsEN: "New note · write · search · save as a text file", controlsKO: "새 메모 · 쓰기 · 검색 · 텍스트 파일로 저장",
                     defaults: [:]),
    ]

    /// "Five in a row" / "gomoku" / "오목": the tic-tac-toe template on a 15 × 15 board.
    public static func isFiveInARow(_ request: String) -> Bool {
        let lower = request.lowercased()
        return ["five in a row", "connect five", "gomoku", "오목", "5목"].contains { lower.contains($0) }
    }

    public static func info(_ id: String) -> TemplateInfo? { catalog.first { $0.id == id } }

    /// Can a template build this request? (Web products only; other languages go to the coding agent.)
    public static func canBuild(_ b: ProgramBrief) -> Bool {
        guard let t = b.template, info(t) != nil else { return false }
        return ["web", "javascript", "html"].contains(b.language) || (b.language == "python" && pythonTemplates.contains(t))
    }

    public static let pythonTemplates: Set<String> = []

    public static func build(_ b: ProgramBrief) -> ProgramBuild? {
        guard canBuild(b), let t = b.template, let info = info(t) else { return nil }
        let title = b.title ?? defaultTitle(info, b)
        var files: [String: String] = [:]
        switch info.kind {
        case "game":
            guard let code = gameCode(t) else { return nil }
            files["/index.html"] = JarvisGameKit.html(title: title, korean: b.korean, controls: b.korean ? info.controlsKO : info.controlsEN, pad: info.pad)
            files["/style.css"] = JarvisGameKit.css
            files["/kit.js"] = JarvisGameKit.js
            files["/config.js"] = config(b, info: info, title: title)
            files["/game.js"] = code
        case "app":
            guard let code = appCode(t) else { return nil }
            files["/index.html"] = JarvisAppKit.html(title: title, korean: b.korean)
            files["/style.css"] = JarvisAppKit.css
            files["/appkit.js"] = JarvisAppKit.js
            files["/config.js"] = config(b, info: info, title: title)
            files["/app.js"] = code
        default:
            return nil
        }
        let requested = b.features.filter { !universal.contains($0) }
        let handled = b.features.filter { universal.contains($0) || info.features.contains($0) }
        let unhandled = requested.filter { !info.features.contains($0) }
        files["/README.md"] = readme(info, b, title: title, handled: handled, unhandled: unhandled)
        return ProgramBuild(files: files, entry: "/index.html", title: title, template: t, kind: info.kind, handled: handled, unhandled: unhandled,
                            howTo: b.korean ? info.controlsKO : info.controlsEN)
    }

    public static func gameCode(_ id: String) -> String? {
        switch id {
        case "snake": return GamesOne.snake
        case "breakout": return GamesOne.breakout
        case "pong": return GamesOne.pong
        case "hopper": return GamesOne.hopper
        case "shooter": return GamesTwo.shooter
        case "runner": return GamesTwo.runner
        case "dodge": return GamesTwo.dodge
        case "platformer": return GamesTwo.platformer
        case "memory": return GamesThree.memory
        case "tictactoe": return GamesThree.tictactoe
        case "merge": return GamesThree.merge
        case "blocks": return GamesThree.blocks
        default: return nil
        }
    }

    public static func appCode(_ id: String) -> String? {
        switch id {
        case "todo": return AppsOne.todo
        case "calculator": return AppsOne.calculator
        case "timer": return AppsOne.timer
        case "notes": return AppsOne.notes
        default: return nil
        }
    }

    public static func defaultTitle(_ info: TemplateInfo, _ b: ProgramBrief) -> String {
        if let subject = b.subject, info.kind == "website" { return subject.prefix(1).uppercased() + subject.dropFirst() }
        if info.id == "tictactoe" && isFiveInARow(b.request) { return b.korean ? "오목" : "Five in a Row" }
        return b.korean ? info.nameKO : info.nameEN
    }

    // MARK: Configuration

    public static let hex: [String: String] = [
        "red": "#ef4444", "orange": "#f97316", "yellow": "#facc15", "lime": "#84cc16", "green": "#22c55e", "darkgreen": "#15803d",
        "teal": "#14b8a6", "cyan": "#22d3ee", "blue": "#3b82f6", "navy": "#1e3a8a", "purple": "#a855f7", "pink": "#ec4899",
        "maroon": "#7f1d1d", "white": "#f8fafc", "beige": "#f5e6c8", "brown": "#92400e", "black": "#111827", "gray": "#9ca3af",
        "darkgray": "#374151", "silver": "#cbd5e1", "gold": "#fbbf24",
    ]

    public static func theme(_ b: ProgramBrief) -> String {
        for (style, theme) in [("neon", "neon"), ("retro", "retro"), ("pixel", "retro"), ("pastel", "pastel"), ("cute", "pastel"), ("light", "light")] where b.styles.contains(style) {
            return theme
        }
        return "dark"
    }

    /// config.js: everything the request decided, read by the template at run time.
    public static func config(_ b: ProgramBrief, info: TemplateInfo, title: String) -> String {
        var pairs: [DataPair] = []
        func put(_ k: String, _ v: DataValue) { pairs.append(DataPair(key: k, value: v)) }
        let slug = String(title.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(24).map(Character.init))
        put("id", .string(info.id + "-" + (slug.isEmpty ? "app" : slug)))
        put("title", .string(title))
        put("lang", .string(b.korean ? "ko" : "en"))
        put("theme", .string(theme(b)))
        put("pixel", .bool(b.styles.contains("pixel") || b.styles.contains("retro")))
        put("glow", .bool(b.styles.contains("neon") || b.styles.contains("futuristic")))
        let speed = b.numbers["speed"] ?? 1
        put("speed", .double((speed * 100).rounded() / 100))
        put("difficulty", .int(Int(b.numbers["difficulty"] ?? 1)))
        var defaults = info.defaults
        if info.id == "tictactoe" && isFiveInARow(b.request) { defaults["grid"] = 15; defaults["win"] = 5 }
        for key in ["lives", "levels", "time", "grid", "target", "items", "win", "players"] {
            if let v = b.numbers[key] ?? defaults[key] { put(key, .int(Int(v))) }
        }
        if b.request.lowercased().contains("wrap") || b.request.lowercased().contains("no walls") || b.request.contains("벽 없") { put("wrap", .bool(true)) }
        let lower = b.request.lowercased()
        if info.id == "calculator" && ["scientific", "engineering", "trig", "공학", "과학", "삼각함수"].contains(where: { lower.contains($0) }) {
            put("scientific", .bool(true))
        }
        if info.id == "timer" {
            if ["pomodoro", "focus timer", "뽀모도로", "집중 타이머"].contains(where: { lower.contains($0) }) { put("mode", .string("pomodoro")) }
            else if ["stopwatch", "stop watch", "lap", "스톱워치", "초시계"].contains(where: { lower.contains($0) }) { put("mode", .string("stopwatch")) }
        }
        var colors: [DataPair] = []
        for (role, key) in b.colors.sorted(by: { $0.key < $1.key }) {
            guard let h = hex[key] else { continue }
            // "a red snake game": the main colour goes to the main thing of the template.
            let mapped = role == "main" ? mainRole(info.id) : role
            colors.append(DataPair(key: mapped, value: .string(h)))
            if role == "main" { colors.append(DataPair(key: "accent", value: .string(h))) }
        }
        put("colors", .object(colors))
        var features: [DataPair] = []
        let defaultsOn: [String] = ["sound", "highscore", "pause", "particles", "levels"]
        for f in defaultsOn where !b.excluded.contains(f) { features.append(DataPair(key: f, value: .bool(true))) }
        for f in b.features where !defaultsOn.contains(f) { features.append(DataPair(key: f, value: .bool(true))) }
        for f in b.excluded { features.append(DataPair(key: f, value: .bool(false))) }
        put("features", .object(features))
        put("strings", .object(strings(info, b).map { DataPair(key: $0.0, value: .string($0.1)) }))
        return "/* Settings from your request — edit freely, the game reads them at start. */\nwindow.CONFIG = " + JSONWriter.write(.object(pairs)).trimmingCharacters(in: .newlines) + ";\n"
    }

    public static func mainRole(_ template: String) -> String {
        switch template {
        case "snake": return "snake"
        case "breakout", "pong": return "paddle"
        case "hopper", "shooter", "runner", "dodge", "platformer": return "player"
        case "blocks": return "blocks"
        case "memory": return "cards"
        case "tictactoe": return "player"
        case "merge": return "tiles"
        default: return "accent"
        }
    }

    public static func strings(_ info: TemplateInfo, _ b: ProgramBrief) -> [(String, String)] {
        if !b.korean {
            return [("controls", info.controlsEN)]
        }
        var s: [(String, String)] = [
            ("start", "시작"), ("again", "다시 하기"), ("gameOver", "게임 오버"), ("score", "점수"), ("best", "최고"), ("newRecord", "신기록!"),
            ("paused", "일시정지"), ("pausedHint", "P를 누르거나 탭하면 계속합니다"), ("resume", "계속"), ("youWin", "승리!"), ("level", "레벨"),
            ("lives", "목숨"), ("time", "시간"), ("timeUp", "시간 종료"), ("launch", "탭하거나 스페이스를 눌러 발사"), ("firstTo", "목표 점수"),
            ("twoPlayers", "2인용"), ("vsComputer", "컴퓨터와 대결"), ("leftWins", "왼쪽 플레이어 승리"), ("rightWins", "오른쪽 플레이어 승리"),
            ("controls", info.controlsKO), ("wave", "웨이브"), ("survived", "버텼습니다!"),
            ("moves", "이동"), ("pairs", "짝"), ("draw", "무승부"), ("xWins", "X 승리!"), ("oWins", "O 승리!"), ("blackWins", "흑 승리!"),
            ("whiteWins", "백 승리!"), ("computerWins", "컴퓨터가 이겼습니다"), ("streak", "연승"), ("yourTurn", "당신 차례"),
            ("thinking", "컴퓨터가 생각 중"), ("xTurn", "X 차례"), ("oTurn", "O 차례"), ("blackTurn", "흑 차례"), ("whiteTurn", "백 차례"),
            ("reached", "달성"), ("noMoves", "더 이상 움직일 수 없습니다"), ("lines", "줄"), ("next", "다음"), ("target", "목표"),
        ]
        let intros: [String: String] = [
            "snake": "방향키나 스와이프로 조종하세요.\n먹이를 먹고 자라세요 — 벽과 꼬리는 피하세요.",
            "breakout": "← → 또는 드래그로 움직이고, 스페이스나 탭으로 공을 발사하세요.\n벽돌을 모두 깨세요!",
            "pong": "↑ ↓ 또는 드래그로 패들을 움직이세요. 컴퓨터를 이기세요!",
            "hopper": "탭, 클릭 또는 스페이스로 날갯짓하세요.\n틈 사이로 날아가세요!",
            "shooter": "← → 또는 드래그로 움직이고, 스페이스를 누르거나 화면을 눌러 발사하세요.\n모든 웨이브를 물리치세요!",
            "runner": "스페이스, ↑ 또는 탭으로 점프하고 ↓ 로 숙이세요.\n최대한 멀리 달리세요!",
            "dodge": "← → 또는 드래그로 움직이세요.\n빨간 것은 피하고 별은 잡으세요!",
            "platformer": "← → 로 달리고 스페이스 / ↑ 로 점프하세요 (길게 누르면 더 높이).\n적을 밟고, 동전을 모으고, 깃발까지 가세요!",
            "memory": "카드를 두 장씩 뒤집어 같은 그림을 찾으세요.\n모든 짝을 찾으면 승리!",
            "tictactoe": "칸을 눌러 X를 두세요.\n컴퓨터보다 먼저 한 줄 세 개를 만드세요!",
            "merge": "방향키나 스와이프로 타일을 미세요.\n같은 숫자가 만나면 합쳐집니다 — 목표 숫자를 만드세요!",
            "blocks": "떨어지는 블록을 돌리고 옮겨 가로줄을 채우세요.\n가득 찬 줄은 사라집니다 — 블록이 위까지 쌓이지 않게 하세요!",
        ]
        if let intro = intros[info.id] { s.append(("intro", intro)) }
        if info.id == "pong" { s.append(("intro2", "왼쪽: W / S · 오른쪽: ↑ / ↓ (각 절반을 드래그해도 됩니다)")) }
        if info.id == "tictactoe" { s.append(("intro5", "돌을 놓아 다섯 개를 먼저 한 줄로 이으세요!")) }
        return s
    }

    public static func readme(_ info: TemplateInfo, _ b: ProgramBrief, title: String, handled: [String], unhandled: [String]) -> String {
        let ko = b.korean
        var lines = ["# \(title)", "", ko ? "Jarvis가 만든 \(info.nameKO) \(info.kind == "game" ? "게임" : "앱")입니다." : "A \(info.nameEN) \(info.kind) made by Kyora.", ""]
        lines.append(ko ? "## 조작" : "## Controls")
        lines.append(ko ? info.controlsKO : info.controlsEN)
        lines.append("")
        lines.append(ko ? "## 요청에서 반영한 것" : "## From your request")
        if handled.isEmpty { lines.append(ko ? "- 기본 구성" : "- the standard version") }
        for f in handled { lines.append("- \(f)") }
        for (role, color) in b.colors.sorted(by: { $0.key < $1.key }) { lines.append("- \(role): \(color)") }
        if let s = b.numbers["speed"], s != 1 { lines.append("- speed ×\(s)") }
        if !unhandled.isEmpty {
            lines.append("")
            lines.append(ko ? "## 아직 없는 것" : "## Not included yet")
            for f in unhandled { lines.append("- \(f)") }
        }
        lines.append("")
        lines.append(ko ? "## 파일" : "## Files")
        if info.kind == "app" {
            lines.append(ko ? "- index.html — 열면 바로 실행됩니다 (인터넷 불필요, 데이터는 이 기기에 저장)\n- config.js — 색, 테마 같은 설정\n- app.js — 앱의 동작\n- appkit.js — 저장, 테마, 소리\n- style.css — 모양"
                         : "- index.html — open it to use the app (works offline, data stays on this device)\n- config.js — colours, theme and other settings\n- app.js — what the app does\n- appkit.js — saving, themes, sounds\n- style.css — the look")
        } else {
            lines.append(ko ? "- index.html — 열면 바로 실행됩니다 (인터넷 불필요)\n- config.js — 색, 속도, 목숨 같은 설정\n- game.js — 게임 규칙\n- kit.js — 화면, 입력, 소리, 저장\n- style.css — 모양"
                         : "- index.html — open it to play (works offline)\n- config.js — colours, speed, lives and other settings\n- game.js — the game rules\n- kit.js — screen, input, sound, saving\n- style.css — the look")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
