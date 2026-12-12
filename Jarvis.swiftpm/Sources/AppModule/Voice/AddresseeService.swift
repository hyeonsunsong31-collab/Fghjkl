import KyoraCore
import Foundation
import AVFoundation
import CallKit
import Contacts
import os

/// Decides, for each sentence heard while Kyora is awake, whether it was meant for Kyora or
/// for someone else (see `AddresseeDetector`), and learns from the user: the voice that talks to
/// Kyora, and corrections ("I was talking to you" / "너한테 한 말 아니야").
@MainActor
final class AddresseeService {
    private(set) var detector: AddresseeDetector
    private(set) var profile: VoiceProfile
    let attention = AttentionService()
    private let calls = CXCallObserver()
    private let records = RecordKeeper.shared

    struct Heard {
        var text: String
        var language: DetectedLanguage
        var features: [String: Double]
        var voice: VoiceFeatures?
        var at: Date
    }

    /// The last sentence set aside as someone else's, and the last one answered.
    private(set) var lastIgnored: Heard?
    private(set) var lastAccepted: Heard?
    private(set) var lastVerdict: AddresseeDetector.Verdict?
    /// The voice of the latest utterance, and when it ended.
    private var latestVoice: (features: VoiceFeatures, at: Date)?
    private var previousVoice: (features: VoiceFeatures, at: Date)?
    private var otherVoiceUntil = Date.distantPast
    private var forOthers: [Date] = []
    private var knownNames: [String] = []
    private var namesLoaded = false

    static let attentionKey = "JarvisAttention"

