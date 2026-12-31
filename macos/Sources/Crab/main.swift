import AppKit
import CrabCore
import Foundation

// Offscreen UI previews: `Crab --snapshot <dir>` writes PNGs of the main screens without touching permissions.
if let snapshotIndex = CommandLine.arguments.firstIndex(of: "--snapshot") {
    let dir = snapshotIndex + 1 < CommandLine.arguments.count
        ? CommandLine.arguments[snapshotIndex + 1]
        : FileManager.default.currentDirectoryPath + "/crab-snapshots"
    MainActor.assumeIsolated {
        SnapshotRenderer.run(outputDir: URL(fileURLWithPath: dir, isDirectory: true))
    }
    exit(0)
}

// Headless modes first: they never touch AppKit, permissions, or the screen.
if CLI.runIfRequested() {
    exit(0)
}

// The menu-bar app. Everything lives in AppDelegate so the whole app is a plain AppKit process
// (no Xcode project or nib needed).
var retainedDelegate: AppDelegate?
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    retainedDelegate = appDelegate
    application.delegate = appDelegate
    // Regular app: a Dock icon keeps Crab reachable even when the menu bar is full or has a notch.
    application.setActivationPolicy(.regular)
    application.run()
}
