import ApplicationServices
import CrabCore
import Foundation

/// Global push-to-talk monitor built on a CGEventTap. It watches modifier key transitions:
/// hold the chosen key to talk, or double-tap it to start/stop hands-free dictation.
/// Requires Accessibility / Input Monitoring permission.
final class HotkeyMonitor {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var choice: HotkeyChoice = .fn
    private var isDown = false
    private var gesture = HotkeyGestureRecognizer()

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onQuickTap: (() -> Void)?
    var onHandsFreeStart: (() -> Void)?
    var onHandsFreeStop: (() -> Void)?
    var isDictationActive: (() -> Bool)?

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start(choice: HotkeyChoice) -> Bool {
        stop()
        self.choice = choice
        gesture.reset()
        let keyCode = choice.keyCode
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.tapDisabledByTimeout.rawValue) |
            (1 << CGEventType.tapDisabledByUserInput.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: crabHotkeyTapCallback,
            userInfo: userInfo
        ) else {
            CrabLog.log("hotkey: CGEvent.tapCreate returned nil for \(choice.rawValue) (keyCode \(keyCode)) — is Accessibility granted to this exact build?")
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CrabLog.log("hotkey: event tap running for \(choice.rawValue) (keyCode \(keyCode))")
        return true
    }

    func stop() {
        if tap != nil { CrabLog.log("hotkey: event tap stopped") }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        runLoopSource = nil
        tap = nil
        isDown = false
        gesture.reset()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            CrabLog.log("hotkey: tap disabled by system (type \(type.rawValue)), re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            let wasDown = isDown
            isDown = false
            if wasDown, let action = gesture.interrupted() {
                log(action)
                dispatch(action)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .flagsChanged else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Trace every modifier transition we care about so "the key does nothing" can be diagnosed from the log.
        if [63, 61, 54, 62].contains(keyCode) {
            CrabLog.log(String(format: "hotkey: flagsChanged key=%d flags=0x%llx choice=%@", keyCode, flags.rawValue, choice.rawValue))
        }

        guard keyCode == choice.keyCode else { return Unmanaged.passUnretained(event) }

        let nowDown: Bool
        switch choice {
        case .fn: nowDown = flags.contains(.maskSecondaryFn)
        case .rightOption: nowDown = flags.contains(.maskAlternate)
        case .rightCommand: nowDown = flags.contains(.maskCommand)
        case .rightControl: nowDown = flags.contains(.maskControl)
        }

        if nowDown != isDown {
            isDown = nowDown
            let action: HotkeyGestureRecognizer.Action?
            if nowDown {
                action = gesture.keyDown(at: Date(), isDictationActive: isDictationActive?() ?? true)
            } else {
                action = gesture.keyUp(at: Date())
            }
            if let action {
                log(action)
                dispatch(action)
            }
        }

        // Swallow the Fn/Globe key so macOS doesn't also open the emoji picker or system dictation.
        if choice == .fn {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    private func log(_ action: HotkeyGestureRecognizer.Action) {
        switch action {
        case .press:
            CrabLog.log("hotkey: press \(choice.rawValue)")
        case .release:
            CrabLog.log("hotkey: release \(choice.rawValue)")
        case .quickTap:
            CrabLog.log("hotkey: quick tap \(choice.rawValue) — waiting for a second tap")
        case .handsFreeStart:
            CrabLog.log("hotkey: double-tap \(choice.rawValue) — hands-free start")
        case .handsFreeStop:
            CrabLog.log("hotkey: press \(choice.rawValue) — hands-free stop")
        }
    }

    private func dispatch(_ action: HotkeyGestureRecognizer.Action) {
        let press = onPress
        let release = onRelease
        let quickTap = onQuickTap
        let handsFreeStart = onHandsFreeStart
        let handsFreeStop = onHandsFreeStop
        DispatchQueue.main.async {
            switch action {
            case .press: press?()
            case .release: release?()
            case .quickTap: quickTap?()
            case .handsFreeStart: handsFreeStart?()
            case .handsFreeStop: handsFreeStop?()
            }
        }
    }
}

private func crabHotkeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return monitor.handle(type: type, event: event)
}
