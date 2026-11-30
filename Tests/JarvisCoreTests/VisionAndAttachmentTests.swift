import XCTest
@testable import JarvisCore

final class SceneSummaryTests: XCTestCase {
    func sample() -> SceneSummary {
        var s = SceneSummary()
        s.labels = [SceneLabel(name: "structure", confidence: 0.9), SceneLabel(name: "cup", confidence: 0.8),
                    SceneLabel(name: "computer_keyboard", confidence: 0.6), SceneLabel(name: "potted_plant", confidence: 0.4),
                    SceneLabel(name: "banana", confidence: 0.1)]
        s.textLines = ["Hello", "World"]
        s.barcodes = ["https://example.com/jarvis"]
        s.people = 1
        s.hands = 1
        s.fingers = 2
        s.colors = ["blue", "white"]
        return s
    }

    func testEnglishSentence() {
        let text = sample().sentence(korean: false)
        XCTAssertTrue(text.contains("I can see a cup, a computer keyboard and a potted plant."), text)
        XCTAssertFalse(text.contains("structure"), "generic labels are not said")
        XCTAssertFalse(text.contains("banana"), "unsure labels are not said")
        XCTAssertTrue(text.contains("one person"), text)
        XCTAssertTrue(text.contains("2 fingers"), text)
        XCTAssertTrue(text.contains("“Hello World”"), text)
        XCTAssertTrue(text.contains("https://example.com/jarvis"), text)
        XCTAssertTrue(text.contains("blue and white"), text)
    }

    func testKoreanSentence() {
        let text = sample().sentence(korean: true)
        XCTAssertTrue(text.contains("컵, 키보드, 화분이 보입니다."), text)
        XCTAssertTrue(text.contains("사람 한 명"), text)
        XCTAssertTrue(text.contains("손가락 2개"), text)
        XCTAssertTrue(text.contains("파란색, 흰색"), text)
    }

    func testAnswersAndContext() {
        let s = sample()
        XCTAssertEqual(s.readOut(korean: false), "It reads: Hello World")
        XCTAssertEqual(s.fingerAnswer(korean: true), "손가락 2개입니다.")
        XCTAssertTrue(s.contextText().hasPrefix("Camera (live, now): objects: structure 0.90, cup 0.80"))
        XCTAssertTrue(s.contextText().contains("text: \"Hello World\""))
        XCTAssertTrue(SceneSummary().readOut(korean: false).contains("can't see any text"))
        XCTAssertEqual(SceneSummary().sentence(korean: false), "I can't make out anything in particular, sir.")
    }

    func testUnlikelyLabelsAreNotSaid() {
        // A bright picture of text (CI run 50 called one "a night sky and a sky").
        var page = SceneSummary()
        page.source = "image"
        page.labels = [SceneLabel(name: "outdoor", confidence: 0.6), SceneLabel(name: "night_sky", confidence: 0.5),
                       SceneLabel(name: "sky", confidence: 0.45), SceneLabel(name: "celestial_body", confidence: 0.4)]
        page.textLines = ["HELLO ATTACHMENT"]
        page.brightness = 0.92
        page.colors = ["white"]
        let text = page.sentence(korean: false)
        XCTAssertFalse(text.contains("sky"), text)
        XCTAssertTrue(text.hasPrefix("There's text: “HELLO ATTACHMENT”"), text)
        // A real night photo keeps its label, said once.
        var night = SceneSummary()
        night.labels = [SceneLabel(name: "night_sky", confidence: 0.9), SceneLabel(name: "sky", confidence: 0.8), SceneLabel(name: "tree", confidence: 0.5)]
        night.brightness = 0.08
        XCTAssertEqual(night.notableLabels(), ["night sky", "tree"])
        // Screens are interfaces: only confident labels.
        var screen = SceneSummary()
        screen.source = "screen"
        screen.labels = [SceneLabel(name: "night_sky", confidence: 0.6), SceneLabel(name: "keyboard", confidence: 0.45)]
        screen.textLines = ["J.A.R.V.I.S", "LISTENING"]
        XCTAssertTrue(screen.notableLabels().isEmpty, "\(screen.notableLabels())")
    }

    func testColourNames() {
        XCTAssertEqual(SceneSummary.colorName(r: 0.9, g: 0.1, b: 0.1), "red")
        XCTAssertEqual(SceneSummary.colorName(r: 0.1, g: 0.3, b: 0.9), "blue")
        XCTAssertEqual(SceneSummary.colorName(r: 0.1, g: 0.7, b: 0.2), "green")
        XCTAssertEqual(SceneSummary.colorName(r: 0.95, g: 0.95, b: 0.95), "white")
        XCTAssertEqual(SceneSummary.colorName(r: 0.05, g: 0.05, b: 0.05), "black")
        XCTAssertEqual(SceneSummary.colorName(r: 0.5, g: 0.5, b: 0.5), "gray")
        XCTAssertEqual(SceneSummary.colorName(r: 0.95, g: 0.85, b: 0.1), "yellow")
        XCTAssertEqual(SceneSummary.colorName(r: 0.5, g: 0.2, b: 0.8), "purple")
    }
}

