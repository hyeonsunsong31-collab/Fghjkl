import Foundation

/// One thing recognised in a picture, with Vision's confidence (0…1).
public struct SceneLabel: Equatable, Codable {
    public var name: String
    public var confidence: Double

    public init(name: String, confidence: Double) {
        self.name = name
        self.confidence = confidence
    }
}

/// What Kyora sees in one camera frame, shared screen or picture: on-device Vision results
/// reduced to plain values, and the ways to say them (English and Korean).
public struct SceneSummary: Equatable, Codable {
    public var source = "camera"                 // camera, screen, image
    public var labels: [SceneLabel] = []         // image classification, best first
    public var textLines: [String] = []          // recognised text in reading order
    public var barcodes: [String] = []           // QR / barcode payloads
    public var faces = 0
    public var people = 0
    public var animals: [String] = []            // "dog", "cat"
    public var hands = 0
    public var fingers: Int?                     // extended fingers over all visible hands
    public var colors: [String] = []             // dominant colour names, most common first
    public var brightness: Double = 0.5          // 0 dark … 1 bright
    public var date = Date()

    public var isEmpty: Bool {
        labels.isEmpty && textLines.isEmpty && barcodes.isEmpty && faces == 0 && people == 0 && animals.isEmpty && hands == 0
    }

    /// Classification labels too general to be worth saying ("structure", "indoor"…).
    public static let generic: Set<String> = ["structure", "material", "indoor", "outdoor", "people", "adult", "machine", "conveyance",
                                       "textile", "wood_processed", "liquid", "consumer_electronics", "office_supplies",
                                       "housewares", "container", "art", "decoration", "document", "screenshot", "text",
                                       "interior_room", "room", "furniture", "tool", "equipment", "hardware", "sign", "light"]

    /// Labels Vision tends to give flat, bright or text-heavy pictures (documents, screens, signs)
    /// by mistake: a page of text is no "night sky".
    public static let skyish: Set<String> = ["sky", "night_sky", "celestial_body", "cloudy", "clouds", "sunset_sunrise", "star", "moon", "space",
                                      "fireworks", "aurora", "night", "dark", "blue_sky", "milky_way"]

    /// The specific things worth naming (at most `limit`), most confident first.
    public func notableLabels(limit: Int = 4) -> [String] {
        let textHeavy: Bool = textLines.count >= 2 || allText.count > 24
        let screen: Bool = source == "screen"
        let threshold: Double = screen ? 0.5 : 0.3
        func plausible(_ l: SceneLabel) -> Bool {
            if Self.generic.contains(l.name) { return false }
            if Self.skyish.contains(l.name) && l.confidence < 0.8 && (textHeavy || screen || brightness > 0.55) { return false }
            return true
        }
        var out: [String] = []
        for l in labels where l.confidence >= threshold && plausible(l) {
            let name = Self.clean(l.name)
            // "night sky" makes "sky" redundant, whichever comes first.
            if out.contains(where: { Self.covers($0, name) }) { continue }
            out.removeAll { Self.covers(name, $0) }
            out.append(name)
            if out.count == limit { break }
        }
        if out.isEmpty, !textHeavy, !screen, let first = labels.first(where: { $0.confidence >= 0.4 && plausible($0) }) {
            out.append(Self.clean(first.name))
        }
        return out
    }

    /// Every word of `b` is in `a` ("night sky" covers "sky").
    public static func covers(_ a: String, _ b: String) -> Bool {
        Set(b.split(separator: " ")).isSubset(of: Set(a.split(separator: " ")))
    }

    public static func clean(_ label: String) -> String {
        label.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
    }

    public var allText: String { textLines.joined(separator: "\n") }

    // MARK: Saying it

    /// A short natural description, as Kyora would say it.
    public func sentence(korean: Bool) -> String {
        var parts: [String] = []
        let things = notableLabels()
        if korean {
            let named = things.map { Self.korean($0) }
            if !named.isEmpty { parts.append(Self.koreanList(named) + "\(Hangul.subjectParticle(for: named.last ?? "")) 보입니다.") }
            if people > 0 || faces > 0 {
                let n = max(people, faces)
                parts.append(n == 1 ? "사람 한 명이 보입니다." : "사람 \(n)명이 보입니다.")
            }
            if !animals.isEmpty { parts.append(Self.koreanList(animals.map { Self.korean($0) }) + "도 있습니다.") }
            if let f = fingers, hands > 0 { parts.append("손가락 \(f)개를 펴고 계십니다.") }
            if !textLines.isEmpty { parts.append("글자가 보입니다: “\(Self.excerpt(allText, 120))”") }
            if let code = barcodes.first { parts.append("QR/바코드 내용: \(code)") }
            if !colors.isEmpty { parts.append("주로 " + Self.koreanList(colors.prefix(2).map { Self.koreanColor($0) }) + "입니다.") }
            if brightness < 0.12 { parts.append("화면이 매우 어둡습니다.") }
            return parts.isEmpty ? "특별히 알아볼 수 있는 것이 보이지 않습니다." : parts.joined(separator: " ")
        }
        if !things.isEmpty { parts.append("I can see " + Self.englishList(things.map { Self.article($0) }) + ".") }
        if people > 0 || faces > 0 {
            let n = max(people, faces)
            parts.append(n == 1 ? "There's one person in view." : "There are \(n) people in view.")
        }
        if !animals.isEmpty { parts.append("Also " + Self.englishList(animals.map { Self.article($0) }) + ".") }
        if let f = fingers, hands > 0 { parts.append("You're holding up \(f) finger\(f == 1 ? "" : "s").") }
        if !textLines.isEmpty { parts.append("There's text: “\(Self.excerpt(allText, 120))”") }
        if let code = barcodes.first { parts.append("A code reads: \(code)") }
        if !colors.isEmpty { parts.append("The colours are mostly " + Self.englishList(Array(colors.prefix(2))) + ".") }
        if brightness < 0.12 { parts.append("It's very dark.") }
        return parts.isEmpty ? "I can't make out anything in particular, sir." : parts.joined(separator: " ")
    }

