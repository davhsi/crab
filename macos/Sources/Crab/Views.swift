import AppKit
import CrabCore
import SwiftUI

// MARK: - Shared components

struct PillBadge: View {
    let text: String
    var color: Color = .green

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.75))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 1))
    }
}

struct Card<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .tracking(0.9)
                .foregroundStyle(.secondary)
            content
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
            )
    }
}

// MARK: - Permissions

struct PermissionsView: View {
    @ObservedObject var state: AppState
    var showReset: Bool = false

    var body: some View {
        VStack(spacing: 10) {
            permissionRow(
                icon: "mic.fill",
                title: "Microphone",
                subtitle: "Listens only while you hold your push-to-talk key. Audio is processed in memory and never saved.",
                granted: state.micPermission == .authorized,
                actionTitle: micActionTitle,
                action: { state.requestMicrophone() }
            )
            Divider()
            permissionRow(
                icon: "keyboard",
                title: "Accessibility",
                subtitle: "Lets Crab notice the push-to-talk key and insert text into the app you are using.",
                granted: state.accessibilityTrusted,
                actionTitle: state.accessibilityTrusted ? "Granted" : "Enable…",
                action: { state.requestAccessibility() }
            )
            if !state.accessibilityTrusted {
                HStack(alignment: .top, spacing: 8) {
                    Text("macOS only notices the switch after it is changed in System Settings. If Crab is already switched on there, this build is stale: toggle Crab off and on again, or use Reset & Retry.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if showReset {
                        Button("Reset & Retry") { state.resetPermissions() }
                            .controlSize(.small)
                    }
                    Button("Open System Settings") { state.openAccessibilitySettings() }
                        .controlSize(.small)
                }
            } else {
                switch state.hotkeyStatus {
                case .listening(let label):
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.green)
                        Text("\(label) is live — hold to talk, or double-tap for hands-free.")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(message)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if showReset {
                            Button("Reset & Retry") { state.resetPermissions() }
                                .controlSize(.small)
                        }
                    }
                case .inactive:
                    EmptyView()
                }
            }
        }
    }

    private var micActionTitle: String {
        switch state.micPermission {
        case .authorized: return "Granted"
        case .notDetermined: return "Allow"
        default: return "Open Settings"
        }
    }

    private func permissionRow(
        icon: String,
        title: String,
        subtitle: String,
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(granted ? Color.green : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .controlSize(.small)
                .disabled(granted)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var history: HistoryStore
    var onOpenHistory: (() -> Void)?

    @State private var aiAvailable: Bool = false
    @State private var aiDetail: String = ""

    init(state: AppState, onOpenHistory: (() -> Void)? = nil) {
        _state = ObservedObject(wrappedValue: state)
        _history = ObservedObject(wrappedValue: HistoryStore.shared)
        self.onOpenHistory = onOpenHistory
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                Card("Permissions") {
                    PermissionsView(state: state, showReset: true)
                }
                dictationCard
                cleanupCard
                vocabularyCard
                privacyCard
                modelCard
            }
            .padding(18)
        }
        .frame(width: 580, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            state.refreshPermissions()
            refreshAIStatus()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.55, blue: 0.35), Color(red: 0.92, green: 0.25, blue: 0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Crab")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                Text("Private, local dictation for your Mac")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            PillBadge(text: "100% on-device")
        }
    }

    private var dictationCard: some View {
        Card("Dictation") {
            settingRow(title: "Push-to-talk key", subtitle: state.settings.hotkey.hint) {
                Picker("", selection: $state.settings.hotkey) {
                    ForEach(HotkeyChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
            }
            Divider()
            settingRow(title: "Language", subtitle: "One 35 MB multilingual pack covers English, Spanish, Italian, and Portuguese.") {
                Picker("", selection: $state.settings.language) {
                    ForEach(state.languageOptions, id: \.code) { option in
                        Text(option.name).tag(option.code)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
            }
            Divider()
            settingRow(title: "Insert text by", subtitle: state.settings.insertMethod.detail) {
                Picker("", selection: $state.settings.insertMethod) {
                    ForEach(InsertMethod.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
            }
        }
    }

    private var cleanupCard: some View {
        Card("Cleanup") {
            settingRow(title: "Style", subtitle: state.settings.cleanupMode.detail) {
                Picker("", selection: $state.settings.cleanupMode) {
                    ForEach(CleanupMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
            }
            Divider()
            Toggle(isOn: $state.settings.useAppleIntelligence) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use on-device AI for polishing")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(aiSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(state.settings.cleanupMode == .off)
        }
    }

    private var aiSubtitle: String {
        if state.settings.cleanupMode == .off {
            return "Raw transcript mode skips cleanup entirely."
        }
        if aiAvailable {
            return "Apple Intelligence runs the rewrite on this Mac. If it is busy or refuses, Crab falls back to built-in rules."
        }
        return aiDetail
    }

    private var vocabularyCard: some View {
        Card("Vocabulary") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Custom words")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Names, products, or jargon the recognizer should know. Comma or line separated. Fed to the recognizer as context and to the cleanup prompt.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $state.settings.vocabulary)
                    .font(.system(size: 11.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1)))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Corrections")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Always fix a misheard word or phrase. One per line, written as: heard => write")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextEditor(text: $state.settings.replacements)
                    .font(.system(size: 11.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1)))
            }
        }
    }

    private var privacyCard: some View {
        Card("Privacy & local data") {
            Toggle(isOn: $state.settings.saveHistory) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save transcript history on this Mac")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Audio is never saved. History lives in ~/Library/Application Support/Crab/history.json.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Divider()
            Toggle(isOn: $state.settings.showOverlay) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show the floating dictation pill")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Live waveform and transcript at the bottom of the screen. Errors are still shown when this is off.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Divider()
            HStack(spacing: 8) {
                Button("Open History") { onOpenHistory?() }
                    .controlSize(.small)
                Button("Reveal Data Folder") { state.openDataFolder() }
                    .controlSize(.small)
                Spacer()
                Button("Clear History") { history.clear() }
                    .controlSize(.small)
                    .disabled(history.entries.isEmpty)
            }
        }
    }

    private var modelCard: some View {
        Card("Speech model") {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: modelIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(modelColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(modelTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(modelDetail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(state.modelDirectory)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.top, 2)
                }
                Spacer(minLength: 8)
                Button("Reveal in Finder") { state.openModelFolder() }
                    .controlSize(.small)
            }
            Text("No account, no API key, no telemetry, no network calls. tinyasr is Apache-2.0 and runs on your CPU — no GPU needed.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modelIcon: String {
        switch state.modelState {
        case .ready: return "checkmark.circle.fill"
        case .loading: return "arrow.triangle.2.circlepath"
        case .missing, .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var modelColor: Color {
        switch state.modelState {
        case .ready: return .green
        case .loading: return .secondary
        case .missing, .failed: return .orange
        }
    }

    private var modelTitle: String {
        switch state.modelState {
        case .ready(let languages): return "Ready — \(languages.count) languages in one pack"
        case .loading: return "Loading TinyASR…"
        case .missing: return "Speech model files not found"
        case .failed(let message): return "Could not load the model: \(message)"
        }
    }

    private var modelDetail: String {
        switch state.modelState {
        case .ready(let languages):
            let names = state.languageOptions.filter { languages.contains($0.code) }.map(\.name)
            return "\(names.joined(separator: " · ")) · TinyASR v\(TinyASRModel.libraryVersion) · 35 MB · \(TinyASRModel.performanceThreads()) performance threads"
        case .missing:
            return "Run scripts/fetch-models.sh from the repository, or copy en-es-it-pt.tzf, silero_vad.onnx, and tinypar.tpar here, then relaunch Crab."
        case .loading:
            return "Reading the local model files. First use may take a moment."
        case .failed:
            return "Check that the model files are intact and match TinyASR version \(TinyASRModel.libraryVersion)."
        }
    }

    private func settingRow<Control: View>(title: String, subtitle: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
    }

    private func refreshAIStatus() {
        let status = CleanupService.appleIntelligenceStatus
        aiAvailable = status.available
        aiDetail = status.detail
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @ObservedObject var state: AppState
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 1.0, green: 0.55, blue: 0.35), Color(red: 0.92, green: 0.25, blue: 0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 42, height: 42)
                        Image(systemName: "waveform")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Crab")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("Hold a key. Speak. Let go.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PillBadge(text: "100% on-device").padding(.top, 4)
                }

                Text("Wispr Flow–style dictation that runs entirely on your Mac. Powered by Telegram's TinyASR: one 35 MB model, no account, no cloud, and no audio ever leaves this device.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Card("Two permissions") {
                    PermissionsView(state: state, showReset: true)
                }

                Card("Try it") {
                    HStack(spacing: 7) {
                        Text("Hold").font(.system(size: 13, weight: .medium))
                        KeyCap(label: state.settings.hotkey.shortLabel)
                        Text("anywhere you can type, speak, then let go.")
                            .font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    Text(state.settings.hotkey.hint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !state.accessibilityTrusted {
                        Text("Without Accessibility, the push-to-talk key and auto-insert stay off. You can still start dictation from the menu bar; the result is copied to your clipboard.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Cleanup uses built-in rules, plus Apple Intelligence on-device when available. Nothing is ever uploaded.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    Text("Change the key, language, cleanup style, and vocabulary anytime in Settings.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Start dictating") { onDone() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .frame(width: 520, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { state.refreshPermissions() }
    }
}

// MARK: - History

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var copiedID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if store.entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No transcripts yet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Dictate something and it will show up here — only on this Mac.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(store.entries) { entry in
                            historyRow(entry)
                        }
                    }
                    .padding(12)
                }
            }
            Divider()
            HStack {
                Text("\(store.entries.count) transcripts · stored only on this Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear All") { store.clear() }
                    .controlSize(.small)
                    .disabled(store.entries.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .frame(width: 500, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.finalText)
                .font(.system(size: 12.5, weight: .medium))
                .textSelection(.enabled)
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(Self.dateFormatter.string(from: entry.date))
                if let appName = entry.appName, !appName.isEmpty {
                    Text("· \(appName)")
                }
                Text("· \(String(format: "%.1fs", entry.duration))")
                Text("· \(entry.cleanupEngine)")
                Spacer()
                Button(copiedID == entry.id ? "Copied" : "Copy") {
                    TextInserter.copyToClipboard(entry.finalText)
                    copiedID = entry.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedID == entry.id { copiedID = nil }
                    }
                }
                .controlSize(.mini)
                Button {
                    store.remove(entry.id)
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.mini)
                .buttonStyle(.borderless)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
