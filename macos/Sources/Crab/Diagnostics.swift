import Foundation

/// Tiny append-only diagnostic log at ~/Library/Application Support/Crab/crab.log.
/// It records events (permissions, hotkey transitions, errors, timings) but never transcript text,
/// so a user can share it to debug "Crab isn't responding to my key" without leaking what they said.
enum CrabLog {
    private static let queue = DispatchQueue(label: "app.crab.log", qos: .utility)
    private static let maxBytes = 400_000
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Crab", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("crab.log") }

    static func log(_ message: String) {
        let line = "[\(timeFormatter.string(from: Date()))] \(message)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber,
               size.intValue > maxBytes {
                let rotated = directory.appendingPathComponent("crab.log.1")
                try? fm.removeItem(at: rotated)
                try? fm.moveItem(at: fileURL, to: rotated)
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: fileURL)
            }
        }
    }

    /// Everything currently in the log (plus the rotated tail), for "Copy Diagnostics".
    static func readAll() -> String {
        queue.sync {
            var parts: [String] = []
            let rotated = directory.appendingPathComponent("crab.log.1")
            if let text = try? String(contentsOf: rotated, encoding: .utf8) {
                parts.append("--- previous log ---\n" + String(text.suffix(8_000)))
            }
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                parts.append("--- current log ---\n" + text)
            }
            return parts.joined(separator: "\n")
        }
    }

    static func reset() {
        queue.async {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("crab.log.1"))
        }
    }
}
