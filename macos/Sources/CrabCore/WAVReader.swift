import Foundation

/// Reads 16 kHz mono 16-bit PCM WAV files, the format tinyasr consumes.
/// Convert anything else first: `afconvert -f WAVE -d LEI16@16000 -c 1 in.aiff out.wav`.
public enum WAVReader {
    public enum WAVError: LocalizedError {
        case unreadable(String)
        case unsupported(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let path): return "Could not read \(path)"
            case .unsupported(let why): return "Unsupported WAV: \(why)"
            }
        }
    }

    public static func read(url: URL) throws -> [Float] {
        guard let data = try? Data(contentsOf: url) else { throw WAVError.unreadable(url.path) }
        return try read(data: data)
    }

    public static func read(data: Data) throws -> [Float] {
        guard data.count >= 12,
              data[0..<4] == Data("RIFF".utf8),
              data[8..<12] == Data("WAVE".utf8) else {
            throw WAVError.unsupported("not a RIFF/WAVE file")
        }

        var formatTag: UInt16 = 0
        var channels: UInt16 = 0
        var sampleRate: UInt32 = 0
        var bitsPerSample: UInt16 = 0
        var audio: Data?

        var offset = 12
        while offset + 8 <= data.count {
            let id = data[offset..<(offset + 4)]
            let size = Int(data.u32(offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(bodyStart + size, data.count)

            if id == Data("fmt ".utf8), bodyEnd - bodyStart >= 16 {
                formatTag = data.u16(bodyStart)
                channels = data.u16(bodyStart + 2)
                sampleRate = data.u32(bodyStart + 4)
                bitsPerSample = data.u16(bodyStart + 14)
            } else if id == Data("data".utf8) {
                audio = data.subdata(in: bodyStart..<bodyEnd)
                break
            }
            offset = bodyStart + size + (size & 1)
        }

        guard let audio else { throw WAVError.unsupported("missing data chunk") }
        guard formatTag == 1 || formatTag == 0xFFFE else { throw WAVError.unsupported("not PCM (format \(formatTag))") }
        guard channels == 1 else { throw WAVError.unsupported("expected mono, got \(channels) channels") }
        guard sampleRate == 16000 else { throw WAVError.unsupported("expected 16000 Hz, got \(sampleRate) Hz") }
        guard bitsPerSample == 16 else { throw WAVError.unsupported("expected 16-bit samples") }

        let count = audio.count / 2
        var samples = [Float](repeating: 0, count: count)
        audio.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                samples[i] = Float(Int16(littleEndian: ptr[i])) / 32768.0
            }
        }
        return samples
    }
}

private extension Data {
    func u16(_ offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func u32(_ offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}
