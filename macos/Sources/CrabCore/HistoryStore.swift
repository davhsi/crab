import Combine
import Foundation

public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let date: Date
    public let rawText: String
    public let finalText: String
    public let duration: Double
    public let language: String
    public let cleanupEngine: String
    public let appName: String?

    public init(id: UUID = UUID(), date: Date = Date(), rawText: String, finalText: String, duration: Double, language: String, cleanupEngine: String, appName: String?) {
        self.id = id
        self.date = date
        self.rawText = rawText
        self.finalText = finalText
        self.duration = duration
        self.language = language
        self.cleanupEngine = cleanupEngine
        self.appName = appName
    }
}

/// Local-only transcript history. Never leaves this Mac.
public final class HistoryStore: ObservableObject {
    public static let shared = HistoryStore()
    @Published public private(set) var entries: [HistoryEntry] = []
    private let fileURL: URL
    private let limit = 300

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = base.appendingPathComponent("Crab/history.json")
        }
        load()
    }

    public func add(_ entry: HistoryEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    public func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    public func clear() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Crab: could not save history: \(error)")
        }
    }
}
