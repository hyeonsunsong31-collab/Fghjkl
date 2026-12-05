import XCTest
@testable import JarvisCore

/// Is the user talking to Jarvis or to someone else?
final class AddresseeTests: XCTestCase {
    private let detector = AddresseeDetector()

    /// A moment in the middle of an ordinary session: Jarvis has been awake for a while and
    /// last spoke a minute ago.
    private var idle: AddresseeDetector.Context {
        var c = AddresseeDetector.Context()
        c.secondsSinceJarvisSpoke = 60
        c.secondsSinceLastDirected = 60
        c.secondsSinceWake = 300
        return c
    }

    private func directed(_ text: String, _ context: AddresseeDetector.Context? = nil, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        detector.judge(text, context: context ?? idle).directed
    }

    func testRequestsAndQuestionsForJarvis() {
        for text in ["make a red cube", "what time is it", "open YouTube", "play some jazz", "can you play bohemian rhapsody",
                     "tell me a joke", "what's the weather like tomorrow", "set a timer for ten minutes",
                     "make a 10 second video of a cat chasing a ball",
                     "파란 공 만들어줘", "음악 틀어줘", "지금 몇 시야?", "오늘 날씨 어때?", "유튜브 열어 줘", "타이머 5분 맞춰 줘"] {
            XCTAssertTrue(directed(text), text)
        }
    }

    func testSpeechToOtherPeopleIsIgnored() {
        for text in ["민수야 밥 먹었어?", "엄마 나 오늘 늦어", "여보 이거 봐", "얘들아 밥 먹자", "지민아 숙제 다 했어?",
                     "Mom, I'll be home late tonight", "Sarah, can you pass me the salt?", "Sarah can you pass me the salt",
                     "hey John, are you coming tonight", "honey, where are my car keys",
                     "I went to the park with my friends yesterday and it was really fun",
                     "아 진짜 짜증나", "그래서 내가 걔한테 말했지", "yeah", "haha that's so funny", "어제 회사에서 진짜 웃긴 일 있었는데"] {
            XCTAssertFalse(directed(text), text)
        }
    }

    func testTheNameAlwaysCounts() {
        for text in ["Jarvis, I'm bored", "Jarvis is it going to rain", "hey Jarvis what's up", "thanks Jarvis",
                     "자비스야 심심해", "자비스, 나 오늘 피곤해", "자비스 음악 틀어줘"] {
            let v = detector.judge(text, context: idle)
            XCTAssertTrue(v.directed, text)
            XCTAssertTrue(v.namedJarvis, text)
        }
    }

    func testTalkingAboutJarvisIsNotTalkingToIt() {
        for text in ["Jarvis is so cool", "I think Jarvis can't hear us", "you should ask Jarvis about it", "자비스가 진짜 똑똑해", "자비스는 아직 몰라"] {
            let v = detector.judge(text, context: idle)
            XCTAssertFalse(v.directed, text)
            XCTAssertFalse(v.namedJarvis, text)
        }
    }

    func testConversationContextDecidesAmbiguousSpeech() {
        // "I'm bored" out of the blue may be for anyone; right after Jarvis spoke it continues the conversation.
        XCTAssertFalse(directed("I'm bored"))
        var after = idle
        after.secondsSinceJarvisSpoke = 2
        after.secondsSinceLastDirected = 6
        XCTAssertTrue(directed("I'm bored", after))
        // A short "yes" answers Jarvis' question; the same "yes" to a friend does not.
        var asked = idle
        asked.secondsSinceJarvisSpoke = 3
        asked.jarvisAskedQuestion = true
        asked.pendingConfirmation = true
        XCTAssertTrue(directed("yes", asked))
        XCTAssertTrue(directed("응", asked))
        XCTAssertFalse(directed("yes"))
        // Just woken: the next sentence is for Jarvis.
        var woke = idle
        woke.secondsSinceWake = 3
        woke.secondsSinceJarvisSpoke = 2
        XCTAssertTrue(directed("I feel tired today", woke))
    }

    func testVoiceEyesAndPhone() {
        var looking = idle
        looking.attention = .lookingAtScreen
        XCTAssertTrue(directed("I feel tired today", looking))
        var away = idle
        away.attention = .lookingAway
        away.otherVoiceRecently = true
        XCTAssertFalse(directed("can you hand me that", away))
        var call = idle
        call.onCall = true
        XCTAssertFalse(directed("what time is it", call))
        XCTAssertTrue(directed("Jarvis, what time is it", call))
        var stranger = idle
        stranger.voiceMatch = 0.05
        XCTAssertFalse(directed("the president announced new measures today in a speech", stranger))
    }

    func testModes() {
        var strict = AddresseeDetector(mode: .nameOnly)
        XCTAssertFalse(strict.judge("make a red cube", context: idle).directed)
        XCTAssertTrue(strict.judge("Jarvis make a red cube", context: idle).directed)
        var asked = idle
        asked.secondsSinceJarvisSpoke = 2
        asked.pendingConfirmation = true
        XCTAssertTrue(strict.judge("yes", context: asked).directed)
        strict.mode = .everything
        XCTAssertTrue(strict.judge("민수야 밥 먹었어?", context: idle).directed)
    }

