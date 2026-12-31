import CTinyASR
import Foundation

public enum TinyASRError: LocalizedError {
    case loadFailed(String)
    case sessionFailed(String)
    case fileFailed(String)

    public var errorDescription: String? {
        switch self {
        case .loadFailed(let reason): return "Could not load the speech model: \(reason)"
        case .sessionFailed(let reason): return "Could not start recognition: \(reason)"
        case .fileFailed(let reason): return "Could not transcribe the audio: \(reason)"
        }
    }
}

/// One loaded TinyASR model. tinyasr takes exactly one language per recognition, so `languages` lists what
/// this pack supports (en, es, it, pt). Loading happens fully offline from local files.
public final class TinyASRModel {
    let pointer: OpaquePointer
    public let paths: ModelPaths
    public let languages: [String]

    public init(paths: ModelPaths) throws {
        self.paths = paths
        var err = [CChar](repeating: 0, count: 512)

        let loaded: OpaquePointer? = err.withUnsafeMutableBufferPointer { buf in
            let e = buf.baseAddress
            let n = buf.count
            return paths.main.path.withCString { asr in
                paths.vad.path.withCString { vad in
                    tinyasr_load_file(asr, vad, e, n)
                }
            }
        }
        guard let loaded else {
            throw TinyASRError.loadFailed(Self.errorText(err))
        }
        self.pointer = loaded

        var langs: [String] = []
        let count = tinyasr_lang_count(loaded)
        for i in 0..<count {
            if let c = tinyasr_lang(loaded, i) {
                langs.append(String(cString: c))
            }
        }
        self.languages = langs

        // Split the heavy matrix work across the performance cores, as recommended for Apple Silicon.
        tinyasr_set_threads(loaded, UInt32(Self.performanceThreads()))

        if FileManager.default.fileExists(atPath: paths.para.path) {
            var paraErr = [CChar](repeating: 0, count: 512)
            _ = paraErr.withUnsafeMutableBufferPointer { buf in
                paths.para.path.withCString { p in
                    tinyasr_set_para_file(loaded, p, buf.baseAddress, buf.count)
                }
            }
        }
    }

    deinit {
        tinyasr_free(pointer)
    }

    public static var libraryVersion: UInt32 { tinyasr_version() }

    public static func performanceThreads() -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0, value > 0 {
            return max(1, min(Int(value), 8))
        }
        return max(1, min(ProcessInfo.processInfo.activeProcessorCount, 4))
    }

    public func makeSession(language: String, vocabulary: [String]) throws -> OpaquePointer {
        var err = [CChar](repeating: 0, count: 512)
        let created: OpaquePointer? = err.withUnsafeMutableBufferPointer { buf in
            language.withCString { lang in
                tinyasr_session_new(pointer, lang, nil, 0, 0, buf.baseAddress, buf.count)
            }
        }
        guard let session = created else {
            throw TinyASRError.sessionFailed(Self.errorText(err))
        }
        let bias = vocabulary.joined(separator: ", ")
        if !bias.isEmpty {
            bias.withCString { c in
                tinyasr_session_set_context(session, c, nil, nil, 1.5)
            }
        }
        return session
    }

    public static func push(session: OpaquePointer, samples: [Float]) -> [ASREvent] {
        guard !samples.isEmpty else { return [] }
        let json: String? = samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return nil }
            guard let c = tinyasr_session_push(session, base, buf.count) else { return nil }
            return String(cString: c)
        }
        return decodeEvents(json)
    }

    public static func finish(session: OpaquePointer) -> [ASREvent] {
        guard let c = tinyasr_session_finish(session) else { return [] }
        return decodeEvents(String(cString: c))
    }

    public static func freeSession(_ session: OpaquePointer) {
        tinyasr_session_free(session)
    }

    public static func decodeEvents(_ json: String?) -> [ASREvent] {
        guard let json, !json.isEmpty, json != "[]", let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ASREvent].self, from: data)) ?? []
    }

    static func errorText(_ buffer: [CChar]) -> String {
        let text = buffer.withUnsafeBufferPointer { ptr -> String in
            guard let base = ptr.baseAddress else { return "" }
            return String(cString: base)
        }
        return text.isEmpty ? "unknown error" : text
    }
}

/// Whole-file full-context transcription (used by the CLI and tests). For long recordings this is fast:
/// roughly 50–100× realtime on Apple Silicon, with bounded memory.
public enum FileTranscriber {
    public static func transcribe(samples: [Float], language: String, paths: ModelPaths) throws -> String {
        let model = try TinyASRModel(paths: paths)
        var err = [CChar](repeating: 0, count: 512)
        let file: OpaquePointer? = err.withUnsafeMutableBufferPointer { buf in
            language.withCString { lang in
                tinyasr_file_new(model.pointer, lang, 0, buf.baseAddress, buf.count)
            }
        }
        guard let file else {
            throw TinyASRError.fileFailed(TinyASRModel.errorText(err))
        }
        defer { tinyasr_file_free(file) }

        var words: [ASRWord] = []
        func drain() {
            while let pointer = tinyasr_file_next(file) {
                let json = String(cString: pointer)
                if let data = json.data(using: .utf8),
                   let chunk = try? JSONDecoder().decode([ASRWord].self, from: data) {
                    words.append(contentsOf: chunk)
                }
            }
        }

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var offset = 0
            while offset < buf.count {
                let count = min(80_000, buf.count - offset)
                tinyasr_file_push(file, base + offset, count)
                drain()
                offset += count
            }
        }
        tinyasr_file_finish(file)
        drain()
        return TranscriptBuilder.render(words).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
