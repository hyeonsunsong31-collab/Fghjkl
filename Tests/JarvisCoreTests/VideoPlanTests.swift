import XCTest
@testable import JarvisCore

/// Storyboards, motion and camera for generated videos.
final class VideoPlanTests: XCTestCase {
    private func plan(_ text: String) -> VideoPlan { VideoPlanner.plan(VideoBrief.parse(text)) }

    func testShotsCoverTheWholeVideo() {
        for text in ["make a 10 second video of a cat chasing a ball", "make a 3 second video of a dog", "make a 45 second story about a fox in the forest",
                     "make a video of mountains at sunset", "make a 20 second video of fireworks over the city", "고양이가 공을 쫓아가는 30초 영상"] {
            let p = plan(text)
            XCTAssertFalse(p.shots.isEmpty, text)
            XCTAssertEqual(p.shots.first?.start ?? -1, 0, accuracy: 1e-9, text)
            var t: Double = 0
            for s in p.shots {
                XCTAssertEqual(s.start, t, accuracy: 1e-6, text)
                XCTAssertGreaterThan(s.duration, 0.4, text)
                t += s.duration
            }
            XCTAssertEqual(t, p.duration, accuracy: 1e-6, text)
            XCTAssertEqual(p.frameCount, Int((p.duration * Double(p.fps)).rounded()), text)
        }
        XCTAssertEqual(plan("make a 3 second video of a dog").shots.count, 1)
        XCTAssertGreaterThanOrEqual(plan("make a 45 second story about a fox in the forest").shots.count, 6)
    }

    func testChaseStoryAndRoles() {
        let p = plan("make a 10 second video of a cat chasing a ball")
        XCTAssertEqual(p.shots.map(\.beat), ["notice", "chase", "catch"])
        let chase = p.shots[1]
        let cat = chase.actors.first { $0.kind == "cat" }!
        let ball = chase.actors.first { $0.kind == "ball" }!
        // The ball stays ahead of the cat during the chase, and both move right.
        for t in stride(from: 0.2, to: chase.duration, by: 0.5) {
            XCTAssertGreaterThan(VideoMotion.position(ball, at: t).x, VideoMotion.position(cat, at: t).x)
        }
        XCTAssertGreaterThan(VideoMotion.position(cat, at: chase.duration).x, VideoMotion.position(cat, at: 0).x + 1)
        XCTAssertEqual(chase.camera.focus, cat.id)
        // The catch ends in sparkles, hearts and a jump of joy.
        let catchShot = p.shots[2]
        XCTAssertTrue(catchShot.effects.contains { $0.kind == "sparkle" })
        let winner = catchShot.actors.first { $0.kind == "cat" }!
        XCTAssertEqual(winner.action(at: catchShot.duration - 0.1), "jump")
        XCTAssertEqual(p.shots[0].transitionIn, .fade)
        XCTAssertEqual(catchShot.transitionIn, .flash)
    }

    func testSettingsTimesAndExtrasFollowTheContent() {
        XCTAssertEqual(plan("a video of a whale").shots[0].setting, "underwater")
        XCTAssertEqual(plan("a video of a sailboat").shots[0].setting, "ocean")
        XCTAssertEqual(plan("a video of a spaceship").shots[0].setting, "space")
        XCTAssertEqual(plan("a video of a race car").shots[0].setting, "road")
        XCTAssertEqual(plan("a spooky video of a ghost").shots[0].timeOfDay, "night")
        XCTAssertEqual(plan("a video of fireworks").shots[0].timeOfDay, "night")
        let underwater = plan("a video of a whale")
        XCTAssertTrue(underwater.shots[0].actors.contains { $0.kind == "fish" && $0.id >= 100 })
        XCTAssertTrue(underwater.shots[0].effects.contains { $0.kind == "bubbles" })
        let rain = plan("a video of a dog walking in the rain at night")
        XCTAssertTrue(rain.shots[0].effects.contains { $0.kind == "rain" })
        XCTAssertTrue(rain.sounds.contains { $0.kind == "rain" })
    }

    func testRocketLaunchGoesToSpace() {
        let p = plan("make a realistic 12 second video of a rocket launch")
        XCTAssertEqual(p.style, .realistic)
        XCTAssertEqual(p.shots.map(\.beat), ["ignition", "ascent", "space"])
        XCTAssertEqual(p.shots[2].setting, "space")
        let rocket = p.shots[1].actors.first { $0.kind == "rocket" }!
        XCTAssertGreaterThan(VideoMotion.position(rocket, at: p.shots[1].duration).y, VideoMotion.position(rocket, at: 0).y + 10)
        XCTAssertTrue(p.shots[0].effects.contains { $0.kind == "smoke" })
        XCTAssertTrue(p.sounds.contains { $0.kind == "roar" })
        XCTAssertTrue(p.shots[2].actors.contains { $0.kind == "planet" })
    }