    func testOthersInTheRoomMakeJarvisMoreCareful() {
        var talking = idle
        talking.recentlyForOthers = 3
        talking.otherVoiceRecently = true
        XCTAssertFalse(directed("that sounds good", talking))
        XCTAssertTrue(directed("open YouTube", talking))
    }

    func testCorrectionsAreRecognised() {
        XCTAssertEqual(AddresseeDetector.correction("I was talking to you"), .wasForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("Jarvis, that was for you"), .wasForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("너한테 한 말이야"), .wasForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("자비스 너한테 물어본 거야"), .wasForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("I wasn't talking to you"), .notForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("not you, Jarvis"), .notForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("너한테 한 말 아니야"), .notForJarvis)
        XCTAssertEqual(AddresseeDetector.correction("너 말고"), .notForJarvis)
        XCTAssertNil(AddresseeDetector.correction("make a red cube"))
        XCTAssertNil(AddresseeDetector.correction("what are you talking about"))
    }

    func testLearningFromCorrections() {
        var d = AddresseeDetector()
        let text = "I feel tired today"
        let first = d.judge(text, context: idle)
        XCTAssertFalse(first.directed)
        d.learn(first.features, directed: true)
        XCTAssertTrue(d.judge(text, context: idle).directed, "after 'I was talking to you'")
        // One correction must not overturn everything else.
        XCTAssertFalse(d.judge("민수야 밥 먹었어?", context: idle).directed)
        XCTAssertTrue(d.judge("make a red cube", context: idle).directed)
        // And the other way round.
        let wrong = d.judge("can you believe that movie", context: idle)
        d.learn(wrong.features, directed: false)
        XCTAssertFalse(d.judge("can you believe that movie", context: idle).directed)
        XCTAssertTrue(d.judge("open YouTube", context: idle).directed)
        XCTAssertEqual(d.corrections, 2)
        // Saved and restored with what it learned.
        let data = try! JSONEncoder().encode(d)
        let back = try! JSONDecoder().decode(AddresseeDetector.self, from: data)
        XCTAssertEqual(back, d)
        d.resetLearning()
        XCTAssertEqual(d.weights, AddresseeDetector.defaultWeights)
    }

    func testKoreanVocativeNames() {
        XCTAssertEqual(AddresseeDetector.koreanVocativeName("민수야"), "민수")
        XCTAssertEqual(AddresseeDetector.koreanVocativeName("지민아"), "지민")
        XCTAssertEqual(AddresseeDetector.koreanVocativeName("서연아"), "서연")
        XCTAssertNil(AddresseeDetector.koreanVocativeName("괜찮아"))
        XCTAssertNil(AddresseeDetector.koreanVocativeName("아니야"))
        XCTAssertNil(AddresseeDetector.koreanVocativeName("지민야"), "야 does not follow a consonant")
        XCTAssertNil(AddresseeDetector.koreanVocativeName("민수아"), "아 does not follow a vowel")
        XCTAssertNil(AddresseeDetector.koreanVocativeName("있잖아"))
    }

    func testKnownNamesFromContacts() {
        var c = idle
        c.knownNames = ["Emma", "민수"]
        XCTAssertFalse(detector.judge("Emma what do you want for dinner", context: c).directed)
        XCTAssertFalse(detector.judge("민수 씨 회의 몇 시예요?", context: c).directed)
        XCTAssertEqual(detector.judge("Emma what do you want for dinner", context: c).otherAddressee, "emma")
    }

    func testTitlesThatAreNotCallingSomeone() {
        // "엄마 생일" is "mom's birthday", not "Mom, …"; possessives and subjects are not vocatives either.
        XCTAssertTrue(directed("엄마 생일 알림 맞춰줘"))
        XCTAssertTrue(directed("remind me to call mom tomorrow"))
        XCTAssertNil(detector.judge("Mom's birthday is tomorrow", context: idle).otherAddressee)
        XCTAssertNil(detector.judge("Mom said we should leave early", context: idle).otherAddressee)
        XCTAssertFalse(directed("Mom said we should leave early"))
        XCTAssertEqual(detector.judge("여보 이거 봐", context: idle).otherAddressee, "여보")
    }

    func testRememberedCorrections() {
        var d = AddresseeDetector()
        XCTAssertFalse(d.judge("I'm home", context: idle).directed)
        d.learn(d.judge("I'm home", context: idle).features, directed: true, text: "I'm home")
        let again = d.judge("i'm home!", context: idle)
        XCTAssertTrue(again.directed)
        XCTAssertEqual(again.cues.first, "remembered")
        // The strict mode still needs the name.
        d.mode = .nameOnly
        XCTAssertFalse(d.judge("I'm home", context: idle).directed)
    }

    func testCuesExplainTheDecision() {
        let v = detector.judge("민수야 밥 먹었어?", context: idle)
        XCTAssertEqual(v.cues.first, "otherAddressee")
        XCTAssertEqual(v.otherAddressee, "민수")
        XCTAssertEqual(AddresseeDetector.cueName("otherAddressee", korean: true), "다른 분 호칭")
    }
}
