import Foundation

/// The on-device model files Crab needs. Everything is local: nothing here touches the network.
public struct ModelPaths: Equatable, Sendable {
    public let directory: URL
    public let main: URL      // en-es-it-pt.tzf (TinyASR recognizer, TZF model)
    public let vad: URL       // silero_vad.onnx
    public let para: URL      // tinypar.tpar (paragraphs / line breaks)
    public let lid: URL?      // tinylid.bin (spoken language ID, optional for now)
    public let packName: String

    public init(directory: URL, main: URL, vad: URL, para: URL, lid: URL?, packName: String) {
        self.directory = directory
        self.main = main
        self.vad = vad
        self.para = para
        self.lid = lid
        self.packName = packName
    }

    public var identity: String { main.path + "|" + vad.path + "|" + para.path }
}

public enum ModelLocator {
    public static let packFile = "en-es-it-pt.tzf"
    public static let vadFile = "silero_vad.onnx"
    public static let paraFile = "tinypar.tpar"
    public static let lidFile = "tinylid.bin"

    /// `~/Library/Application Support/Crab/models`
    public static var appSupportModelsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Crab/models", isDirectory: true)
    }

    public static func candidates() -> [URL] {
        var dirs: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CRAB_MODELS_DIR"], !env.isEmpty {
            dirs.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        dirs.append(appSupportModelsDir)
        if let res = Bundle.main.resourceURL {
            dirs.append(res.appendingPathComponent("Models", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        dirs.append(cwd.appendingPathComponent("models", isDirectory: true))
        dirs.append(cwd.appendingPathComponent("../models", isDirectory: true).standardizedFileURL)
        return dirs
    }

    public static func locate() -> ModelPaths? {
        let fm = FileManager.default
        for dir in candidates() {
            let main = dir.appendingPathComponent(packFile)
            let vad = dir.appendingPathComponent(vadFile)
            guard fm.fileExists(atPath: main.path), fm.fileExists(atPath: vad.path) else { continue }
            let para = dir.appendingPathComponent(paraFile)
            let lid = dir.appendingPathComponent(lidFile)
            return ModelPaths(
                directory: dir,
                main: main,
                vad: vad,
                para: para,
                lid: fm.fileExists(atPath: lid.path) ? lid : nil,
                packName: "English · Español · Italiano · Português"
            )
        }
        return nil
    }
}