final class DocumentTextTests: XCTestCase {
    func zip(_ files: [String: String]) -> [UInt8] {
        ZipArchive.build(files.sorted { $0.key < $1.key }.map { ZipArchive.Item(path: $0.key, data: Array($0.value.utf8)) })
    }

    func testWord() {
        let xml = """
        <?xml version="1.0"?><w:document><w:body><w:p><w:r><w:t>Quarterly report</w:t></w:r></w:p>\
        <w:p><w:r><w:t xml:space="preserve">Sales rose </w:t></w:r><w:r><w:t>12% &amp; costs fell.</w:t></w:r></w:p>\
        <w:p><w:r><w:t>한국어 문단</w:t></w:r></w:p></w:body></w:document>
        """
        let text = DocumentText.extract(zip(["word/document.xml": xml, "[Content_Types].xml": "<Types/>"]), ext: "docx")
        XCTAssertEqual(text, "Quarterly report\nSales rose 12% & costs fell.\n한국어 문단")
    }

    func testExcelResolvesSharedStrings() {
        let shared = "<sst><si><t>Name</t></si><si><t>Score</t></si><si><t>Mina</t></si></sst>"
        let sheet = """
        <worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>\
        <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>97</v></c><c r="C2"/></row></sheetData></worksheet>
        """
        let text = DocumentText.extract(zip(["xl/sharedStrings.xml": shared, "xl/worksheets/sheet1.xml": sheet]), ext: "xlsx")
        XCTAssertEqual(text, "Sheet 1:\nName, Score\nMina, 97")
    }

    func testPowerPointSlidesInOrder() {
        let s2 = "<p:sld><a:p><a:r><a:t>Second</a:t></a:r></a:p></p:sld>"
        let s10 = "<p:sld><a:p><a:r><a:t>Tenth</a:t></a:r></a:p></p:sld>"
        let s1 = "<p:sld><a:p><a:r><a:t>Title</a:t></a:r></a:p><a:p><a:r><a:t>Subtitle</a:t></a:r></a:p></p:sld>"
        let text = DocumentText.extract(zip(["ppt/slides/slide10.xml": s10, "ppt/slides/slide2.xml": s2, "ppt/slides/slide1.xml": s1]), ext: "pptx")
        XCTAssertEqual(text, "Slide 1:\nTitle\nSubtitle\n\nSlide 2:\nSecond\n\nSlide 3:\nTenth")
    }

    func testEntitiesAndUnsupported() {
        XCTAssertEqual(DocumentText.decodeEntities("a &lt;b&gt; &#65;&#x42; &amp;amp;"), "a <b> AB &amp;")
        XCTAssertNil(DocumentText.extract(Array("not a zip".utf8), ext: "docx"))
        XCTAssertNil(DocumentText.extract(zip(["a.txt": "x"]), ext: "pages"))
    }
}

final class AttachmentRoutingTests: XCTestCase {
    func testQuestionsStayInTheConversation() {
        for text in ["what is this?", "summarize this pdf", "이 문서 요약해줘", "translate this letter into Korean", "what does the chart show",
                     "이 사진에 뭐가 있어?", "read it to me"] {
            XCTAssertEqual(AttachmentRouting.route(text: text, kinds: [.document]), .conversation, text)
        }
    }

    func testWorkGoesToTheStudio() {
        for text in ["convert this to json", "turn this into an exe", "settings.ini를 json으로 바꿔줘", "fix the bugs in this code",
                     "patch this rom with the ips", "unzip it", "make the game faster", "이 게임 업그레이드해줘", "as an exe please"] {
            XCTAssertEqual(AttachmentRouting.route(text: text, kinds: [.code]), .studio, text)
        }
    }

    func testFilesWithoutWords() {
        XCTAssertEqual(AttachmentRouting.route(text: "", kinds: [.rom]), .studio)
        XCTAssertEqual(AttachmentRouting.route(text: "", kinds: [.archive, .executable]), .studio)
        XCTAssertEqual(AttachmentRouting.route(text: "", kinds: [.image]), .conversation)
        XCTAssertEqual(AttachmentRouting.route(text: " ", kinds: [.rom, .document]), .conversation)
        XCTAssertEqual(AttachmentRouting.defaultRequest(korean: true, count: 2), "첨부한 파일들의 내용을 알려줘.")
    }
}

final class VisionGrammarTests: XCTestCase {
    let g = CommandGrammar()

    func check(_ text: String, _ intent: CommandIntent, _ params: [String: String] = [:], file: StaticString = #filePath, line: UInt = #line) {
        let cmd = g.parse(text).commands.first
        XCTAssertEqual(cmd?.intent, intent, "\"\(text)\" → \(String(describing: cmd))", file: file, line: line)
        for (k, v) in params { XCTAssertEqual(cmd?.parameters[k], v, "\"\(text)\" \(k)", file: file, line: line) }
    }

