import AVFoundation
import FoundationModels
import Photos
import ReplayKit
import Speech
import UIKit
import os

/// "Run a self-check" / "자가 진단해": Jarvis checks everything it depends on and repairs what it
/// can on the spot — listening that stopped, a stalled camera, screen sharing that iOS ended, the
/// voices — then says, for each remaining problem, exactly where it is fixed.
@MainActor
enum SelfCheck {
    struct Item {
        enum Level: Int { case ok, fixed, warning, problem }
        var level: Level
        var text: String

        var mark: String {
            switch level {
            case .ok: return "✓"
            case .fixed: return "🔧"
            case .warning: return "!"
            case .problem: return "✗"
            }
        }
    }

    struct Report {
        var items: [Item]
        /// Everything, one line per check (the chat message).
        var text: String
        /// A short summary to speak.
        var spoken: String
    }

    static func run(_ c: JarvisController, korean ko: Bool) async -> Report {
        var items: [Item] = []
        items.append(Item(level: .ok, text: (ko ? "실행 중인 빌드: " : "Running build: ") + BuildInfo.version))
        items.append(microphone(ko))
        items.append(speechPermission(ko))
        items += await recognisers(ko)
        items.append(await listening(c, ko))
        items += input(c, ko)
        items.append(languageModel(ko))
        items += await vision(c, ko)
        items.append(photos(ko))
        items.append(voices(c, ko))
        items.append(storage(ko))
        items += lastSession(c, ko)
        items.append(power(ko))
        return report(items, korean: ko)
    }

    // MARK: Checks

