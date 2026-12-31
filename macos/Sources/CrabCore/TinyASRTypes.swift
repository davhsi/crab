import Foundation

public struct ASRWord: Codable, Equatable, Sendable {
    public let text: String
    public let join: Bool?
    public let start: Double?
    public let end: Double?

    public init(text: String, join: Bool? = nil, start: Double? = nil, end: Double? = nil) {
        self.text = text
        self.join = join
        self.start = start
        self.end = end
    }
}

public struct ASREvent: Codable, Sendable {
    public let type: String
    public let words: [ASRWord]?
    public let open: [ASRWord]?
    public let tail: [ASRWord]?

    public init(type: String, words: [ASRWord]? = nil, open: [ASRWord]? = nil, tail: [ASRWord]? = nil) {
        self.type = type
        self.words = words
        self.open = open
        self.tail = tail
    }
}

/// Accumulates tinyasr's streaming events into text, mirroring the spacing rules of the upstream web demo.
public struct TranscriptBuilder: Equatable, Sendable {
    public var committed: [ASRWord] = []
    public var open: [ASRWord] = []
    public var tail: [ASRWord] = []

    public init() {}

    public mutating func apply(_ events: [ASREvent]) {
        for event in events {
            switch event.type {
            case "commit":
                committed.append(contentsOf: event.words ?? [])
                open = []
                tail = []
            case "replace":
                // The paragraph model (tinypar) replaces the whole transcript with full-context paragraphs at finish.
                committed = event.words ?? []
                open = []
                tail = []
            case "partial":
                open = event.open ?? []
                tail = event.tail ?? []
            default:
                break // "eou" and future events don't change the text
            }
        }
    }

    public var hasText: Bool { !committed.isEmpty || !open.isEmpty || !tail.isEmpty }

    public var text: String {
        let frozen = Self.render(committed)
        var out = frozen
        if !open.isEmpty {
            if !committed.isEmpty && !(open.first?.join ?? false) { out += " " }
            out += Self.render(open)
        }
        if !tail.isEmpty {
            if (!committed.isEmpty || !open.isEmpty) && !(tail.first?.join ?? false) { out += " " }
            out += Self.render(tail)
        }
        return out
    }

    /// One-line preview for the overlay.
    public var displayText: String {
        text.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func render(_ words: [ASRWord]) -> String {
        var out = ""
        for (index, word) in words.enumerated() {
            if word.text == "\n" || word.text == "\n\n" {
                out += word.text
                continue
            }
            if index > 0 && !(word.join ?? false) { out += " " }
            out += word.text
        }
        return out
    }
}
