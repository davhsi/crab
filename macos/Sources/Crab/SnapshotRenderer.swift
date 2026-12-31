import AppKit
import CrabCore
import SwiftUI

/// Renders the main screens to PNGs without a window server. Run with `Crab --snapshot <dir>`:
/// handy for design review, docs, and checking layout without needing Screen Recording permission.
@MainActor
enum SnapshotRenderer {
    static func run(outputDir: URL) {
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let state = AppState.shared
        let controller = DictationController.shared

        renderInWindow(SettingsView(state: state), size: CGSize(width: 580, height: 660), to: outputDir.appendingPathComponent("settings.png"))
        renderInWindow(OnboardingView(state: state, onDone: {}), size: CGSize(width: 520, height: 560), to: outputDir.appendingPathComponent("onboarding.png"))

        let overlay = OverlayView(controller: controller, state: state)
        let overlaySize = CGSize(width: 420, height: 82)

        controller.applyPreview(
            phase: .listening,
            liveText: "So I think we should ship the new feature on Friday",
            levels: [0.15, 0.35, 0.7, 0.45, 0.9, 0.6, 0.3, 0.55, 0.85, 0.4, 0.25, 0.65, 0.5, 0.3, 0.75, 0.45, 0.2, 0.1],
            elapsed: 4.2,
            listening: true
        )
        render(overlay, size: overlaySize, to: outputDir.appendingPathComponent("overlay_listening.png"))

        controller.applyPreview(
            phase: .finishing,
            liveText: "So I think we should ship the new feature on Friday."
        )
        render(overlay, size: overlaySize, to: outputDir.appendingPathComponent("overlay_finishing.png"))

        controller.applyPreview(
            phase: .done(title: "Inserted", detail: "Apple Intelligence · 4.2s"),
            finishedText: "So, I think we should ship the new feature on Friday."
        )
        render(overlay, size: overlaySize, to: outputDir.appendingPathComponent("overlay_done.png"))

        controller.applyPreview(
            phase: .failed("Microphone access is off. Enable it in System Settings → Privacy & Security → Microphone.")
        )
        render(overlay, size: overlaySize, to: outputDir.appendingPathComponent("overlay_error.png"))

        controller.applyPreview(phase: .idle)
        print("Wrote snapshots to \(outputDir.path)")
    }

    /// ImageRenderer doesn't draw ScrollView content, so full-window screens are rendered through an
    /// offscreen, fully transparent NSWindow and then read back with cacheDisplay.
    private static func renderInWindow<Content: View>(_ view: Content, size: CGSize, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        hosting.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            fputs("crab: could not allocate bitmap for \(url.lastPathComponent)\n", stderr)
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            fputs("crab: could not encode \(url.lastPathComponent)\n", stderr)
            return
        }
        do {
            try png.write(to: url)
        } catch {
            fputs("crab: could not write \(url.lastPathComponent): \(error)\n", stderr)
        }
    }

    private static func render<Content: View>(_ view: Content, size: CGSize, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            fputs("crab: could not render \(url.lastPathComponent)\n", stderr)
            return
        }
        do {
            try png.write(to: url)
        } catch {
            fputs("crab: could not write \(url.lastPathComponent): \(error)\n", stderr)
        }
    }
}
