import XCTest
@testable import JarvisCore

/// Reading video requests (English and Korean).
final class VideoBriefTests: XCTestCase {
    func testStylesAreRecognised() {
        let cases: [(String, VideoBrief.Style)] = [
            ("make a 2D video of a cat", .flat2D),
            ("make a cartoon of a dog playing", .flat2D),
            ("a pixel art video of a knight", .pixel2D),
            ("make an 8-bit animation of a slime jumping", .pixel2D),
            ("make an HD-2D video of a hero walking through a village", .hd2D),
            ("make a 3D pixel art scene of a castle", .hd2D),
            ("make a 3D animation of a robot dancing", .toon3D),
            ("make a realistic video of a rocket launch", .realistic),
            ("photorealistic drone shot of mountains at sunset", .realistic),
            ("고양이가 공을 쫓아가는 2D 영상 만들어줘", .flat2D),
            ("픽셀 아트로 용사가 슬라임이랑 싸우는 영상", .pixel2D),
            ("HD-2D 스타일로 마을을 걷는 기사 영상 만들어줘", .hd2D),
            ("3D로 춤추는 로봇 영상 만들어줘", .toon3D),
            ("실사 느낌으로 바다 위 노을 영상 만들어줘", .realistic),
        ]
        for (text, style) in cases {
            let b = VideoBrief.parse(text)
            XCTAssertEqual(b.style, style, text)
            XCTAssertTrue(b.stated.contains("style"), text)
        }
    }

    func testDefaultStyleFollowsTheContent() {
        XCTAssertEqual(VideoBrief.parse("make a video of a rocket launching into space").style, .realistic)
        XCTAssertEqual(VideoBrief.parse("make a video of a cat chasing a ball").style, .toon3D)
        XCTAssertEqual(VideoBrief.parse("make a video of a knight fighting a dragon").style, .hd2D)
        XCTAssertEqual(VideoBrief.parse("tell a story about a little fox in the forest").style, .flat2D)
        XCTAssertEqual(VideoBrief.parse("바다 위를 항해하는 배 영상").style, .realistic)
    }

    func testCharactersRolesAndAction() {
        let b = VideoBrief.parse("make a 10 second video of a cat chasing a ball")
        XCTAssertEqual(b.seconds, 10)
        XCTAssertEqual(b.actors.map(\.kind), ["cat", "ball"])
        XCTAssertEqual(b.action, "chase")
        XCTAssertEqual(b.lead?.kind, "cat")
        XCTAssertEqual(b.targetActor?.kind, "ball")

        let k = VideoBrief.parse("공을 쫓아가는 고양이 영상 만들어줘")
        XCTAssertEqual(k.action, "chase")
        XCTAssertEqual(k.lead?.kind, "cat")
        XCTAssertEqual(k.targetActor?.kind, "ball")
        XCTAssertTrue(k.korean)

        let k2 = VideoBrief.parse("강아지가 고양이를 쫓는 영상")
        XCTAssertEqual(k2.lead?.kind, "dog")
        XCTAssertEqual(k2.targetActor?.kind, "cat")

        let passive = VideoBrief.parse("a mouse... no, a ball being chased by a dog")
        XCTAssertEqual(passive.lead?.kind, "dog")
        XCTAssertEqual(passive.targetActor?.kind, "ball")
    }

    func testCountsColoursAndSizes() {
        let b = VideoBrief.parse("make a video of three red cars racing on a highway")
        XCTAssertEqual(b.actors.first?.kind, "car")
        XCTAssertEqual(b.actors.first?.count, 3)
        XCTAssertEqual(b.actors.first?.color, "red")
        XCTAssertEqual(b.action, "race")
        XCTAssertEqual(b.setting, "road")
        let k = VideoBrief.parse("하얀 토끼 두 마리가 초원에서 뛰어노는 영상")
        XCTAssertEqual(k.actors.first?.kind, "rabbit")
        XCTAssertEqual(k.actors.first?.count, 2)
        XCTAssertEqual(k.actors.first?.color, "white")
        XCTAssertEqual(k.setting, "meadow")
        let giant = VideoBrief.parse("a giant robot walking through the city at night")
        XCTAssertEqual(giant.actors.first?.size ?? 0, 2.2, accuracy: 0.01)
        XCTAssertEqual(giant.setting, "city")
        XCTAssertEqual(giant.timeOfDay, "night")
        XCTAssertEqual(giant.action, "walk")
    }

