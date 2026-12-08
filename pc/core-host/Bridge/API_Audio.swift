import Foundation

// Audio core: voice activity detection (original thresholds), the ".kyora" voice effect, and voice
// signatures (who is speaking). PCM travels as little-endian Float32 in the binary section.

extension HostState {
    struct VADCreateParams: Codable { var marginDB: Double?; var minimumDB: Double?; var startFrames: Int?; var hangover: Double?; var maxSpeech: Double? }
    struct VADProcessParams: Codable { var h: String; var levelDB: Double; var duration: Double }
    struct VADResult: Codable {
        var event: String?
        var duration: Double?
        var isSpeaking: Bool
        var noiseFloorDB: Double
        var levelDB: Double
        var meter: Float
    }
    struct SamplesParams: Codable { var samples: Blob }
    struct FXSettingsDTO: Codable {
        var shimmerHz: Double?; var shimmerDepth: Double?
        var combMilliseconds: Double?; var combFeedback: Double?; var combMix: Double?
        var echoMilliseconds: Double?; var echoFeedback: Double?; var echoMix: Double?
        var roomMilliseconds: Double?; var roomMix: Double?
        var tail: Double?; var outputGain: Double?

        func settings(preset: String?) -> VoiceFX.Settings {
            var s = preset == "clean" ? VoiceFX.Settings.clean : VoiceFX.Settings.kyora
            if let v = shimmerHz { s.shimmerHz = v }
            if let v = shimmerDepth { s.shimmerDepth = v }
            if let v = combMilliseconds { s.combMilliseconds = v }
            if let v = combFeedback { s.combFeedback = v }
            if let v = combMix { s.combMix = v }
            if let v = echoMilliseconds { s.echoMilliseconds = v }
            if let v = echoFeedback { s.echoFeedback = v }
            if let v = echoMix { s.echoMix = v }
            if let v = roomMilliseconds { s.roomMilliseconds = v }
            if let v = roomMix { s.roomMix = v }
            if let v = tail { s.tail = v }
            if let v = outputGain { s.outputGain = v }
            return s
        }
    }
    struct FXCreateParams: Codable { var sampleRate: Double; var preset: String?; var settings: FXSettingsDTO? }
    struct FXProcessParams: Codable { var h: String; var samples: Blob }
    struct FXApplyParams: Codable { var samples: Blob; var sampleRate: Double; var preset: String?; var settings: FXSettingsDTO? }
    struct SamplesResult: Codable { var samples: Blob }
    struct OptionalFeatures: Codable { var value: VoiceFeatures? }
    struct ProfileCreateParams: Codable { var state: VoiceProfile? }
    struct ProfileAddParams: Codable { var h: String; var features: VoiceFeatures }
    struct ProfileInfo: Codable { var profile: VoiceProfile; var isReady: Bool }
    struct TwoVoicesParams: Codable { var h: String; var a: VoiceFeatures; var b: VoiceFeatures }

    func registerAudio() {
        rpc.on("vad.create") { [unowned self] (p: VADCreateParams) -> Handle in
            var v = VoiceActivityDetector()
            if let x = p.marginDB { v.marginDB = x }
            if let x = p.minimumDB { v.minimumDB = x }
            if let x = p.startFrames { v.startFrames = x }
            if let x = p.hangover { v.hangover = x }
            if let x = p.maxSpeech { v.maxSpeech = x }
            return self.store("vad", Box(v))
        }
        rpc.on("vad.process") { [unowned self] (p: VADProcessParams) -> VADResult in
            let v = try self.box(p.h, VoiceActivityDetector.self)
            let e = v.value.process(levelDB: p.levelDB, duration: p.duration)
            var name: String?
            var duration: Double?
            switch e {
            case .speechStarted?: name = "speechStarted"
            case .speechEnded(let d)?: name = "speechEnded"; duration = d
            case nil: break
            }
            return VADResult(event: name, duration: duration, isSpeaking: v.value.isSpeaking, noiseFloorDB: v.value.noiseFloorDB,
                             levelDB: v.value.levelDB, meter: v.value.meter)
        }
        rpc.on("vad.level", .pure) { (p: SamplesParams) in DoubleResult(value: VoiceActivityDetector.level(p.samples.floats)) }

        rpc.on("fx.create") { [unowned self] (p: FXCreateParams) -> Handle in
            let s = (p.settings ?? FXSettingsDTO()).settings(preset: p.preset)
            return self.store("fx", VoiceFX(sampleRate: p.sampleRate, settings: s))
        }
        rpc.on("fx.process") { [unowned self] (p: FXProcessParams) -> SamplesResult in
            SamplesResult(samples: Blob(floats: try self.get(p.h, VoiceFX.self).process(p.samples.floats)))
        }
        rpc.on("fx.flush") { [unowned self] (p: FreeParams) -> SamplesResult in
            SamplesResult(samples: Blob(floats: try self.get(p.h, VoiceFX.self).flush()))
        }
        rpc.on("fx.apply", .pure) { (p: FXApplyParams) -> SamplesResult in
            let s = (p.settings ?? FXSettingsDTO()).settings(preset: p.preset)
            return SamplesResult(samples: Blob(floats: VoiceFX.apply(p.samples.floats, sampleRate: p.sampleRate, settings: s)))
        }

        rpc.on("voice.features", .pure) { (p: SamplesParams) in OptionalFeatures(value: VoiceAnalyzer.features(p.samples.floats)) }
        rpc.on("voiceProfile.create") { [unowned self] (p: ProfileCreateParams) in self.store("voice", Box(p.state ?? VoiceProfile())) }
        rpc.on("voiceProfile.add") { [unowned self] (p: ProfileAddParams) -> ProfileInfo in
            let v = try self.box(p.h, VoiceProfile.self)
            v.value.add(p.features)
            return ProfileInfo(profile: v.value, isReady: v.value.isReady)
        }
        rpc.on("voiceProfile.similarity") { [unowned self] (p: ProfileAddParams) in
            OptionalDouble(value: try self.box(p.h, VoiceProfile.self).value.similarity(p.features))
        }
        rpc.on("voiceProfile.differentSpeakers") { [unowned self] (p: TwoVoicesParams) in
            BoolResult(value: try self.box(p.h, VoiceProfile.self).value.differentSpeakers(p.a, p.b))
        }
        rpc.on("voiceProfile.state") { [unowned self] (p: FreeParams) -> ProfileInfo in
            let v = try self.box(p.h, VoiceProfile.self).value
            return ProfileInfo(profile: v, isReady: v.isReady)
        }
    }
}