    /// The recognised text read out, or a polite note that there is none.
    public func readOut(korean: Bool) -> String {
        guard !textLines.isEmpty else {
            return korean ? "읽을 수 있는 글자가 보이지 않습니다. 조금 더 가까이 보여 주십시오." : "I can't see any text to read, sir. Bring it a little closer."
        }
        return (korean ? "이렇게 적혀 있습니다: " : "It reads: ") + Self.excerpt(allText, 600)
    }

    public func fingerAnswer(korean: Bool) -> String {
        guard hands > 0, let f = fingers else {
            return korean ? "손이 잘 보이지 않습니다. 카메라 앞에 손을 보여 주십시오." : "I can't see your hand clearly, sir. Hold it up to the camera."
        }
        return korean ? "손가락 \(f)개입니다." : "\(f) finger\(f == 1 ? "" : "s"), sir."
    }

    public func colorAnswer(korean: Bool) -> String {
        guard !colors.isEmpty else { return korean ? "색을 알아보기 어렵습니다." : "I can't tell the colours, sir." }
        let names = colors.prefix(3)
        return korean ? "주로 " + Self.koreanList(names.map { Self.koreanColor($0) }) + "입니다." : "Mostly " + Self.englishList(Array(names)) + ", sir."
    }

    /// Compact text for the language model's context.
    public func contextText() -> String {
        var parts: [String] = []
        let what = labels.prefix(6).filter { $0.confidence >= 0.2 }.map { "\(Self.clean($0.name)) \(String(format: "%.2f", $0.confidence))" }
        if !what.isEmpty { parts.append("objects: " + what.joined(separator: ", ")) }
        if people > 0 || faces > 0 { parts.append("people: \(max(people, faces))") }
        if !animals.isEmpty { parts.append("animals: " + animals.joined(separator: ", ")) }
        if hands > 0 { parts.append("hands: \(hands)" + (fingers.map { ", fingers up: \($0)" } ?? "")) }
        if !textLines.isEmpty { parts.append("text: \"" + Self.excerpt(allText, 500) + "\"") }
        if !barcodes.isEmpty { parts.append("codes: " + barcodes.prefix(3).joined(separator: " | ")) }
        if !colors.isEmpty { parts.append("colours: " + colors.prefix(3).joined(separator: ", ")) }
        if brightness < 0.12 { parts.append("very dark") }
        let head: String
        switch source {
        case "screen": head = "Shared screen (now)"
        case "image": head = "Picture"
        default: head = "Camera (live, now)"
        }
        return head + ": " + (parts.isEmpty ? "nothing recognisable" : parts.joined(separator: "; "))
    }

    // MARK: Helpers

    public static func excerpt(_ text: String, _ limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count <= limit ? flat : String(flat.prefix(limit)) + "…"
    }

    public static func article(_ noun: String) -> String {
        if noun.hasSuffix("s") && !noun.hasSuffix("ss") { return noun }
        let vowel = noun.first.map { "aeiou".contains($0.lowercased()) } ?? false
        return (vowel ? "an " : "a ") + noun
    }

