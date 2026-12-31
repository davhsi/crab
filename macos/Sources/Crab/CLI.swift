import CrabCore
import Foundation

/// Headless helpers: `Crab --version` and `Crab --transcribe <16 kHz mono WAV>`.
/// These share the exact same TinyASR bridge and cleanup pipeline as the app, which makes them handy for
/// benchmarking and verifying a model without granting any permissions.
enum CLI {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--version") {
            print("crab 0.1.0 · tinyasr \(TinyASRModel.libraryVersion) · threads \(TinyASRModel.performanceThreads())")
            return true
        }
        if args.contains("--gesture-selftest") {
            exit(runGestureSelfTest() ? 0 : 1)
        }
        if let index = args.firstIndex(of: "--clean-text"), index + 1 < args.count {
            var settings = CrabSettings()
            if let name = value(of: "--cleanup", in: args), let mode = CleanupMode(rawValue: name) {
                settings.cleanupMode = mode
            }
            settings.useAppleIntelligence = !args.contains("--rules")
            if let vocabulary = value(of: "--vocab", in: args) { settings.vocabulary = vocabulary }
            if let replacements = value(of: "--replace", in: args) {
                settings.replacements = replacements.replacingOccurrences(of: "\\n", with: "\n")
            }
            let result = runCleanup(args[index + 1], settings: settings)
            let note = result.note.map { " — \($0)" } ?? ""
            fputs("crab: cleanup=\(result.engine.label)\(note)\n", stderr)
            print(result.text)
            return true
        }
        guard let index = args.firstIndex(of: "--transcribe") else { return false }
        guard index + 1 < args.count else {
            fputs("usage: Crab --transcribe <audio.wav> [--language en] [--cleanup polish|professional|casual] [--raw] [--models <dir>]\n", stderr)
            exit(2)
        }
        let wavPath = args[index + 1]
        let language = value(of: "--language", in: args) ?? "en"
        let cleanupName = value(of: "--cleanup", in: args)
        let raw = args.contains("--raw")

        var paths: ModelPaths?
        if let modelsDir = value(of: "--models", in: args) {
            let dir = URL(fileURLWithPath: modelsDir, isDirectory: true)
            let lid = dir.appendingPathComponent(ModelLocator.lidFile)
            paths = ModelPaths(
                directory: dir,
                main: dir.appendingPathComponent(ModelLocator.packFile),
                vad: dir.appendingPathComponent(ModelLocator.vadFile),
                para: dir.appendingPathComponent(ModelLocator.paraFile),
                lid: FileManager.default.fileExists(atPath: lid.path) ? lid : nil,
                packName: "custom"
            )
        } else {
            paths = ModelLocator.locate()
        }
        guard let paths else {
            fputs("crab: speech model files not found. Run scripts/fetch-models.sh or pass --models <dir>.\n", stderr)
            exit(1)
        }

        do {
            let start = Date()
            let samples = try WAVReader.read(url: URL(fileURLWithPath: wavPath))
            let audioSeconds = Double(samples.count) / 16_000.0
            let transcript = try FileTranscriber.transcribe(samples: samples, language: language, paths: paths)
            let elapsed = Date().timeIntervalSince(start)
            fputs(String(format: "crab: %.2fs audio in %.2fs (%.0fx realtime)\n", audioSeconds, elapsed, audioSeconds / max(elapsed, 0.0001)), stderr)

            var settings = CrabSettings()
            settings.language = language
            if raw {
                settings.cleanupMode = .off
            } else if let cleanupName, let mode = CleanupMode(rawValue: cleanupName) {
                settings.cleanupMode = mode
            } else {
                settings.cleanupMode = .polish
            }

            let result = runCleanup(transcript, settings: settings)
            if let note = result.note { fputs("crab: \(note)\n", stderr) }
            fputs("crab: cleanup=\(result.engine.label)\n", stderr)
            print(result.text)
            return true
        } catch {
            fputs("crab: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    /// Headless check of the push-to-talk / double-tap timing state machine.
    private static func runGestureSelfTest() -> Bool {
        typealias Event = (time: TimeInterval, down: Bool)
        func timeline(_ events: [Event], activeAtDown: [Int: Bool] = [:]) -> [String] {
            var recognizer = HotkeyGestureRecognizer()
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            var out: [String] = []
            for (index, event) in events.enumerated() {
                let date = start.addingTimeInterval(event.time)
                let action: HotkeyGestureRecognizer.Action?
                if event.down {
                    action = recognizer.keyDown(at: date, isDictationActive: activeAtDown[index] ?? true)
                } else {
                    action = recognizer.keyUp(at: date)
                }
                guard let action else { continue }
                let name: String
                switch action {
                case .press: name = "press"
                case .release: name = "release"
                case .quickTap: name = "quickTap"
                case .handsFreeStart: name = "handsFreeStart"
                case .handsFreeStop: name = "handsFreeStop"
                }
                out.append("\(name)@\(String(format: "%.2f", event.time))")
            }
            return out
        }

        let scenarios: [(name: String, events: [Event], activeAtDown: [Int: Bool], expected: [String])] = [
            (
                "hold to talk",
                [(0, true), (0.80, false)], [:],
                ["press@0.00", "release@0.80"]
            ),
            (
                "single quick tap is dropped quietly",
                [(0, true), (0.10, false)], [:],
                ["press@0.00", "quickTap@0.10"]
            ),
            (
                "double-tap starts hands-free",
                [(0, true), (0.09, false), (0.45, true), (0.54, false)], [:],
                ["press@0.00", "quickTap@0.09", "handsFreeStart@0.45"]
            ),
            (
                "tap while hands-free stops it",
                [(0, true), (0.09, false), (0.45, true), (0.54, false), (2.00, true), (2.08, false)], [:],
                ["press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "handsFreeStop@2.00"]
            ),
            (
                "held second press behaves as push-to-talk",
                [(0, true), (0.09, false), (0.45, true), (1.20, false)], [:],
                ["press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "release@1.20"]
            ),
            (
                "expired hands-free does not swallow the next press",
                [(0, true), (0.09, false), (0.45, true), (0.54, false), (2.00, true), (2.60, false)], [4: false],
                ["press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "press@2.00", "release@2.60"]
            ),
            (
                "taps too far apart are not a double-tap",
                [(0, true), (0.10, false), (1.00, true), (1.10, false)], [:],
                ["press@0.00", "quickTap@0.10", "press@1.00", "quickTap@1.10"]
            ),
        ]

        var allPassed = true
        for scenario in scenarios {
            let got = timeline(scenario.events, activeAtDown: scenario.activeAtDown)
            if got == scenario.expected {
                print("PASS  \(scenario.name)")
            } else {
                allPassed = false
                print("FAIL  \(scenario.name)")
                print("      expected \(scenario.expected)")
                print("      got      \(got)")
            }
        }
        return allPassed
    }

    private static func value(of flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    private static func runCleanup(_ raw: String, settings: CrabSettings) -> CleanupResult {
        final class Box: @unchecked Sendable { var value: CleanupResult? }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            box.value = await CleanupService.clean(raw: raw, settings: settings)
            semaphore.signal()
        }
        semaphore.wait()
        return box.value ?? CleanupResult(text: raw, engine: .none)
    }
}
