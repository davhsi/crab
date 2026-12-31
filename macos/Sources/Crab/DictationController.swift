import AppKit
import AVFoundation
import Combine
import CrabCore
import Foundation

enum DictationPhase: Equatable {
    case idle
    case preparing(String)
    case listening
    case finishing
    case done(title: String, detail: String?)
    case failed(String)
}

/// The state machine behind a single dictation: prepare model -> capture audio -> stream preview ->
/// final second pass -> on-device cleanup -> insert text -> show result. UI observes @Published fields.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    @Published var phase: DictationPhase = .idle
    @Published var liveText: String = ""
    @Published var finishedText: String = ""
    @Published var levels: [Float] = Array(repeating: 0, count: 24)
    @Published var elapsed: TimeInterval = 0
    /// True while dictation was started by a double-tap and keeps listening until the key is tapped again.
    @Published var handsFree = false

    private let asr = ASRService.shared
    private let audio = AudioCapture()
    private var liveBuilder = TranscriptBuilder()
    private(set) var isListening = false
    private(set) var isBusy = false
    private(set) var stopRequested = false

    /// True while a dictation is being prepared, recorded, or finalized (but not after the user asked to stop).
    var isActiveForMenu: Bool { isListening || (isBusy && !stopRequested) }

    private var startedAt: Date?
    private var targetApp: String?
    private var audioByteCount = 0
    private var peakLevel: Float = 0
    private var hideTask: Task<Void, Never>?
    private var maxDurationTask: Task<Void, Never>?
    private let maxDuration: TimeInterval = 300

    private init() {}

    /// Drives the overlay from a fixed state for `Crab --snapshot` previews and screenshots.
    func applyPreview(
        phase: DictationPhase,
        liveText: String = "",
        finishedText: String = "",
        levels: [Float] = [],
        elapsed: TimeInterval = 0,
        listening: Bool = false
    ) {
        self.phase = phase
        self.liveText = liveText
        self.finishedText = finishedText
        self.elapsed = elapsed
        self.isListening = listening
        if !levels.isEmpty { self.levels = levels }
    }

    // MARK: Triggers

    /// Push-to-talk key went down. Ignore it only while one of Crab's own windows (settings, onboarding, history)
    /// is key so those stay usable. We deliberately don't test NSApp.isActive: an accessory app can remain
    /// "active" with no windows, which used to swallow the first key presses after onboarding closed.
    func handleHotkeyDown() {
        guard !crabWindowIsKey else {
            CrabLog.log("dictation: hotkey ignored because Crab window is key (\(NSApp.keyWindow?.title ?? "?"))")
            return
        }
        start()
    }

    func handleHotkeyUp() {
        if isListening || (isBusy && !stopRequested) {
            stop()
        }
    }

    /// Second quick tap on the hotkey: start and keep listening after the key is released.
    func handleHandsFreeStart() {
        guard !crabWindowIsKey else {
            CrabLog.log("dictation: hotkey ignored because Crab window is key (\(NSApp.keyWindow?.title ?? "?"))")
            return
        }
        start(handsFree: true)
    }

    /// A single quick tap only began a speculative session; drop it quietly instead of showing an error.
    func handleQuickTap() {
        guard isListening || isBusy else { return }
        CrabLog.log("dictation: quick tap — cancelled before recording")
        cancel()
    }

    private var crabWindowIsKey: Bool {
        if let keyWindow = NSApp.keyWindow, !(keyWindow is OverlayPanel) { return true }
        return false
    }

    func toggleFromMenu() {
        if isListening || (isBusy && !stopRequested) {
            stop()
        } else {
            start()
        }
    }

    func cancel() {
        hideTask?.cancel()
        maxDurationTask?.cancel()
        audio.stop()
        asr.cancel()
        isListening = false
        isBusy = false
        stopRequested = false
        handsFree = false
        phase = .idle
        OverlayController.shared.hide()
    }

    // MARK: Start

    func start(handsFree: Bool = false) {
        guard !isListening, !isBusy else {
            CrabLog.log("dictation: start ignored (already active: listening=\(isListening) busy=\(isBusy))")
            return
        }
        hideTask?.cancel()
        hideTask = nil
        self.handsFree = handsFree

        let settings = AppState.shared.settings
        CrabLog.log("dictation: start (hotkey=\(settings.hotkey.rawValue) mode=\(handsFree ? "hands-free" : "hold") mic=\(AppState.shared.micPermission.rawValue) ax=\(AppState.shared.accessibilityTrusted) frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"))")
        guard let paths = AppState.shared.paths else {
            fail("Speech model files are missing. Run scripts/fetch-models.sh, then reopen Crab.", showOverlayAnyway: true)
            return
        }
        switch AppState.shared.micPermission {
        case .denied, .restricted:
            fail("Microphone access is off. Enable it in System Settings → Privacy & Security → Microphone.", showOverlayAnyway: true)
            return
        default:
            break
        }

        stopRequested = false
        isBusy = true
        liveBuilder = TranscriptBuilder()
        liveText = ""
        finishedText = ""
        elapsed = 0
        audioByteCount = 0
        peakLevel = 0
        levels = Array(repeating: 0, count: 24)
        startedAt = Date()
        targetApp = NSWorkspace.shared.frontmostApplication?.localizedName

        phase = .preparing("Warming up the on-device model…")
        if settings.showOverlay { OverlayController.shared.show() }

        if AppState.shared.micPermission == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    AppState.shared.refreshPermissions()
                    if granted {
                        if self.stopRequested { self.abortPreparation(); return }
                        self.beginSession(settings: settings, paths: paths)
                    } else {
                        self.fail("Microphone access was denied. Enable it in System Settings to dictate.", showOverlayAnyway: true)
                    }
                }
            }
        } else {
            beginSession(settings: settings, paths: paths)
        }
    }

    private func beginSession(settings: CrabSettings, paths: ModelPaths) {
        asr.begin(
            language: settings.language,
            vocabulary: settings.vocabularyList,
            paths: paths,
            onEvents: { [weak self] events in
                guard let self, self.isListening || self.isBusy else { return }
                self.consume(events)
            },
            completion: { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure(let error):
                    CrabLog.log("dictation: ASR session failed to start: \(error.localizedDescription)")
                    self.fail(error.localizedDescription)
                case .success(let languages):
                    CrabLog.log("dictation: ASR session ready (lang=\(settings.language), \(languages.count) languages)")
                    AppState.shared.setModelReady(languages: languages)
                    if self.stopRequested {
                        self.abortPreparation()
                    } else {
                        self.beginAudio(settings: settings)
                    }
                }
            }
        )
    }

    private func beginAudio(settings: CrabSettings) {
        guard !stopRequested else {
            abortPreparation()
            return
        }
        let asr = self.asr
        audio.onSamples = { [weak self] samples, level in
            // Realtime audio thread: hand off immediately.
            asr.push(samples)
            Task { @MainActor [weak self] in
                self?.receive(level: level, sampleCount: samples.count)
            }
        }
        do {
            try audio.start()
        } catch {
            CrabLog.log("dictation: microphone failed to start: \(error.localizedDescription)")
            asr.cancel()
            fail("Could not start the microphone: \(error.localizedDescription)")
            return
        }
        isBusy = false
        isListening = true
        elapsed = 0
        phase = .listening
        CrabLog.log("dictation: listening (mic running)")

        maxDurationTask?.cancel()
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(300 * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.stop() }
        }
    }

    private func abortPreparation() {
        asr.cancel()
        audio.stop()
        isBusy = false
        isListening = false
        stopRequested = false
        handsFree = false
        hideOverlayAndIdle()
    }

    // MARK: Live

    private func consume(_ events: [ASREvent]) {
        liveBuilder.apply(events)
        let text = liveBuilder.displayText
        if text != liveText { liveText = text }
    }

    private func receive(level: Float, sampleCount: Int) {
        guard isListening else { return }
        if audioByteCount == 0 { CrabLog.log("dictation: first microphone samples received") }
        audioByteCount += sampleCount
        peakLevel = max(peakLevel, level)
        elapsed = Date().timeIntervalSince(startedAt ?? Date())
        var next = levels
        next.removeFirst()
        // Fast attack, gentle release so the meter feels alive but not jittery.
        let previous = levels.last ?? 0
        next.append(max(level, previous * 0.80))
        levels = next
    }

    // MARK: Stop & finalize

    func stop() {
        CrabLog.log("dictation: stop requested (listening=\(isListening) busy=\(isBusy))")
        if isListening {
            finishListening()
        } else if isBusy {
            stopRequested = true
        }
    }

    private func finishListening() {
        guard isListening else { return }
        isListening = false
        isBusy = true
        maxDurationTask?.cancel()
        maxDurationTask = nil
        audio.stop()
        audio.onSamples = nil

        let settings = AppState.shared.settings
        let appName = targetApp
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        phase = .finishing
        CrabLog.log("dictation: finalizing (\(String(format: "%.1f", duration))s captured, \(audioByteCount) samples, peak level \(String(format: "%.2f", peakLevel))/1.0)")

        asr.finish { [weak self] builder in
            guard let self else { return }
            let raw = builder.text.trimmingCharacters(in: .whitespacesAndNewlines)
            CrabLog.log("dictation: ASR finished, raw transcript length=\(raw.count)")
            self.finishedText = raw
            if raw.isEmpty {
                let hint: String
                if self.peakLevel < 0.04 {
                    hint = "Didn't hear any speech — check your input mic or speak a little louder."
                } else if AppState.shared.settings.hotkey == .fn, self.handsFree {
                    hint = "Didn't catch that — speak a little louder and tap Fn when done."
                } else {
                    hint = "Didn't catch that — hold \(AppState.shared.settings.hotkey.shortLabel), speak, then let go."
                }
                self.fail(hint)
                return
            }
            if settings.showOverlay {
                self.liveText = builder.displayText
            }
            Task { @MainActor [weak self] in
                let result = await CleanupService.clean(raw: raw, settings: settings)
                guard let self else { return }
                guard !result.text.isEmpty else {
                    self.fail("Nothing was left after cleanup. Try Raw transcript mode.")
                    return
                }
                self.deliver(result, raw: raw, duration: duration, appName: appName, settings: settings)
            }
        }
    }

    private func deliver(_ result: CleanupResult, raw: String, duration: Double, appName: String?, settings: CrabSettings) {
        finishedText = result.text
        liveText = result.text

        let outcome = TextInserter.insert(result.text, method: settings.insertMethod)
        switch outcome {
        case .inserted: CrabLog.log("dictation: cleanup=\(result.engine.label) insert=inserted (\(settings.insertMethod.rawValue))")
        case .copiedToClipboard: CrabLog.log("dictation: cleanup=\(result.engine.label) insert=copiedToClipboard (accessibility not trusted)")
        case .failed(let why): CrabLog.log("dictation: cleanup=\(result.engine.label) insert=failed: \(why)")
        }

        if settings.saveHistory {
            let entry = HistoryEntry(
                rawText: raw,
                finalText: result.text,
                duration: duration,
                language: settings.language,
                cleanupEngine: result.engine.label,
                appName: appName
            )
            HistoryStore.shared.add(entry)
        }

        let seconds = String(format: "%.1fs of speech", duration)
        let engineDetail = [result.engine.label, seconds].joined(separator: " · ")
        handsFree = false
        switch outcome {
        case .inserted:
            phase = .done(title: "Inserted", detail: result.note ?? engineDetail)
            isBusy = false
            if !settings.showOverlay { OverlayController.shared.hide() }
            scheduleHide(after: 1.4)
        case .copiedToClipboard:
            phase = .done(title: "Copied to clipboard", detail: "Turn on Accessibility access to insert automatically.")
            isBusy = false
            OverlayController.shared.show()
            scheduleHide(after: 2.8)
        case .failed(let why):
            fail("Could not insert the text: \(why)")
        }
    }

    private func fail(_ message: String, showOverlayAnyway: Bool = false) {
        CrabLog.log("dictation: failed: \(message)")
        audio.stop()
        audio.onSamples = nil
        maxDurationTask?.cancel()
        maxDurationTask = nil
        isListening = false
        isBusy = false
        stopRequested = false
        handsFree = false
        phase = .failed(message)
        if showOverlayAnyway || AppState.shared.settings.showOverlay {
            OverlayController.shared.show()
        }
        scheduleHide(after: 3.2)
    }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                guard !self.isListening, !self.isBusy else { return }
                self.hideOverlayAndIdle()
            }
        }
    }

    private func hideOverlayAndIdle() {
        OverlayController.shared.hide()
        phase = .idle
    }
}