    func testNarrationTitlesAndSubtitles() {
        let p = plan("make a 15 second story about a cat chasing a ball with narration and subtitles")
        XCTAssertEqual(p.narration.count, p.shots.count)
        XCTAssertTrue(p.narration.allSatisfy { !$0.text.isEmpty && $0.end > $0.start })
        XCTAssertTrue(p.overlays.contains { $0.kind == .title && $0.text == "The Cat and the Ball" })
        XCTAssertEqual(p.overlays.filter { $0.kind == .subtitle }.count, p.narration.count)
        XCTAssertTrue(p.srt().contains("00:00:00,"))
        XCTAssertTrue(p.srt().contains(" --> "))

        let k = plan("고양이가 공을 쫓아가는 이야기를 내레이션과 함께 만들어줘")
        XCTAssertTrue(k.narration.allSatisfy { DesignVocabulary.containsHangul($0.text) })
        XCTAssertEqual(k.title, "고양이와 공")
        XCTAssertTrue(k.narration.contains { $0.text.contains("고양이가") || $0.text.contains("고양이") })

        let own = plan("make a video of a robot that says \"Hello there. I am Jarvis.\"")
        XCTAssertEqual(own.narration.map(\.text).joined(separator: " "), "Hello there. I am Jarvis.")

        let script = VideoScript(title: "Moon Walk", lines: ["Line one.", "Line two.", "Line three."])
        let scripted = VideoPlanner.plan(VideoBrief.parse("make a 12 second video of an astronaut walking on the moon with narration"), script: script)
        XCTAssertEqual(scripted.title, "Moon Walk")
        XCTAssertEqual(scripted.narration.first?.text, "Line one.")

        let titled = plan("make a video titled \"Hello\" of a dog with the text 'Happy birthday'")
        XCTAssertTrue(titled.overlays.contains { $0.kind == .title && $0.text == "Hello" })
        XCTAssertTrue(titled.overlays.contains { $0.kind == .caption && $0.text == "Happy birthday" })
        XCTAssertTrue(plan("make a video of a dog").overlays.isEmpty)
    }

    func testMusicAndSounds() {
        XCTAssertEqual(plan("a pixel art video of a knight").music?.genre, "chiptune")
        XCTAssertEqual(plan("an HD-2D video of a knight").music?.genre, "orchestral")
        XCTAssertEqual(plan("a realistic video of the ocean").music?.genre, "cinematic")
        XCTAssertEqual(plan("a 2D video of a cat with jazz music").music?.genre, "jazz")
        XCTAssertNil(plan("a video of a cat without music").music)
        XCTAssertEqual(plan("a sad video of a dog").music?.minor, true)
        let walk = plan("make a 6 second video of a dog walking in the park")
        let steps = walk.sounds.filter { $0.kind == "step" }
        XCTAssertGreaterThan(steps.count, 6)
        XCTAssertTrue(walk.sounds.contains { $0.kind == "birds" })
        XCTAssertTrue(plan("a video of a car driving").sounds.contains { $0.kind == "engine" })
        XCTAssertTrue(plan("a video of a cat without sound effects").sounds.isEmpty)
        let fireworks = plan("make a 10 second video of fireworks")
        XCTAssertGreaterThan(fireworks.sounds.filter { $0.kind == "bang" }.count, 5)
    }

    func testMotionAndPoses() {
        let p = plan("make a 6 second video of a dog walking")
        let dog = p.shots[0].actors.first { $0.kind == "dog" }!
        var phases: [Double] = []
        var previous = VideoMotion.position(dog, at: 0)
        for k in 1...30 {
            let t: Double = Double(k) * 0.1
            let pose = VideoMotion.pose(dog, at: t)
            XCTAssertTrue(pose.visible)
            XCTAssertTrue(pose.facingRight)
            XCTAssertGreaterThanOrEqual(pose.bob, 0)
            XCTAssertGreaterThan(pose.position.x, previous.x - 1e-9)
            previous = pose.position
            phases.append(pose.phase)
        }
        // The gait cycles: the phase wraps at least once in three seconds of walking.
        XCTAssertTrue(zip(phases, phases.dropFirst()).contains { $0 > $1 })
        let jump = plan("make a video of a rabbit jumping")
        let rabbit = jump.shots[0].actors.first { $0.kind == "rabbit" }!
        let heights = stride(from: 0.0, to: 2.0, by: 0.05).map { VideoMotion.pose(rabbit, at: $0).bob }
        XCTAssertGreaterThan(heights.max() ?? 0, 0.2)
        XCTAssertLessThan(heights.min() ?? 1, 0.05)
    }