    init() {
        let saved: AddresseeDetector? = RecordKeeper.shared.setting("addressee")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(AddresseeDetector.self, from: $0) }
        detector = saved ?? AddresseeDetector()
        profile = RecordKeeper.shared.setting("voiceProfile")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(VoiceProfile.self, from: $0) } ?? VoiceProfile()
        // CI and tests: start from the default model every launch.
        if UserDefaults.standard.bool(forKey: "JarvisResetAddressee") {
            detector = AddresseeDetector()
            profile = VoiceProfile()
        }
        if let m = UserDefaults.standard.string(forKey: "JarvisAddresseeMode").flatMap(AddresseeDetector.Mode.init(rawValue:)) {
            detector.mode = m
        }
    }

    var mode: AddresseeDetector.Mode {
        get { detector.mode }
        set {
            detector.mode = newValue
            save()
            InputDiagnostics.shared.note("Addressee mode: " + newValue.rawValue)
        }
    }

    /// The optional camera cue ("look at me").
    var attentionEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.attentionKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.attentionKey) }
    }

    var voiceSummary: String {
        if profile.isReady {
            let pitch: Int = Int(profile.mean.count > 12 ? 100 * pow(2, profile.mean[12] / 12) : 0)
            return "learned from \(profile.count) utterances (pitch ≈ \(pitch) Hz)"
        }
        return "learning (\(profile.count) of 3 utterances)"
    }

    var correctionCount: Int { detector.corrections }

    // MARK: Voice

    /// The voice of an utterance that just ended. Kyora's own voice (heard while it speaks) is skipped.
    func noteVoice(_ features: VoiceFeatures, jarvisSpeaking: Bool) {
        guard !jarvisSpeaking else { return }
        let now = Date()
        previousVoice = latestVoice
        latestVoice = (features, now)
        if let pending = pendingEnrollment, now.timeIntervalSince(pending.at) < 6 {
            pendingEnrollment = nil
            enroll(features, pending.why)
            return
        }
        if let similarity = profile.similarity(features), similarity < 0.25 {
            otherVoiceUntil = now.addingTimeInterval(30)
            let shown: String = String(format: "%.2f", similarity)
            InputDiagnostics.shared.note("Voice: another voice (similarity " + shown + ")")
        } else if let previous = previousVoice, now.timeIntervalSince(previous.at) < 20,
                  profile.differentSpeakers(previous.features, features) {
            otherVoiceUntil = now.addingTimeInterval(30)
            InputDiagnostics.shared.note("Voice: two different voices in a row")
        }
    }

    /// The voice of the utterance just recognised (it ended a moment before the words arrived).
    private var currentVoice: VoiceFeatures? {
        guard let v = latestVoice, Date().timeIntervalSince(v.at) < 6 else { return nil }
        return v.features
    }

    /// Learn the user's voice from speech surely theirs (the wake phrase, their name for Kyora,
    /// push-to-talk, a correction): the utterance that just ended, or — when its measurement has
    /// not arrived yet (the wake phrase is caught mid-sentence) — the next one to arrive.
    func enrollCurrentVoice(_ why: String) {
        if let v = latestVoice, Date().timeIntervalSince(v.at) < 2.5 {
            enroll(v.features, why)
        } else {
            pendingEnrollment = (why, Date())
        }
    }
    private var pendingEnrollment: (why: String, at: Date)?

    private func enroll(_ voice: VoiceFeatures, _ why: String) {
        profile.add(voice)
        saveProfile()
        if profile.count <= 3 || profile.count % 10 == 0 {
            InputDiagnostics.shared.note("Voice profile: \(profile.count) utterances (\(why))")
        }
    }

    // MARK: Judging

    func judge(_ text: String, context base: AddresseeDetector.Context, speechFrom start: Date?, to end: Date?) -> AddresseeDetector.Verdict {
        loadNamesIfAllowed()
        var c = base
        let voice = currentVoice
        c.voiceMatch = voice.flatMap { profile.similarity($0) }
        c.otherVoiceRecently = Date() < otherVoiceUntil
        let now = Date()
        forOthers.removeAll { now.timeIntervalSince($0) > 30 }
        c.recentlyForOthers = forOthers.count
        c.onCall = calls.calls.contains { !$0.hasEnded }
        c.mediaPlaying = c.mediaPlaying || AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        c.knownNames = knownNames
        if attention.running {
            let from: Date = start ?? now.addingTimeInterval(-3)
            let to: Date = end ?? now
            c.attention = attention.attention(from: from, to: to)
        }
        let verdict = detector.judge(text, context: c)
        lastVerdict = verdict
        return verdict
    }

    /// Remember the decision (for corrections) and learn the voice from named speech.
    func noteDecision(_ verdict: AddresseeDetector.Verdict, text: String, language: DetectedLanguage) {
        let heard = Heard(text: text, language: language, features: verdict.features, voice: currentVoice, at: Date())
        if verdict.directed {
            lastAccepted = heard
            if verdict.namedJarvis { enrollCurrentVoice("named Kyora") }
        } else {
            lastIgnored = heard
            forOthers.append(Date())
        }
    }

    /// A sentence that bypassed the judgement (push-to-talk, typed) still counts as talking to Kyora.
    func noteDirected(_ text: String, language: DetectedLanguage) {
        lastAccepted = Heard(text: text, language: language, features: [:], voice: currentVoice, at: Date())
    }

    // MARK: Corrections

    /// "I was talking to you": the last sentence set aside (within 90 s) is returned to be carried
    /// out, and the model learns from it.
    func claimLastIgnored() -> Heard? {
        guard let ignored = lastIgnored, Date().timeIntervalSince(ignored.at) < 90 else { return nil }
        detector.learn(ignored.features, directed: true, text: ignored.text)
        if let voice = ignored.voice { enroll(voice, "correction") }
        lastIgnored = nil
        forOthers.removeAll()
        save()
        InputDiagnostics.shared.note("Addressee: learned that a sentence set aside was for me (\(detector.corrections) corrections)")
        return ignored
    }

    /// "I wasn't talking to you": the last sentence answered (within 60 s) was someone else's.
    func disownLastAccepted() -> Bool {
        guard let accepted = lastAccepted, Date().timeIntervalSince(accepted.at) < 60 else { return false }
        if !accepted.features.isEmpty {
            detector.learn(accepted.features, directed: false, text: accepted.text)
            save()
        }
        lastAccepted = nil
        forOthers.append(Date())
        InputDiagnostics.shared.note("Addressee: learned that a sentence I answered was not for me (\(detector.corrections) corrections)")
        return true
    }

    func resetLearning() {
        detector.resetLearning()
        profile = VoiceProfile()
        save()
        saveProfile()
        InputDiagnostics.shared.note("Addressee: learning reset")
    }

    // MARK: Camera cue

    func updateAttention(awake: Bool) {
        if attentionEnabled && awake {
            guard !attention.running else { return }
            Task { _ = await attention.start() }
        } else if attention.running {
            attention.stop()
        }
    }

    // MARK: Saving

    private func save() {
        guard let data = try? JSONEncoder().encode(detector), let text = String(data: data, encoding: .utf8) else { return }
        records.setSetting("addressee", text)
    }

    private func saveProfile() {
        guard let data = try? JSONEncoder().encode(profile), let text = String(data: data, encoding: .utf8) else { return }
        records.setSetting("voiceProfile", text)
    }

    /// First names of the user's contacts ("Sarah, …" / "민수야 …"), only if contacts access
    /// was already granted (never asks).
    private func loadNamesIfAllowed() {
        guard !namesLoaded else { return }
        namesLoaded = true
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return }
        Task { [weak self] in
            let list: [String] = await Task.detached(priority: .utility) { AddresseeService.contactNames() }.value
            self?.knownNames = list
        }
    }

    /// Given names and nicknames from Contacts (read off the main thread).
    nonisolated private static func contactNames() -> [String] {
        let store = CNContactStore()
        let keys = [CNContactGivenNameKey, CNContactNicknameKey] as [CNKeyDescriptor]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var names: Set<String> = []
        try? store.enumerateContacts(with: request) { contact, stop in
            for n in [contact.givenName, contact.nickname] where n.count >= 2 { names.insert(n) }
            if names.count >= 600 { stop.pointee = true }
        }
        return Array(names)
    }
}
