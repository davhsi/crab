import CrabCore
import Foundation

/// Owns the TinyASR model and the single live streaming session. All tinyasr calls happen on one
/// user-initiated serial queue, as recommended by the library, so the main thread and the realtime
/// audio thread never block on inference.
final class ASRService {
    static let shared = ASRService()

    private let queue = DispatchQueue(label: "app.crab.asr", qos: .userInitiated)
    private var model: TinyASRModel?
    private var session: OpaquePointer?
    private var builder = TranscriptBuilder()
    private var pending: [Float] = []
    private let chunkSize = 1600 // 100 ms at 16 kHz: smooth live preview without excessive re-decoding
    private var onEvents: (([ASREvent]) -> Void)?
    private(set) var languages: [String] = []

    private init() {}

    /// Loads the model ahead of the first dictation. Safe to call repeatedly.
    func preload(paths: ModelPaths, completion: @escaping (Result<[String], Error>) -> Void) {
        queue.async {
            do {
                let model = try self.loadedModel(for: paths)
                let languages = model.languages
                DispatchQueue.main.async { completion(.success(languages)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func loadedModel(for paths: ModelPaths) throws -> TinyASRModel {
        if let model, model.paths.identity == paths.identity { return model }
        let model = try TinyASRModel(paths: paths)
        self.model = model
        self.languages = model.languages
        return model
    }

    func begin(
        language: String,
        vocabulary: [String],
        paths: ModelPaths,
        onEvents: @escaping ([ASREvent]) -> Void,
        completion: @escaping (Result<[String], Error>) -> Void
    ) {
        queue.async {
            do {
                let model = try self.loadedModel(for: paths)
                if let existing = self.session {
                    TinyASRModel.freeSession(existing)
                    self.session = nil
                }
                let session = try model.makeSession(language: language, vocabulary: vocabulary)
                self.session = session
                self.builder = TranscriptBuilder()
                self.pending.removeAll(keepingCapacity: true)
                self.onEvents = onEvents
                let languages = model.languages
                DispatchQueue.main.async { completion(.success(languages)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    /// Feed 16 kHz mono samples. Non-blocking: audio is queued and processed in 100 ms chunks.
    func push(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        queue.async {
            guard self.session != nil else { return }
            self.pending.append(contentsOf: samples)
            self.drain(final: false)
        }
    }

    /// Flushes remaining audio, runs the full-context second pass, and returns the final transcript.
    /// `completion` is called on the main thread once the session has been released.
    func finish(completion: @escaping (TranscriptBuilder) -> Void) {
        queue.async {
            guard let session = self.session else {
                let current = self.builder
                DispatchQueue.main.async { completion(current) }
                return
            }
            self.drain(final: true)
            let events = TinyASRModel.finish(session: session)
            if !events.isEmpty {
                self.builder.apply(events)
                let handler = self.onEvents
                DispatchQueue.main.async { handler?(events) }
            }
            TinyASRModel.freeSession(session)
            self.session = nil
            self.onEvents = nil
            self.pending.removeAll(keepingCapacity: true)
            let transcript = self.builder
            DispatchQueue.main.async { completion(transcript) }
        }
    }

    /// Drops an in-progress session (used when dictation fails to start or is cancelled).
    func cancel() {
        queue.async {
            if let existing = self.session {
                TinyASRModel.freeSession(existing)
                self.session = nil
            }
            self.onEvents = nil
            self.pending.removeAll(keepingCapacity: true)
            self.builder = TranscriptBuilder()
        }
    }

    private func drain(final: Bool) {
        guard let session = self.session else { return }
        while pending.count >= chunkSize || (final && !pending.isEmpty) {
            let count = min(chunkSize, pending.count)
            let chunk = Array(pending.prefix(count))
            pending.removeFirst(count)
            let events = TinyASRModel.push(session: session, samples: chunk)
            guard !events.isEmpty else { continue }
            builder.apply(events)
            let handler = onEvents
            DispatchQueue.main.async { handler?(events) }
        }
    }
}