    func testCameraFramesTheSubject() {
        let p = plan("make a 10 second video of a cat chasing a ball")
        for shot in p.shots {
            for t in stride(from: 0.0, through: shot.duration, by: shot.duration / 4) {
                let cam = VideoMotion.camera(shot, at: t, seed: p.seed)
                guard let cat = shot.actors.first(where: { $0.kind == "cat" }) else { continue }
                let pos = VideoMotion.position(cat, at: t)
                // The cat is inside the picture (flat projection of the view at the target).
                let halfHeight: Double = cam.viewHeight / 2
                let halfWidth: Double = halfHeight * 16 / 9
                XCTAssertLessThan(abs(pos.x - cam.target.x), halfWidth * 1.05, "\(shot.beat) t=\(t)")
                XCTAssertLessThan(abs(pos.y - cam.target.y), halfHeight * 1.2, "\(shot.beat) t=\(t)")
                XCTAssertGreaterThan(cam.viewHeight, VideoKinds.info("cat").height * 1.5)
                XCTAssertLessThan(cam.viewHeight, 12)
            }
        }
        let still = CameraState(target: P3(0, 1, 0), distance: 10, yaw: 0, pitch: 0, fov: 40, offset: P3.zero)
        XCTAssertEqual(still.eye.z, 10, accuracy: 1e-9)
        XCTAssertEqual(still.eye.y, 1, accuracy: 1e-9)
    }

    func testFadesAndEnvironmentLooks() {
        let p = plan("make a 10 second video of a cat chasing a ball")
        XCTAssertEqual(p.fade(at: 0).amount, 1, accuracy: 1e-9)
        XCTAssertEqual(p.fade(at: 2).amount, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(p.fade(at: p.duration - 0.05).amount, 0.8)
        let catchStart: Double = p.shots[2].start
        XCTAssertTrue(p.fade(at: catchStart + 0.05).white)
        let day = VideoEnvironment.look(setting: "meadow", timeOfDay: "day", weather: "clear")
        let night = VideoEnvironment.look(setting: "meadow", timeOfDay: "night", weather: "clear")
        XCTAssertLessThan(night.skyTop.luminance, day.skyTop.luminance * 0.3)
        XCTAssertGreaterThan(night.stars, 0.5)
        XCTAssertTrue(night.showMoon)
        let space = VideoEnvironment.look(setting: "space", timeOfDay: "night", weather: "rain")
        XCTAssertTrue(space.space)
        XCTAssertEqual(space.precipitation, "")
        XCTAssertEqual(VideoEnvironment.look(setting: "forest", timeOfDay: "day", weather: "snow").precipitation, "snow")
    }

    func testStoryboardText() {
        let p = plan("make a 10 second video of a cat chasing a ball")
        let en = p.storyboard(korean: false)
        XCTAssertEqual(en.count, 3)
        XCTAssertTrue(en[0].hasPrefix("Shot 1 (0.0–"))
        XCTAssertTrue(en[1].contains("the cat chases the ball"))
        let ko = p.storyboard(korean: true)
        XCTAssertTrue(ko[1].contains("고양이가 공을 쫓아갑니다"))
        XCTAssertEqual(KoreanParticles.subject("고양이"), "가")
        XCTAssertEqual(KoreanParticles.subject("곰"), "이")
        XCTAssertEqual(KoreanParticles.direction("숲"), "으로")
        XCTAssertEqual(KoreanParticles.direction("마을"), "로")
        XCTAssertEqual(KoreanParticles.direction("바다"), "로")
    }

    func testDeterministic() {
        let a = plan("make a 10 second video of a cat chasing a ball")
        let b = plan("make a 10 second video of a cat chasing a ball")
        XCTAssertEqual(a, b)
        let other = VideoPlanner.plan(VideoBrief.parse("make a 10 second video of a cat chasing a ball").applying(VideoBrief.parse("another version")))
        XCTAssertNotEqual(a.seed, other.seed)
        let data = try! JSONEncoder().encode(a)
        XCTAssertEqual(try! JSONDecoder().decode(VideoPlan.self, from: data), a)
    }
}
