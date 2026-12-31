import AppKit
import AVFoundation
import Combine
import CrabCore
import SwiftUI

enum ModelState: Equatable {
    case loading
    case ready(languages: [String])
    case missing
    case failed(String)
}

enum HotkeyStatus: Equatable {
    /// Accessibility isn't granted yet, so the tap can't be created.
    case inactive
    /// The event tap is running and waiting for the key.
    case listening(String)
    /// Accessibility is granted but the tap could not be created.
    case failed(String)
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var settings: CrabSettings {
        didSet {
            guard oldValue != settings else { return }
            SettingsStore.save(settings)
            onSettingsChange?(oldValue, settings)
        }
    }

    @Published var modelState: ModelState = .loading
    @Published var micPermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var accessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var hotkeyStatus: HotkeyStatus = .inactive

    let paths: ModelPaths?
    let modelDirectory: String

    var onSettingsChange: ((CrabSettings, CrabSettings) -> Void)?
    var onAccessibilityChange: ((Bool) -> Void)?

    private var permissionTimer: Timer?

    private init() {
        let loaded = SettingsStore.load()
        settings = loaded
        let located = ModelLocator.locate()
        paths = located
        modelDirectory = located?.directory.path ?? ModelLocator.appSupportModelsDir.path
        if located == nil { modelState = .missing }
        CrabLog.log("launch: bundle=\(Bundle.main.bundlePath) executable=\(Bundle.main.executablePath ?? "?")")
        CrabLog.log("launch: models=\(located?.directory.path ?? "NOT FOUND") accessibility=\(AXIsProcessTrusted()) mic=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) hotkey=\(loaded.hotkey.rawValue) onboardingDone=\(loaded.hasCompletedOnboarding)")
    }

    /// Watches TCC permissions so the UI updates as soon as the user flips a switch in System Settings.
    func startPermissionPolling() {
        guard permissionTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    func refreshPermissions() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic != micPermission {
            micPermission = mic
            CrabLog.log("permission: microphone -> \(mic.rawValue)")
        }
        let trusted = AXIsProcessTrusted()
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
            CrabLog.log("permission: accessibility -> \(trusted)")
            onAccessibilityChange?(trusted)
        }
    }

    /// Clears Crab's TCC entries and asks again. Fixes the common "switch looks on in System Settings
    /// but this build isn't actually trusted" state left behind by ad-hoc signed rebuilds.
    func resetPermissions() {
        CrabLog.log("permission: reset requested")
        let id = Bundle.main.bundleIdentifier ?? "app.crab.dictation"
        // Only reset the Accessibility-family grants; Microphone is a separate, user-visible prompt and
        // shouldn't be thrown away just because an ad-hoc rebuild invalidated Accessibility.
        for service in ["Accessibility", "ListenEvent"] {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            task.arguments = ["reset", service, id]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
        }
        refreshPermissions()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.refreshPermissions()
            self?.requestAccessibility()
        }
    }

    func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in self?.refreshPermissions() }
            }
        case .denied, .restricted:
            openMicrophoneSettings()
        default:
            break
        }
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissions()
    }

    /// Copies a privacy-safe diagnostic report (no transcript text) for bug reports.
    func copyDiagnostics() {
        var lines: [String] = []
        lines.append("Crab diagnostics")
        lines.append("version: 0.1.0 · tinyasr \(TinyASRModel.libraryVersion)")
        lines.append("bundle: \(Bundle.main.bundlePath)")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("accessibility: \(accessibilityTrusted) · hotkey: \(settings.hotkey.rawValue) · status: \(hotkeyStatus)")
        lines.append("microphone: \(micPermission.rawValue) · model: \(modelState) · modelDir: \(modelDirectory)")
        lines.append("frontmost: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") · crabActive: \(NSApp.isActive) · keyWindow: \(NSApp.keyWindow?.title ?? "none")")
        lines.append("")
        lines.append(CrabLog.readAll())
        TextInserter.copyToClipboard(lines.joined(separator: "\n"))
    }

    func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openModelFolder() {
        let dir = paths?.directory ?? ModelLocator.appSupportModelsDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    func openDataFolder() {
        let dir = ModelLocator.appSupportModelsDir.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    func setModelReady(languages: [String]) {
        if case .ready(let existing) = modelState, existing == languages { return }
        modelState = .ready(languages: languages)
    }

    func setModelFailed(_ message: String) {
        modelState = .failed(message)
    }

    func setModelMissing() {
        modelState = .missing
    }

    var languageOptions: [(code: String, name: String)] {
        let names = ["en": "English", "es": "Español", "it": "Italiano", "pt": "Português"]
        let codes: [String]
        if case .ready(let languages) = modelState, !languages.isEmpty {
            codes = languages
        } else {
            codes = ["en", "es", "it", "pt"]
        }
        return codes.map { ($0, names[$0] ?? $0) }
    }

    var micGranted: Bool { micPermission == .authorized }
}
