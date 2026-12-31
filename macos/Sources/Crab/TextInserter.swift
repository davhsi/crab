import AppKit
import ApplicationServices
import Carbon
import CrabCore

enum InsertOutcome {
    case inserted
    case copiedToClipboard
    case failed(String)

    var isInserted: Bool {
        if case .inserted = self { return true }
        return false
    }
}

/// Inserts text into whatever app is frontmost. Uses only Accessibility (CGEvent), never Apple Events or the network.
@MainActor
enum TextInserter {
    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    static func insert(_ text: String, method: InsertMethod) -> InsertOutcome {
        guard !text.isEmpty else { return .failed("empty text") }
        guard AXIsProcessTrusted() else {
            copyToClipboard(text)
            return .copiedToClipboard
        }
        switch method {
        case .paste: return paste(text)
        case .type: return typeText(text)
        }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: Paste

    private struct SavedItem {
        var data: [(NSPasteboard.PasteboardType, Data)]
    }

    private static func snapshotClipboard() -> [SavedItem] {
        guard let items = NSPasteboard.general.pasteboardItems else { return [] }
        var saved: [SavedItem] = []
        for item in items {
            var types: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    types.append((type, data))
                }
            }
            if !types.isEmpty { saved.append(SavedItem(data: types)) }
        }
        return saved
    }

    private static func restoreClipboard(_ saved: [SavedItem]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard !saved.isEmpty else { return }
        let items: [NSPasteboardItem] = saved.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry.data {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    private static func paste(_ text: String) -> InsertOutcome {
        let pasteboard = NSPasteboard.general
        let saved = snapshotClipboard()

        pasteboard.clearContents()
        // Ask clipboard managers to skip this temporary entry.
        pasteboard.declareTypes([
            .string,
            NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
            NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        ], owner: nil)
        pasteboard.setString(text, forType: .string)

        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            restoreClipboard(saved)
            return .failed("could not create keyboard events")
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)

        // Give the target app a moment to read the pasteboard, then put the user's clipboard back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            restoreClipboard(saved)
        }
        return .inserted
    }

    // MARK: Typing

    private static func typeText(_ text: String) -> InsertOutcome {
        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            return .failed("could not create keyboard event source")
        }
        var chunk = ""
        var chunkUnits = 0

        func flush() {
            guard !chunk.isEmpty else { return }
            let utf16 = Array(chunk.utf16)
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { continue }
                utf16.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: base)
                    }
                }
                event.post(tap: .cghidEventTap)
            }
            usleep(4_000)
            chunk = ""
            chunkUnits = 0
        }

        for character in text {
            let units = character.utf16.count
            if chunkUnits + units > 20 { flush() }
            chunk.append(character)
            chunkUnits += units
        }
        flush()
        return .inserted
    }
}