    func testPlaceTimeWeatherMoodCamera() {
        let b = VideoBrief.parse("a calm drone shot of a snowy forest at sunrise with gentle piano music")
        XCTAssertEqual(b.setting, "forest")
        XCTAssertEqual(b.timeOfDay, "morning")
        XCTAssertEqual(b.weather, "snow")
        XCTAssertEqual(b.mood, "calm")
        XCTAssertEqual(b.camera, "flyover")
        XCTAssertEqual(b.genre, "piano")
        XCTAssertTrue(b.music)
        let k = VideoBrief.parse("비 오는 밤 도시를 달리는 자동차, 웅장한 분위기로")
        XCTAssertEqual(k.weather, "rain")
        XCTAssertEqual(k.timeOfDay, "night")
        XCTAssertEqual(k.setting, "city")
        XCTAssertEqual(k.mood, "epic")
        XCTAssertEqual(k.actors.first?.kind, "car")
        XCTAssertEqual(k.action, "run")
    }

    func testLengthShapeQualityAndFrameRate() {
        XCTAssertEqual(VideoBrief.parse("make a 30 second video of fireworks").seconds, 30)
        XCTAssertEqual(VideoBrief.parse("1분짜리 우주 영상 만들어줘").seconds, 60)
        XCTAssertEqual(VideoBrief.parse("make a 1 minute 30 second video of the ocean").seconds, 90)
        XCTAssertEqual(VideoBrief.parse("make a ten minute video of a cat").seconds, VideoBrief.maxSeconds)
        XCTAssertEqual(VideoBrief.parse("make a short video of a dog").seconds, 6)
        XCTAssertEqual(VideoBrief.parse("make a video of a dog").seconds, 8)

        let v = VideoBrief.parse("make a vertical video for shorts of a cat in 1080p at 60fps")
        XCTAssertEqual(v.aspect, .portrait)
        XCTAssertEqual(v.height, 1080)
        XCTAssertEqual(v.fps, 60)
        XCTAssertEqual(v.pixelSize.width, 1080)
        XCTAssertEqual(v.pixelSize.height, 1920)
        XCTAssertEqual(VideoBrief.parse("세로 영상으로 고양이 만들어줘").aspect, .portrait)
        XCTAssertEqual(VideoBrief.parse("make a square video of a flower").aspect, .square)
        XCTAssertEqual(VideoBrief.parse("make a 16:9 video of a flower").pixelSize.width, 1280)
        // "HD-2D" is a style, not a resolution.
        let hd = VideoBrief.parse("make an HD-2D video of a village")
        XCTAssertEqual(hd.height, 720)
        XCTAssertFalse(hd.stated.contains("height"))
        XCTAssertEqual(VideoBrief.parse("4K 고화질로 산 영상").height, 2160)
        XCTAssertEqual(VideoBrief.parse("a cinematic video of a desert").fps, 24)
    }

    func testTitlesCaptionsAndNarration() {
        let b = VideoBrief.parse("make a video titled \"Moon Cat\" of a cat on the moon with narration")
        XCTAssertEqual(b.title, "Moon Cat")
        XCTAssertTrue(b.narration)
        XCTAssertEqual(b.setting, "moon")
        let c = VideoBrief.parse("make a birthday video with the text 'Happy birthday Mina' and balloons")
        XCTAssertEqual(c.caption, "Happy birthday Mina")
        XCTAssertEqual(c.actors.first?.kind, "balloon")
        let n = VideoBrief.parse("a robot that says \"Hello, world\" in a room")
        XCTAssertEqual(n.narrationText, "Hello, world")
        XCTAssertTrue(n.narration)
        let k = VideoBrief.parse("제목은 별빛 여행으로 해서 우주선이 우주를 나는 영상 만들어줘, 내레이션도 넣어줘")
        XCTAssertEqual(k.title, "별빛 여행")
        XCTAssertTrue(k.narration)
        XCTAssertEqual(k.actors.first?.kind, "spaceship")
        XCTAssertEqual(k.setting, "space")
        let t = VideoBrief.parse("make a short film called The Long Road Home with music")
        XCTAssertEqual(t.title, "The Long Road Home")
        XCTAssertTrue(t.story)
    }

