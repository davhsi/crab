import AppKit
import Combine
import CrabCore
import QuartzCore
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A borderless, click-through, non-activating panel that floats over every app without stealing focus.
@MainActor
final class OverlayController {
    static let shared = OverlayController()

    private var panel: OverlayPanel?
    static let panelSize = NSSize(width: 420, height: 82)

    private init() {}

    func show() {
        if panel == nil { build() }
        guard let panel else { return }
        position(panel)
        if !panel.isVisible || panel.alphaValue < 0.99 {
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                if panel.alphaValue < 0.01 { panel.orderOut(nil) }
            }
        })
    }

    private func build() {
        let root = OverlayView(controller: DictationController.shared, state: AppState.shared)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: Self.panelSize)

        let panel = OverlayPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        self.panel = panel
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: visible.midX - Self.panelSize.width / 2,
            y: visible.minY + 44
        )
        panel.setFrameOrigin(origin)
    }
}

/// Compact dark pill: a thin status header over one content row. Sized to stay out of the way.
struct OverlayView: View {
    @ObservedObject var controller: DictationController
    @ObservedObject var state: AppState

    static let size = CGSize(width: 420, height: 82)

    private let accent = Color(red: 1.0, green: 0.45, blue: 0.32)
    private let panelBackground = Color(red: 0.07, green: 0.07, blue: 0.088)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            content
        }
        .padding(.horizontal, 15)
        .padding(.top, 10)
        .padding(.bottom, 11)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(panelBackground.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            headerIcon
            Text(headerTitle)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .tracking(0.9)
                .foregroundStyle(Color.white.opacity(0.58))
            Spacer(minLength: 4)
            if controller.isListening {
                Text(timeString)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.5))
                Text(state.settings.hotkey.shortLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
            } else if case .done(_, let detail) = controller.phase {
                Text(detail ?? "")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .frame(height: 13)
    }

    @ViewBuilder
    private var headerIcon: some View {
        switch controller.phase {
        case .listening:
            Circle().fill(accent).frame(width: 6, height: 6)
                .shadow(color: accent.opacity(0.8), radius: 3)
        case .preparing, .finishing:
            ProgressView()
                .controlSize(.mini)
                .tint(Color.white.opacity(0.8))
                .scaleEffect(0.6)
                .frame(width: 8, height: 8)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(red: 0.40, green: 0.86, blue: 0.56))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.orange)
        case .idle:
            EmptyView()
        }
    }

    private var headerTitle: String {
        switch controller.phase {
        case .listening: return "LISTENING"
        case .preparing: return "GETTING READY"
        case .finishing: return "POLISHING"
        case .done(let title, _): return title.uppercased()
        case .failed: return "HEADS UP"
        case .idle: return ""
        }
    }

    private var timeString: String {
        let total = max(0, Int(controller.elapsed))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch controller.phase {
        case .listening:
            listeningContent
        case .preparing(let message):
            messageContent(message)
        case .finishing:
            finishingContent
        case .done(let title, let detail):
            doneContent(title: title, detail: detail)
        case .failed(let message):
            messageContent(message)
        case .idle:
            EmptyView()
        }
    }

    private var listeningContent: some View {
        HStack(alignment: .center, spacing: 10) {
            WaveformView(levels: controller.levels, accent: accent)
                .frame(width: 54, height: 20)
            Text(controller.liveText.isEmpty ? listeningPlaceholder : controller.liveText)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(controller.liveText.isEmpty ? 0.36 : 0.96))
                .lineLimit(2)
                .truncationMode(.head)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.1), value: controller.liveText)
        }
        .frame(maxHeight: 44)
    }

    private var listeningPlaceholder: String {
        let key = state.settings.hotkey.shortLabel
        if controller.handsFree {
            return state.settings.hotkey == .fn
                ? "Speak now — tap Fn again when done"
                : "Speak now — tap \(key) again when done"
        }
        return "Speak now — release \(key) when done"
    }

    private var finishingContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(controller.liveText.isEmpty ? "Polishing your words…" : controller.liveText)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.78))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(finishingCaption)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.42))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: 44, alignment: .topLeading)
    }

    private var finishingCaption: String {
        let mode = state.settings.cleanupMode
        if mode == .off { return "Running the accurate second pass…" }
        if state.settings.useAppleIntelligence, CleanupService.appleIntelligenceStatus.available {
            return "Second pass + on-device Apple Intelligence…"
        }
        return "Second pass + built-in cleanup…"
    }

    @ViewBuilder
    private func doneContent(title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(controller.finishedText)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.96))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if title == "Copied to clipboard", let detail {
                Text(detail)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 44, alignment: .topLeading)
    }

    private func messageContent(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.9))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: 44, alignment: .leading)
    }
}

struct WaveformView: View {
    var levels: [Float]
    var accent: Color

    var body: some View {
        GeometryReader { geometry in
            let bars = Array(levels.suffix(14))
            let count = max(bars.count, 1)
            let gap: CGFloat = 2.5
            let width = max(1.5, (geometry.size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: gap) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, level in
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 1.0, green: 0.66, blue: 0.38), accent],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: width, height: barHeight(level, maxHeight: geometry.size.height))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .animation(.easeOut(duration: 0.09), value: levels)
        }
    }

    private func barHeight(_ level: Float, maxHeight: CGFloat) -> CGFloat {
        let shaped = pow(Double(min(1, max(0, level))), 0.6)
        return max(2, CGFloat(shaped) * maxHeight)
    }
}
