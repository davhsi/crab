import AVFoundation
import Foundation

/// Captures the microphone with AVAudioEngine and converts to the 16 kHz mono Float32 PCM that TinyASR expects.
final class AudioCapture {
    private let engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var running = false

    /// Called on the audio thread with 16 kHz mono samples and a 0...1 loudness estimate.
    /// Keep this closure cheap: hand work off to another queue.
    var onSamples: (([Float], Float) -> Void)?

    func start() throws {
        guard !running else { return }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "CrabAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }
        guard let converter = AVAudioConverter(from: format, to: targetFormat) else {
            throw NSError(domain: "CrabAudio", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not convert this microphone's audio format."])
        }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        self.converter = converter
        self.converterInputFormat = format

        let ratio = 16_000.0 / format.sampleRate
        let outputFormat = targetFormat

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, let converter = self.converter else { return }
            let frames = buffer.frameLength
            guard frames > 0 else { return }
            let capacity = AVAudioFrameCount(Double(frames) * ratio) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }

            var supplied = false
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return }

            let count = Int(output.frameLength)
            let pointer = UnsafeBufferPointer(start: channel, count: count)
            var sum: Float = 0
            for sample in pointer { sum += sample * sample }
            let rms = (sum / Float(count)).squareRoot()
            // Speech RMS is roughly 0.02–0.25; scale so normal speech fills the meter nicely.
            let level = min(1, max(0, rms * 6.5))
            self.onSamples?(Array(pointer), level)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.converter = nil
            throw error
        }
        running = true
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        converter = nil
        converterInputFormat = nil
    }
}