    func testSoundPaceAndSources() {
        let b = VideoBrief.parse("a slow motion video of a whale swimming, no music")
        XCTAssertFalse(b.music)
        XCTAssertEqual(b.speed, 0.4, accuracy: 0.01)
        XCTAssertEqual(b.action, "swim")
        let k = VideoBrief.parse("음악 없이 타임랩스로 구름 영상")
        XCTAssertFalse(k.music)
        XCTAssertEqual(k.speed, 3, accuracy: 0.01)
        let real = VideoBrief.parse("make a documentary video about the Apollo moon landing with real footage")
        XCTAssertEqual(real.source, .internet)
        XCTAssertEqual(real.style, .realistic)
        XCTAssertEqual(real.topic, "the Apollo moon landing")
        XCTAssertEqual(VideoBrief.parse("make a video of a cat chasing a ball").topic, "cat ball chase")
    }

    func testKoreanWordsThatAreNotCharacters() {
        // "3개" is a count, "새" in "새 영상" means new, "나는" is "I", "배가 고파" is hunger.
        XCTAssertFalse(VideoBrief.parse("공 3개가 튀는 영상").actors.contains { $0.kind == "dog" })
        XCTAssertFalse(VideoBrief.parse("새 영상 만들어줘 고양이로").actors.contains { $0.kind == "bird" })
        XCTAssertFalse(VideoBrief.parse("나는 고양이 영상이 보고 싶어").actions.contains("fly"))
        XCTAssertEqual(VideoBrief.parse("숲에서 산책하는 강아지 영상").setting, "forest")
        XCTAssertEqual(VideoBrief.parse("숲에서 산책하는 강아지 영상").action, "walk")
    }

    func testEdits() {
        let base = VideoBrief.parse("make a 2D video of a cat chasing a ball in a meadow")
        XCTAssertTrue(VideoBrief.isEdit("make it longer"))
        XCTAssertTrue(VideoBrief.isEdit("now make it 3D"))
        XCTAssertTrue(VideoBrief.isEdit("밤으로 바꿔줘"))
        XCTAssertFalse(VideoBrief.isEdit("make a video of a dog"))
        XCTAssertFalse(VideoBrief.isEdit("make another video of a rocket"))

        let longer = base.applying(VideoBrief.parse("make it longer"))
        XCTAssertEqual(longer.seconds, 12)
        XCTAssertEqual(longer.style, .flat2D)
        let threeD = base.applying(VideoBrief.parse("now make it 3D at night"))
        XCTAssertEqual(threeD.style, .toon3D)
        XCTAssertEqual(threeD.timeOfDay, "night")
        XCTAssertEqual(threeD.actors.map(\.kind), ["cat", "ball"])
        XCTAssertEqual(threeD.setting, "meadow")
        let rain = base.applying(VideoBrief.parse("비 오게 해줘"))
        XCTAssertEqual(rain.weather, "rain")
        let dog = base.applying(VideoBrief.parse("add a dog too"))
        XCTAssertEqual(dog.actors.map(\.kind), ["cat", "ball", "dog"])
        let again = base.applying(VideoBrief.parse("another version"))
        XCTAssertNotEqual(again.seed, base.seed)
        let quiet = base.applying(VideoBrief.parse("without music"))
        XCTAssertFalse(quiet.music)
        XCTAssertEqual(quiet.actors.count, 2)
    }
}