    private static func microphone(_ ko: Bool) -> Item {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return Item(level: .ok, text: ko ? "마이크 권한: 허용됨" : "Microphone permission: allowed")
        case .denied:
            return Item(level: .problem, text: ko ? "마이크 권한이 꺼져 있습니다 — 설정 › 개인정보 보호 및 보안 › 마이크에서 허용해 주십시오"
                                                  : "Microphone permission is off — allow it in Settings › Privacy & Security › Microphone")
        default:
            return Item(level: .warning, text: ko ? "마이크 권한을 아직 묻지 않았습니다 (자비스를 깨우면 묻습니다)"
                                                  : "Microphone permission not asked yet (it is asked when Jarvis wakes)")
        }
    }

    private static func speechPermission(_ ko: Bool) -> Item {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return Item(level: .ok, text: ko ? "음성 인식 권한: 허용됨" : "Speech recognition permission: allowed")
        case .denied, .restricted:
            return Item(level: .problem, text: ko ? "음성 인식 권한이 꺼져 있습니다 — 설정 › 개인정보 보호 및 보안 › 음성 인식에서 허용해 주십시오"
                                                  : "Speech recognition is off — allow it in Settings › Privacy & Security › Speech Recognition")
        default:
            return Item(level: .warning, text: ko ? "음성 인식 권한을 아직 묻지 않았습니다" : "Speech recognition permission not asked yet")
        }
    }

    struct RecogniserProbe: Sendable {
        var exists: Bool
        var available: Bool
        var onDevice: Bool
    }

    /// The classic recognisers' state, read off the main thread (asking whether on-device
    /// recognition is supported waits for the speech service).
    private static func recognisers(_ ko: Bool) async -> [Item] {
        var items: [Item] = []
        let languages: [(id: String, en: String, ko: String)] = [("ko-KR", "Korean", "한국어"), ("en-GB", "English", "영어")]
        for lang in languages {
            let name: String = ko ? lang.ko : lang.en
            let id: String = lang.id
            let found: RecogniserProbe = await withCheckedContinuation { (c: CheckedContinuation<RecogniserProbe, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let r = SFSpeechRecognizer(locale: Locale(identifier: id)) else {
                        c.resume(returning: RecogniserProbe(exists: false, available: false, onDevice: false))
                        return
                    }
                    c.resume(returning: RecogniserProbe(exists: true, available: r.isAvailable, onDevice: r.supportsOnDeviceRecognition))
                }
            }
            guard found.exists else {
                items.append(Item(level: .problem, text: ko ? "\(name) 음성 인식기가 이 기기에 없습니다" : "No \(name) speech recogniser on this device"))
                continue
            }
            if !found.available {
                items.append(Item(level: .warning, text: ko ? "\(name) 음성 인식기를 지금 쓸 수 없습니다 (잠시 후 다시 시도합니다)"
                                                            : "The \(name) recogniser is unavailable right now (it is retried)"))
            } else if !found.onDevice {
                items.append(Item(level: .warning, text: ko ? "\(name) 기기 내 인식 모델이 아직 없습니다 — 설정 › 일반 › 키보드 › 받아쓰기를 켜면 내려받습니다"
                                                            : "The on-device \(name) model is missing — turning on Settings › General › Keyboard › Dictation downloads it"))
            } else {
                items.append(Item(level: .ok, text: ko ? "\(name) 음성 인식: 기기 안에서 작동" : "\(name) speech recognition: on device"))
            }
        }
        return items
    }

    /// What the input check shows: the recogniser in use, the microphone signal, the text field.
    private static func input(_ c: JarvisController, _ ko: Bool) -> [Item] {
        let d = InputDiagnostics.shared
        let recogniserTitle: String = ko ? "인식기: " : "Recogniser: "
        let micTitle: String = ko ? "마이크 신호: " : "Microphone signal: "
        let wordsTitle: String = ko ? "마지막으로 알아들은 말: " : "Last words recognised: "
        let fieldTitle: String = ko ? "입력칸: " : "Text field: "
        let none: String = ko ? "아직 없음" : "none yet"
        let words: String = d.lastWords.map { d.stamp($0) } ?? none
        let wordsLevel: Item.Level = d.lastWords == nil ? .warning : .ok
        let fieldLevel: Item.Level = d.fieldSize.contains("narrow") ? .problem : .ok
        let more: String = ko ? "자세한 입력 점검: 대화창 아래 상태 줄을 누르십시오 (Logs › input.txt)"
                              : "Full input check: tap the status line under the chat (Logs › input.txt)"
        var items: [Item] = []
        items.append(Item(level: .ok, text: recogniserTitle + c.speechInput.diagnosticsSummary))
        items.append(Item(level: .ok, text: micTitle + c.speechInput.microphoneSummary))
        items.append(Item(level: wordsLevel, text: wordsTitle + words))
        items.append(Item(level: fieldLevel, text: fieldTitle + d.fieldSize))
        items.append(Item(level: .ok, text: more))
        return items
    }

    /// Listening that stopped while Jarvis is awake is restarted.
    private static func listening(_ c: JarvisController, _ ko: Bool) async -> Item {
        guard c.isAwake else {
            return Item(level: .ok, text: ko ? "듣기: 잠든 상태 (\"웨이크 업 자비스\"로 깨웁니다)" : "Listening: asleep (\"Wake up Jarvis\" wakes me)")
        }
        if c.micMuted {
            return Item(level: .warning, text: ko ? "마이크가 음소거되어 있습니다 (\"마이크 켜\")" : "The microphone is muted (\"unmute the mic\")")
        }
        if c.speechInput.isRunning && AudioEngineHub.shared.isCapturing {
            return Item(level: .ok, text: ko ? "듣기: 작동 중" : "Listening: working")
        }
        c.speechInput.ensureListening(restart: true)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let back: Bool = c.speechInput.isRunning && AudioEngineHub.shared.isCapturing
        Log.agent.info("Self-check: listening restarted (\(back ? "working" : "not yet", privacy: .public))")
        if back {
            return Item(level: .fixed, text: ko ? "듣기가 멈춰 있어서 다시 시작했습니다" : "Listening had stopped — restarted")
        }
        return Item(level: .problem, text: ko ? "듣기를 다시 시작하지 못했습니다 — 다른 앱이 마이크를 쓰고 있지 않은지 확인해 주십시오"
                                              : "Listening could not be restarted — check that no other app is using the microphone")
    }

    private static func languageModel(_ ko: Bool) -> Item {
        switch SystemLanguageModel.default.availability {
        case .available:
            return Item(level: .ok, text: ko ? "Apple Intelligence 언어 모델: 사용 가능" : "Apple Intelligence model: available")
        case .unavailable(let reason):
            let why: String
            switch reason {
            case .deviceNotEligible:
                why = ko ? "이 기기는 Apple Intelligence를 지원하지 않습니다 (명령·템플릿은 계속 작동합니다)"
                         : "This device does not support Apple Intelligence (commands and templates keep working)"
            case .appleIntelligenceNotEnabled:
                why = ko ? "Apple Intelligence가 꺼져 있습니다 — 설정 › Apple Intelligence 및 Siri에서 켜 주십시오"
                         : "Apple Intelligence is off — turn it on in Settings › Apple Intelligence & Siri"
            case .modelNotReady:
                why = ko ? "기기 내 언어 모델을 내려받는 중입니다 (Wi-Fi와 전원에 연결해 두십시오)"
                         : "The on-device model is still downloading (keep the device on Wi-Fi and power)"
            @unknown default:
                why = ko ? "기기 내 언어 모델을 쓸 수 없습니다" : "The on-device model is unavailable"
            }
            return Item(level: .warning, text: why)
        }
    }

    /// A camera that stopped delivering frames, or screen sharing iOS ended, is restarted.
    private static func vision(_ c: JarvisController, _ ko: Bool) async -> [Item] {
        var items: [Item] = []
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            items.append(Item(level: .warning, text: ko ? "카메라 권한이 꺼져 있습니다 (비전·손 인식에 필요) — 설정 › 개인정보 보호 및 보안 › 카메라"
                                                        : "Camera permission is off (needed for vision and hand tracking) — Settings › Privacy & Security › Camera"))
        default:
            break
        }
        if c.vision.isOn {
            let age: Double = c.vision.latest.map { Date().timeIntervalSince($0.date) } ?? .infinity
            if age > 15 {
                c.vision.stop()
                let ok = await c.vision.start()
                items.append(Item(level: ok ? .fixed : .problem,
                                  text: ok ? (ko ? "카메라 영상이 멈춰 있어서 카메라를 다시 켰습니다" : "The camera had stalled — restarted it")
                                           : c.vision.whyNotOn(korean: ko)))
            } else {
                items.append(Item(level: .ok, text: ko ? "카메라 비전: 작동 중" : "Camera vision: working"))
            }
        }
        if c.screenShare.isSharing && c.screenShare.liveCapture && !RPScreenRecorder.shared().isRecording {
            c.screenShare.stop()
            _ = await c.screenShare.start(korean: ko)
            items.append(Item(level: .fixed, text: ko ? "iOS가 화면 공유를 끝내서 다시 시작했습니다" : "iOS had ended screen sharing — restarted it"))
        } else if c.screenShare.isSharing {
            items.append(Item(level: .ok, text: ko ? "화면 공유: 작동 중" : "Screen sharing: working"))
        }
        return items
    }

    private static func photos(_ ko: Bool) -> Item {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized:
            return Item(level: .ok, text: ko ? "사진 권한: 전체 접근" : "Photos permission: full access")
        case .limited:
            return Item(level: .warning, text: ko ? "사진 접근이 '제한됨'입니다 — 공유한 스크린샷을 보려면 설정 › 개인정보 보호 및 보안 › 사진에서 전체 접근을 허용해 주십시오"
                                                  : "Photos access is limited — to see shared screenshots, allow full access in Settings › Privacy & Security › Photos")
        case .denied, .restricted:
            return Item(level: .warning, text: ko ? "사진 권한이 꺼져 있습니다 (스크린샷 공유·배경화면 저장에 필요)"
                                                  : "Photos permission is off (needed for shared screenshots and wallpapers)")
        default:
            return Item(level: .ok, text: ko ? "사진 권한: 필요할 때 묻습니다" : "Photos permission: asked when needed")
        }
    }

    /// The voices are reloaded in the background.
    private static func voices(_ c: JarvisController, _ ko: Bool) -> Item {
        VoiceCache.shared.refresh()
        let korean: Bool = VoiceCache.shared.cachedVoice(for: .korean) != nil
        let english: Bool = VoiceCache.shared.cachedVoice(for: .english) != nil
        if korean && english {
            return Item(level: .ok, text: ko ? "음성: 한국어·영어 준비됨 (Kokoro: \(c.kokoroStatus))" : "Voices: Korean and English ready (Kokoro: \(c.kokoroStatus))")
        }
        var missing: [String] = []
        if !korean { missing.append(ko ? "한국어" : "Korean") }
        if !english { missing.append(ko ? "영어" : "English") }
        let list = missing.joined(separator: ", ")
        return Item(level: .warning, text: ko ? "\(list) 시스템 음성이 아직 없습니다 — 설정 › 손쉬운 사용 › 읽기 및 말하기 › 음성에서 내려받을 수 있습니다"
                                              : "No \(list) system voice yet — download one in Settings › Accessibility › Read & Speak › Voices")
    }

    private static func storage(_ ko: Bool) -> Item {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let free: Int64 = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? -1
        guard free >= 0 else { return Item(level: .ok, text: ko ? "저장 공간: 확인할 수 없음" : "Storage: could not be read") }
        let text = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        if free < 1_000_000_000 {
            return Item(level: .warning, text: ko ? "저장 공간이 \(text)밖에 없습니다 — 모델·녹음 저장에 문제가 생길 수 있습니다"
                                                  : "Only \(text) of storage left — models and recordings may fail to save")
        }
        return Item(level: .ok, text: ko ? "저장 공간: \(text) 남음" : "Storage: \(text) free")
    }

    private static func lastSession(_ c: JarvisController, _ ko: Bool) -> [Item] {
        var items: [Item] = []
        if let report = CrashLog.previousReport, !report.isEmpty {
            let where_: String = report.split(separator: "\n").first.map { String($0) } ?? ""
            items.append(Item(level: .warning, text: ko ? "지난 세션이 비정상 종료되었습니다 (기록: \(where_)) — 기록 패널에 자세한 내용이 있습니다"
                                                        : "The last session ended abnormally (\(where_)) — details are in the history panel"))
        }
        let stalls = StallSampler.shared.recentReports
        if let latest = stalls.first {
            let firstLine: String = latest.split(separator: "\n").first.map { String($0) } ?? latest
            items.append(Item(level: .warning, text: ko ? "화면 멈춤을 \(stalls.count)번 기록했습니다 (\(firstLine)) — 파일 앱 › Jarvis › Logs › stalls.txt를 보내 주시면 고칠 수 있습니다"
                                                        : "Recorded \(stalls.count) screen freeze(s) (\(firstLine)) — Files › Jarvis › Logs › stalls.txt shows where"))
        } else if c.worstStall > 2 {
            let seconds = String(format: "%.1f", c.worstStall)
            items.append(Item(level: .warning, text: ko ? "이번 세션에 화면이 \(seconds)초 멈춘 적이 있습니다 (마지막 단계: \(CrashLog.lastMainStep))"
                                                        : "The screen froze for \(seconds) s once this session (last step: \(CrashLog.lastMainStep))"))
        }
        if items.isEmpty {
            items.append(Item(level: .ok, text: ko ? "이번·지난 세션: 멈춤이나 비정상 종료 없음" : "This and the last session: no freezes or crashes"))
        }
        return items
    }

    private static func power(_ ko: Bool) -> Item {
        let info = ProcessInfo.processInfo
        if info.thermalState == .serious || info.thermalState == .critical {
            return Item(level: .warning, text: ko ? "기기가 뜨겁습니다 — 3D와 신경망 시뮬레이션을 줄이고 있습니다" : "The device is hot — 3D and the neural simulation are being reduced")
        }
        if info.isLowPowerModeEnabled {
            return Item(level: .warning, text: ko ? "저전력 모드가 켜져 있습니다 — 백그라운드 청취가 줄어들 수 있습니다" : "Low Power Mode is on — background listening may be limited")
        }
        return Item(level: .ok, text: ko ? "온도·전원: 정상" : "Temperature and power: normal")
    }

    // MARK: Report

    static func report(_ items: [Item], korean ko: Bool) -> Report {
        let fixed = items.filter { $0.level == .fixed }.count
        let problems = items.filter { $0.level == .problem }.count
        let warnings = items.filter { $0.level == .warning }.count
        var lines: [String] = [ko ? "자가 진단 결과:" : "Self-check:"]
        for item in items.sorted(by: { $0.level.rawValue > $1.level.rawValue }) {
            lines.append("\(item.mark) \(item.text)")
        }
        let spoken: String
        if problems == 0 && warnings == 0 {
            spoken = fixed == 0
                ? (ko ? "모든 시스템이 정상입니다." : "All systems are working, sir.")
                : (ko ? "문제 \(fixed)개를 고쳤고, 이제 모든 시스템이 정상입니다." : "I fixed \(fixed) problem\(fixed == 1 ? "" : "s"), sir. Everything is working now.")
        } else {
            var parts: [String] = []
            if fixed > 0 { parts.append(ko ? "\(fixed)개를 고쳤습니다" : "I fixed \(fixed)") }
            if problems > 0 { parts.append(ko ? "직접 고치셔야 할 문제가 \(problems)개 있습니다" : "\(problems) need\(problems == 1 ? "s" : "") your attention") }
            if warnings > 0 { parts.append(ko ? "참고할 사항이 \(warnings)개 있습니다" : "\(warnings) note\(warnings == 1 ? "" : "s")") }
            spoken = ko ? "자가 진단을 마쳤습니다. " + parts.joined(separator: ", ") + ". 자세한 내용은 화면에 있습니다."
                        : "Self-check complete, sir. " + parts.joined(separator: ", ") + ". The details are on screen."
        }
        Log.agent.info("Self-check: \(items.count, privacy: .public) checks, \(fixed, privacy: .public) fixed, \(problems, privacy: .public) problems, \(warnings, privacy: .public) notes")
        return Report(items: items, text: lines.joined(separator: "\n"), spoken: spoken)
    }
}
