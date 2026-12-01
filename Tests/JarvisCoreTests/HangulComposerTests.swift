import XCTest
@testable import JarvisCore

/// Jarvis' own on-screen keyboard: two-set Korean composition and text editing.
final class HangulComposerTests: XCTestCase {
    private func typed(_ keys: [Character]) -> String {
        var editor = KeyboardTextEditor()
        var text = ""
        for k in keys { editor.type(k, into: &text) }
        return text
    }

    func testSyllablesFromJamo() {
        XCTAssertEqual(typed(Array("ㅎㅏㄴㄱㅡㄹ")), "한글")
        XCTAssertEqual(typed(Array("ㄱㅗㅏ")), "과")
        XCTAssertEqual(typed(Array("ㄷㅏㄹㄱ")), "닭")
        XCTAssertEqual(typed(Array("ㅇㅡㅣㅅㅏ")), "의사")
        XCTAssertEqual(typed(Array("ㄲㅗㅊ")), "꽃")
        XCTAssertEqual(typed(Array("ㅇㅣㅆㄷㅏ")), "있다")
    }

    func testFinalConsonantMovesToTheNextSyllable() {
        XCTAssertEqual(typed(Array("ㄱㅏㄱㅏ")), "가가")
        XCTAssertEqual(typed(Array("ㄷㅏㄹㄱㅏ")), "달가")
        XCTAssertEqual(typed(Array("ㅇㅏㄴㅈㅏ")), "안자")
        XCTAssertEqual(typed(Array("ㅇㅏㄴㅈㅇㅏ")), "앉아")
    }

    func testLoneJamoAndImpossibleFinals() {
        XCTAssertEqual(typed(Array("ㄱㄴ")), "ㄱㄴ")
        XCTAssertEqual(typed(Array("ㅏㅏ")), "ㅏㅏ")
        XCTAssertEqual(typed(Array("ㅗㅏ")), "ㅘ")
        // ㄸ cannot end a syllable: it starts the next one.
        XCTAssertEqual(typed(Array("ㄱㅏㄸㅏ")), "가따")
    }

    func testMixedWithSpacesLettersAndPunctuation() {
        XCTAssertEqual(typed(Array("ㅈㅏㅂㅣㅅㅡ ㅇㅏㄴㄴㅕㅇ!")), "자비스 안녕!")
        XCTAssertEqual(typed(Array("hi ㅎㅏㅇ")), "hi 항")
    }

    func testBackspaceStepsBackThroughTheSyllable() {
        var editor = KeyboardTextEditor()
        var text = ""
        for k in Array("ㄷㅏㄹㄱ") { editor.type(k, into: &text) }
        XCTAssertEqual(text, "닭")
        editor.backspace(&text); XCTAssertEqual(text, "달")
        editor.backspace(&text); XCTAssertEqual(text, "다")
        editor.backspace(&text); XCTAssertEqual(text, "ㄷ")
        editor.backspace(&text); XCTAssertEqual(text, "")
        editor.backspace(&text); XCTAssertEqual(text, "")
        // Finished characters are deleted whole.
        for k in Array("ㅎㅏㄴ ") { editor.type(k, into: &text) }
        editor.backspace(&text); XCTAssertEqual(text, "한")
        editor.backspace(&text); XCTAssertEqual(text, "")
    }

    func testTextChangedElsewhereRestartsComposition() {
        var editor = KeyboardTextEditor()
        var text = ""
        for k in Array("ㅎㅏ") { editor.type(k, into: &text) }
        text = ""                       // sent, cleared by the app
        editor.type("ㄴ", into: &text)
        XCTAssertEqual(text, "ㄴ")
        text = "abc"                    // pasted
        editor.type("ㅏ", into: &text)
        XCTAssertEqual(text, "abcㅏ")
    }

    func testInsertEndsComposition() {
        var editor = KeyboardTextEditor()
        var text = ""
        for k in Array("ㄱㅏ") { editor.type(k, into: &text) }
        editor.insert(" pasted", into: &text)
        editor.type("ㅏ", into: &text)
        XCTAssertEqual(text, "가 pastedㅏ")
    }

    func testJamoKeysRoundTrip() {
        for sample in ["빨간 공 만들어", "자비스 안녕하세요", "닭갈비 괜찮아요", "의자 앉아", "꽃밭에 왔어"] {
            XCTAssertEqual(typed(KeyboardLayouts.jamoKeys(for: sample)), sample, sample)
        }
    }

    func testLayoutsHaveEveryJamoTheTestsNeed() {
        let plain: [Character] = Array(KeyboardLayouts.korean.joined())
        let shifted: [Character] = Array(KeyboardLayouts.koreanShifted.joined())
        let keys = Set(plain + shifted)
        for jamo in KeyboardLayouts.jamoKeys(for: "빨간 공 만들어 자비스 안녕하세요 닭갈비 괜찮아요 꽃밭에 왔어") where HangulComposer.isJamo(jamo) {
            XCTAssertTrue(keys.contains(jamo), "missing key \(jamo)")
        }
        XCTAssertEqual(KeyboardLayouts.rows(.english, shifted: true)[0].first, "Q")
    }
}
