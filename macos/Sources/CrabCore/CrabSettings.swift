import Foundation

public enum HotkeyChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case fn
    case rightOption
    case rightCommand
    case rightControl

    public var id: String { rawValue }

    /// macOS virtual key code of the physical modifier key (from Carbon's Events.h).
    public var keyCode: Int {
        switch self {
        case .fn: return 63
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        }
    }

    public var label: String {
        switch self {
        case .fn: return "Fn (Globe)"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fn: return "Fn"
        case .rightOption: return "Right ⌥"
        case .rightCommand: return "Right ⌘"
        case .rightControl: return "Right ⌃"
        }
    }

    public var hint: String {
        switch self {
        case .fn: return "Hold Fn to talk, or double-tap Fn to start and stop hands-free. Works with the built-in keyboard and most external keyboards."
        case .rightOption: return "Hold the right Option key to talk, or double-tap it for hands-free."
        case .rightCommand: return "Hold the right Command key to talk, or double-tap it for hands-free."
        case .rightControl: return "Hold the right Control key to talk, or double-tap it for hands-free."
        }
    }
}

public enum InsertMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case paste
    case type

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .paste: return "Paste (recommended)"
        case .type: return "Type keystrokes"
        }
    }

    public var detail: String {
        switch self {
        case .paste: return "Puts the text on the clipboard, presses ⌘V in the app you were using, then restores your clipboard."
        case .type: return "Types each character. Slower, but a good fallback for apps that block paste."
        }
    }
}

public enum CleanupMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case polish
    case professional
    case casual

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: return "Raw transcript"
        case .polish: return "Clean up"
        case .professional: return "Professional"
        case .casual: return "Casual"
        }
    }

    public var detail: String {
        switch self {
        case .off: return "Insert exactly what the speech engine heard. No filler removal, no rewriting."
        case .polish: return "Strip filler words and false starts, fix punctuation. Stays faithful to what you said."
        case .professional: return "Tighten the transcript into clear, polished prose for work."
        case .casual: return "Loosen the transcript into relaxed, everyday language."
        }
    }
}

public struct CrabSettings: Codable, Equatable, Sendable {
    public var hotkey: HotkeyChoice = .fn
    public var language: String = "en"
    public var insertMethod: InsertMethod = .paste
    public var cleanupMode: CleanupMode = .polish
    public var useAppleIntelligence: Bool = true
    public var vocabulary: String = ""
    public var replacements: String = ""
    public var saveHistory: Bool = true
    public var showOverlay: Bool = true
    public var hasCompletedOnboarding: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try c.decodeIfPresent(HotkeyChoice.self, forKey: .hotkey) ?? .fn
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        insertMethod = try c.decodeIfPresent(InsertMethod.self, forKey: .insertMethod) ?? .paste
        cleanupMode = try c.decodeIfPresent(CleanupMode.self, forKey: .cleanupMode) ?? .polish
        useAppleIntelligence = try c.decodeIfPresent(Bool.self, forKey: .useAppleIntelligence) ?? true
        vocabulary = try c.decodeIfPresent(String.self, forKey: .vocabulary) ?? ""
        replacements = try c.decodeIfPresent(String.self, forKey: .replacements) ?? ""
        saveHistory = try c.decodeIfPresent(Bool.self, forKey: .saveHistory) ?? true
        showOverlay = try c.decodeIfPresent(Bool.self, forKey: .showOverlay) ?? true
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
    }

    /// Words starting with this list get fed to the recognizer's context biasing and to the cleanup prompt.
    public var vocabularyList: [String] {
        vocabulary
            .split(whereSeparator: { ",\n;".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Lines like `tiny asr -> TinyASR` or `open ai => OpenAI`.
    public var replacementRules: [ReplacementRule] {
        replacements.split(separator: "\n").compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            for separator in ["=>", "->", "→"] {
                if let range = line.range(of: separator) {
                    let from = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                    let to = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !from.isEmpty { return ReplacementRule(from: from, to: to) }
                }
            }
            return nil
        }
    }
}

public struct ReplacementRule: Equatable, Sendable {
    public let from: String
    public let to: String
}

public enum SettingsStore {
    static let key = "crab.settings.v1"

    public static func load() -> CrabSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(CrabSettings.self, from: data) else {
            return CrabSettings()
        }
        return decoded
    }

    public static func save(_ settings: CrabSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
