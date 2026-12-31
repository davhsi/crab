// swift-tools-version: 6.0
import PackageDescription
import Foundation

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "Crab",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CrabCore", targets: ["CrabCore"]),
        .executable(name: "Crab", targets: ["Crab"]),
    ],
    targets: [
        .target(
            name: "CTinyASR",
            path: "Sources/CTinyASR",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags(["-L\(packageDir)/Libraries"]),
                .linkedLibrary("tinyasr"),
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "CrabCore",
            dependencies: ["CTinyASR"],
            path: "Sources/CrabCore"
        ),
        .executableTarget(
            name: "Crab",
            dependencies: ["CrabCore"],
            path: "Sources/Crab",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