    public static func englishList(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return items[0] + " and " + items[1]
        default:
            let head: String = items.dropLast().joined(separator: ", ")
            let last: String = items[items.count - 1]
            return head + " and " + last
        }
    }

    public static func koreanList(_ items: [String]) -> String {
        items.joined(separator: ", ")
    }

    // MARK: Colours

    /// The nearest everyday colour name for an RGB value (0…1).
    public static func colorName(r: Double, g: Double, b: Double) -> String {
        let maxC = max(r, g, b), minC = min(r, g, b)
        let delta = maxC - minC
        let lightness = (maxC + minC) / 2
        if delta < 0.08 {
            if lightness < 0.18 { return "black" }
            if lightness > 0.85 { return "white" }
            return "gray"
        }
        var hue: Double
        if maxC == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
        else if maxC == g { hue = 60 * ((b - r) / delta + 2) }
        else { hue = 60 * ((r - g) / delta + 4) }
        if hue < 0 { hue += 360 }
        let saturation = delta / (1 - abs(2 * lightness - 1) + 1e-9)
        if lightness < 0.12 { return "black" }
        if saturation < 0.18 { return lightness > 0.8 ? "white" : (lightness < 0.25 ? "black" : "gray") }
        switch hue {
        case ..<15, 345...: return lightness > 0.7 ? "pink" : "red"
        case 15..<40: return lightness < 0.4 ? "brown" : "orange"
        case 40..<70: return lightness < 0.35 ? "brown" : "yellow"
        case 70..<170: return "green"
        case 170..<200: return "cyan"
        case 200..<255: return "blue"
        case 255..<290: return "purple"
        default: return "pink"
        }
    }

    // MARK: Korean names

    public static func korean(_ word: String) -> String {
        koreanNames[word.lowercased()] ?? word
    }

    public static func koreanColor(_ color: String) -> String {
        let names: [String: String] = ["red": "빨간색", "orange": "주황색", "yellow": "노란색", "green": "초록색", "cyan": "청록색",
                                       "blue": "파란색", "purple": "보라색", "pink": "분홍색", "brown": "갈색", "black": "검은색",
                                       "white": "흰색", "gray": "회색"]
        return names[color] ?? color
    }

    public static let koreanNames: [String: String] = [
        "red": "빨간", "orange": "주황", "yellow": "노란", "green": "초록", "cyan": "청록", "blue": "파란", "purple": "보라",
        "pink": "분홍", "brown": "갈색", "black": "검은", "white": "흰", "gray": "회색",
        "cup": "컵", "mug": "머그잔", "coffee": "커피", "tea": "차", "glass": "유리잔", "bottle": "병", "water": "물", "drink": "음료",
        "plate": "접시", "bowl": "그릇", "food": "음식", "fruit": "과일", "apple": "사과", "banana": "바나나", "orange fruit": "오렌지",
        "bread": "빵", "cake": "케이크", "pizza": "피자", "vegetable": "채소", "phone": "휴대폰", "cellphone": "휴대폰",
        "smartphone": "스마트폰", "computer": "컴퓨터", "laptop": "노트북", "keyboard": "키보드", "computer keyboard": "키보드",
        "mouse": "마우스", "computer mouse": "마우스", "monitor": "모니터", "screen": "화면", "display": "화면", "television": "텔레비전",
        "tv": "TV", "tablet": "태블릿", "headphones": "헤드폰", "earphones": "이어폰", "camera": "카메라", "watch": "손목시계",
        "clock": "시계", "book": "책", "books": "책들", "paper": "종이", "notebook": "공책", "pen": "펜", "pencil": "연필",
        "plant": "식물", "potted plant": "화분", "houseplant": "화분", "flower": "꽃", "flowers": "꽃", "tree": "나무", "grass": "잔디",
        "sky": "하늘", "cloud": "구름", "sun": "해", "mountain": "산", "beach": "해변", "sea": "바다", "ocean": "바다", "river": "강",
        "snow": "눈", "car": "자동차", "bicycle": "자전거", "bus": "버스", "train": "기차", "road": "도로", "street": "거리",
        "building": "건물", "house": "집", "window": "창문", "door": "문", "wall": "벽", "floor": "바닥", "ceiling": "천장",
        "chair": "의자", "table": "탁자", "desk": "책상", "bed": "침대", "sofa": "소파", "couch": "소파", "lamp": "전등",
        "dog": "개", "cat": "고양이", "bird": "새", "fish": "물고기", "person": "사람", "face": "얼굴", "hand": "손", "hands": "손",
        "bag": "가방", "backpack": "배낭", "shoe": "신발", "shoes": "신발", "shirt": "셔츠", "hat": "모자", "glasses": "안경",
        "eyeglasses": "안경", "sunglasses": "선글라스", "toy": "장난감", "ball": "공", "box": "상자", "logo": "로고", "card": "카드",
        "money": "돈", "key": "열쇠", "keys": "열쇠", "remote control": "리모컨", "guitar": "기타", "piano": "피아노",
        "kitchen": "주방", "office": "사무실", "bathroom": "욕실", "bedroom": "침실", "living room": "거실", "game": "게임",
        "poster": "포스터", "painting": "그림", "photo": "사진", "picture": "사진", "map": "지도", "receipt": "영수증",
        "menu": "메뉴", "whiteboard": "화이트보드", "blackboard": "칠판", "cable": "케이블", "charger": "충전기",
    ]

    public init(source: String = "camera", labels: [SceneLabel] = [], textLines: [String] = [], barcodes: [String] = [], faces: Int = 0, people: Int = 0, animals: [String] = [], hands: Int = 0, fingers: Int? = nil, colors: [String] = [], brightness: Double = 0.5, date: Date = Date()) {
        self.source = source
        self.labels = labels
        self.textLines = textLines
        self.barcodes = barcodes
        self.faces = faces
        self.people = people
        self.animals = animals
        self.hands = hands
        self.fingers = fingers
        self.colors = colors
        self.brightness = brightness
        self.date = date
    }
}
