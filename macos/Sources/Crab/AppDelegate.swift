import AppKit
import CrabCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let state = AppState.shared
    private let controller = DictationController.shared
    private let hotkey = HotkeyMonitor()

    private var statusItem: NSStatusItem?
    private var hotkeyInfoItem: NSMenuItem?
    private var toggleItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var hotkeyStartFailed = false

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A regular (Dock-visible) app: the menu bar icon can be pushed behind the notch on a crowded
        // menu bar, so the Dock icon is the reliable way back to Crab's windows.
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusItem()

        hotkey.onPress = { [weak self] in self?.controller.handleHotkeyDown() }
        hotkey.onRelease = { [weak self] in self?.controller.handleHotkeyUp() }
        hotkey.onQuickTap = { [weak self] in self?.controller.handleQuickTap() }
        hotkey.onHandsFreeStart = { [weak self] in self?.controller.handleHandsFreeStart() }
        hotkey.onHandsFreeStop = { [weak self] in self?.controller.handleHotkeyUp() }
        hotkey.isDictationActive = { [weak self] in self?.controller.isActiveForMenu ?? false }

        state.onAccessibilityChange = { [weak self] trusted in
            guard let self else { return }
            if trusted {
                self.startHotkey()
            } else {
                self.hotkey.stop()
                self.state.hotkeyStatus = .inactive
            }
        }
        state.onSettingsChange = { [weak self] old, new in
            guard let self else { return }
            if old.hotkey != new.hotkey, self.state.accessibilityTrusted {
                self.startHotkey()
            }
            self.statusItem?.button?.toolTip = "Crab — hold \(new.hotkey.shortLabel) to talk, or double-tap for hands-free"
        }

        state.startPermissionPolling()
        if state.accessibilityTrusted {
            startHotkey()
        } else {
            state.hotkeyStatus = .inactive
        }

        if let paths = state.paths {
            ASRService.shared.preload(paths: paths) { [weak self] result in
                switch result {
                case .success(let languages):
                    CrabLog.log("model: preloaded, languages=\(languages.joined(separator: ","))")
                    self?.state.setModelReady(languages: languages)
                case .failure(let error):
                    CrabLog.log("model: preload failed: \(error.localizedDescription)")
                    self?.state.setModelFailed(error.localizedDescription)
                }
            }
        } else {
            CrabLog.log("model: files not found")
            state.setModelMissing()
        }

        // First launch, or a permission is missing (e.g. after a rebuild changed the signature):
        // bring the setup window forward so the status is visible without hunting for the menu bar icon.
        if !state.settings.hasCompletedOnboarding || !state.accessibilityTrusted || state.micPermission != .authorized {
            DispatchQueue.main.async { [weak self] in self?.showOnboarding() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkey.stop()
        controller.cancel()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon (or reopening the app) when no window is visible: show setup if a permission
    /// is missing, otherwise open Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            let needsSetup = !state.settings.hasCompletedOnboarding || !state.accessibilityTrusted || state.micPermission != .authorized
            if needsSetup { showOnboarding() } else { openSettings() }
        }
        return true
    }

    // MARK: Hotkey

    private func startHotkey() {
        guard state.accessibilityTrusted else { return }
        let choice = state.settings.hotkey
        let ok = hotkey.start(choice: choice)
        hotkeyStartFailed = !ok
        if ok {
            state.hotkeyStatus = .listening(choice.shortLabel)
        } else {
            hotkey.stop()
            state.hotkeyStatus = .failed("Crab has Accessibility permission but couldn't start listening for \(choice.shortLabel). Quit and reopen Crab; if it persists, remove Crab from Privacy & Security → Accessibility and add it again.")
        }
    }

    // MARK: Main menu (needed for ⌘C/⌘V/⌘A in Settings and for the Dock icon's app menu)

    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "Crab")
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Crab", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        let setup = NSMenuItem(title: "Setup & Permissions…", action: #selector(openOnboarding), keyEquivalent: "")
        setup.target = self
        appMenu.addItem(setup)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Crab", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Crab", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = main
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "waveform.badge.mic", accessibilityDescription: "Crab")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Crab — hold \(state.settings.hotkey.shortLabel) to talk, or double-tap for hands-free"
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        let info = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        hotkeyInfoItem = info

        let toggle = NSMenuItem(title: "Start Dictation", action: #selector(toggleDictation), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        toggleItem = toggle

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let permissions = NSMenuItem(title: "Setup & Permissions…", action: #selector(openOnboarding), keyEquivalent: "")
        permissions.target = self
        menu.addItem(permissions)

        let history = NSMenuItem(title: "History…", action: #selector(openHistory), keyEquivalent: "")
        history.target = self
        menu.addItem(history)

        let copyLast = NSMenuItem(title: "Copy Last Transcript", action: #selector(copyLastTranscript), keyEquivalent: "")
        copyLast.target = self
        menu.addItem(copyLast)

        let diagnostics = NSMenuItem(title: "Copy Diagnostics", action: #selector(copyDiagnostics), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)

        let revealLog = NSMenuItem(title: "Reveal Log in Finder", action: #selector(revealLog), keyEquivalent: "")
        revealLog.target = self
        menu.addItem(revealLog)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Crab", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let settings = state.settings
        var info: String
        switch state.hotkeyStatus {
        case .inactive:
            info = "Accessibility needed for the \(settings.hotkey.shortLabel) key — open Setup & Permissions…"
        case .listening(let label):
            info = "Listening for \(label) — hold to talk, or double-tap for hands-free"
        case .failed:
            info = "Couldn't listen for \(settings.hotkey.shortLabel) — open Setup & Permissions…"
        }
        switch state.modelState {
        case .missing:
            info += " · model missing"
        case .failed:
            info += " · model failed to load"
        default:
            break
        }
        hotkeyInfoItem?.title = info
        toggleItem?.title = controller.isActiveForMenu ? "Stop Dictation" : "Start Dictation"
    }

    // MARK: Actions

    @objc private func toggleDictation() {
        controller.toggleFromMenu()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(state: state, onOpenHistory: { [weak self] in self?.openHistory() })
            let window = makeWindow(title: "Crab Settings", size: NSSize(width: 580, height: 660), content: view)
            window.delegate = self
            settingsWindow = window
        }
        showWindow(settingsWindow)
    }

    @objc private func openOnboarding() {
        showOnboarding()
    }

    @objc private func openHistory() {
        if historyWindow == nil {
            let view = HistoryView(store: HistoryStore.shared)
            let window = makeWindow(title: "Crab History", size: NSSize(width: 500, height: 460), content: view)
            historyWindow = window
        }
        showWindow(historyWindow)
    }

    @objc private func copyLastTranscript() {
        let text = controller.finishedText.isEmpty
            ? (HistoryStore.shared.entries.first?.finalText ?? "")
            : controller.finishedText
        guard !text.isEmpty else { return }
        TextInserter.copyToClipboard(text)
    }

    @objc private func copyDiagnostics() {
        state.copyDiagnostics()
    }

    @objc private func revealLog() {
        try? FileManager.default.createDirectory(at: CrabLog.directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: CrabLog.fileURL.path) {
            FileManager.default.createFile(atPath: CrabLog.fileURL.path, contents: nil)
        }
        NSWorkspace.shared.activateFileViewerSelecting([CrabLog.fileURL])
    }

    @objc private func quit() {
        CrabLog.log("quit requested")
        NSApp.terminate(nil)
    }

    // MARK: Windows

    private func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(state: state, onDone: { [weak self] in self?.finishOnboarding() })
            let window = makeWindow(title: "Welcome to Crab", size: NSSize(width: 520, height: 560), content: view)
            window.delegate = self
            onboardingWindow = window
        }
        showWindow(onboardingWindow)
    }

    private func finishOnboarding() {
        state.refreshPermissions()
        // Don't let the window close silently when the hotkey still can't work: explain and offer to open Settings.
        if !state.accessibilityTrusted {
            let alert = NSAlert()
            alert.messageText = "Accessibility is still off"
            alert.informativeText = "Without Accessibility, Crab can't notice the Fn key or type into other apps. Turn Crab on under System Settings → Privacy & Security → Accessibility, then come back here. The green checkmark below Accessibility shows when the hotkey is live."
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Continue without hotkey")
            if alert.runModal() == .alertFirstButtonReturn {
                state.requestAccessibility()
                state.openAccessibilitySettings()
                return
            }
        }
        if !state.settings.hasCompletedOnboarding {
            state.settings.hasCompletedOnboarding = true
        }
        onboardingWindow?.close()
        state.refreshPermissions()
        if state.accessibilityTrusted, !hotkey.isRunning { startHotkey() }
    }

    private func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> NSWindow {
        let hosting = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func showWindow(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === onboardingWindow, !state.settings.hasCompletedOnboarding {
            state.settings.hasCompletedOnboarding = true
        }
        if window === settingsWindow || window === onboardingWindow {
            state.refreshPermissions()
        }
        // An accessory app stays "active" after its last window closes, which would make the Fn key
        // look dead. Hand focus back to whatever app the user was in before.
        DispatchQueue.main.async {
            let visible = NSApp.windows.filter { $0.isVisible && !($0 is OverlayPanel) }
            if visible.isEmpty {
                CrabLog.log("windows: last Crab window closed — hiding app to return focus")
                NSApp.hide(nil)
            }
        }
    }
}