    func testCamera() {
        check("turn on the camera", .cameraOn)
        check("카메라 켜줘", .cameraOn)
        check("turn off the camera", .cameraOff)
        check("카메라 꺼", .cameraOff)
        check("use the back camera", .switchCamera, ["position": "back"])
        check("전면 카메라로 바꿔", .switchCamera, ["position": "front"])
    }

    func testDescribing() {
        check("what do you see?", .describeScene, ["focus": "what"])
        check("Jarvis, what is this", .describeScene, ["focus": "what"])
        check("이거 뭐야?", .describeScene, ["focus": "what"])
        check("read this for me", .describeScene, ["focus": "text"])
        check("이거 읽어줘", .describeScene, ["focus": "text"])
        check("how many fingers am I holding up", .describeScene, ["focus": "fingers"])
        check("손가락 몇 개야", .describeScene, ["focus": "fingers"])
        check("what's on my screen", .describeScene, ["target": "screen"])
    }

    func testScreenShare() {
        check("share my screen", .screenShareOn)
        check("화면 공유해줘", .screenShareOn)
        check("stop sharing", .screenShareOff)
        check("화면 공유 중지", .screenShareOff)
    }

    func testSelfCheck() {
        check("run a self check", .selfCheck)
        check("Jarvis, diagnose yourself", .selfCheck)
        check("repair yourself", .selfCheck)
        check("are you working properly?", .selfCheck)
        check("자가 진단해 줘", .selfCheck)
        check("스스로 점검해", .selfCheck)
        check("자비스 제대로 작동하고 있어?", .selfCheck)
        // The input check (it also opens the live input check in the app).
        check("input check", .selfCheck)
        check("check the microphone", .selfCheck)
        check("입력 점검해 줘", .selfCheck)
        check("마이크 점검", .selfCheck)
        // Microphone switches stay what they are.
        XCTAssertNotEqual(g.parse("마이크 꺼").commands.first?.intent, .selfCheck)
        XCTAssertNotEqual(g.parse("mute the microphone").commands.first?.intent, .selfCheck)
        // Not a self-check: ordinary requests that mention checking or fixing.
        XCTAssertNotEqual(g.parse("check the weather").commands.first?.intent, .selfCheck)
        XCTAssertNotEqual(g.parse("fix this code").commands.first?.intent, .selfCheck)
        XCTAssertNotEqual(g.parse("이 코드 고쳐줘").commands.first?.intent, .selfCheck)
    }

    func testNoCollisions() {
        check("reset the camera", .resetCamera)
        check("turn on hand tracking", .handTrackingOn)
        check("make a red cube", .createObject)
        check("open the 3D space", .open3D)
    }
}

final class FingerCounterTests: XCTestCase {
    func p(_ x: Double, _ y: Double) -> Point2 { Point2(x: x, y: y) }

    var openHand: FingerCounter.Hand {
        FingerCounter.Hand(wrist: p(0.5, 0.9), thumb: (tip: p(0.24, 0.62), ip: p(0.3, 0.7), mp: p(0.36, 0.78)),
                           fingers: [(tip: p(0.40, 0.32), pip: p(0.41, 0.48), mcp: p(0.42, 0.62)),
                                     (tip: p(0.50, 0.28), pip: p(0.50, 0.45), mcp: p(0.50, 0.60)),
                                     (tip: p(0.60, 0.33), pip: p(0.59, 0.48), mcp: p(0.58, 0.62)),
                                     (tip: p(0.69, 0.43), pip: p(0.67, 0.55), mcp: p(0.65, 0.66))])
    }

    func testOpenHandFistAndTwo() {
        XCTAssertEqual(FingerCounter.count(openHand), 5)
        var fist = openHand
        fist.thumb = (tip: p(0.45, 0.68), ip: p(0.38, 0.74), mp: p(0.36, 0.80))
        fist.fingers = [(tip: p(0.43, 0.66), pip: p(0.42, 0.55), mcp: p(0.42, 0.62)),
                        (tip: p(0.50, 0.64), pip: p(0.50, 0.52), mcp: p(0.50, 0.60)),
                        (tip: p(0.57, 0.66), pip: p(0.58, 0.55), mcp: p(0.58, 0.62)),
                        (tip: p(0.63, 0.69), pip: p(0.65, 0.60), mcp: p(0.65, 0.66))]
        XCTAssertEqual(FingerCounter.count(fist), 0)
        var two = fist
        two.fingers[0] = openHand.fingers[0]
        two.fingers[1] = openHand.fingers[1]
        XCTAssertEqual(FingerCounter.count(two), 2)
    }
}

final class TargetFormatTests: XCTestCase {
    func testFindsTheTargetFormat() {
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "convert this to json"), "json")
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "settings.ini를 json으로 바꿔줘"), "json")
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "turn this into an exe"), "exe")
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "save it as yml please"), "yaml")
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "마크다운 말고 html로 만들어줘"), "html")
        XCTAssertEqual(AttachmentRouting.targetFormat(in: "convert the csv to xml"), "xml", "the last named format is the target")
        XCTAssertNil(AttachmentRouting.targetFormat(in: "what is in this file"))
        XCTAssertNil(AttachmentRouting.targetFormat(in: "go to jsonland"))
    }
}
