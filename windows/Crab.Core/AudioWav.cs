using System.Buffers.Binary;
using System.Text;

namespace Crab.Core;

/// <summary>Minimal WAV reader used by the CLI and tests: PCM 8/16/24/32-bit, 32-bit float, any channel count
/// and sample rate. Returns 16 kHz mono float32, the only input TinyASR accepts.</summary>
public static class WavReader
{
    public const int TargetSampleRate = 16_000;

    public static float[] Read(string path)
    {
        var bytes = File.ReadAllBytes(path);
        if (bytes.Length < 12 || Encoding.ASCII.GetString(bytes, 0, 4) != "RIFF" || Encoding.ASCII.GetString(bytes, 8, 4) != "WAVE")
            throw new InvalidDataException("Not a RIFF/WAVE file");

        int format = 0, channels = 0, sampleRate = 0, bits = 0, blockAlign = 0;
        byte[]? data = null;

        var offset = 12;
        while (offset + 8 <= bytes.Length)
        {
            var id = Encoding.ASCII.GetString(bytes, offset, 4);
            var size = (int)BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(offset + 4, 4));
            var body = offset + 8;
            if (size < 0 || body + size > bytes.Length) size = Math.Max(0, bytes.Length - body);
            if (id == "fmt " && size >= 16)
            {
                format = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(body, 2));
                channels = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(body + 2, 2));
                sampleRate = (int)BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(body + 4, 4));
                blockAlign = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(body + 12, 2));
                bits = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(body + 14, 2));
                // WAVE_FORMAT_EXTENSIBLE: the real format is in the first two bytes of the sub-format GUID.
                if (format == 0xFFFE && size >= 40)
                    format = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(body + 24, 2));
            }
            else if (id == "data")
            {
                data = bytes.AsSpan(body, size).ToArray();
            }
            offset = body + size + (size & 1);
            if (data != null && format != 0) break;
        }

        if (format == 0 || channels <= 0 || sampleRate <= 0 || bits <= 0 || data == null)
            throw new InvalidDataException("Unsupported or incomplete WAV file");

        var bytesPerSample = bits / 8;
        if (blockAlign <= 0) blockAlign = channels * bytesPerSample;
        var frameCount = data.Length / blockAlign;
        if (frameCount == 0) return Array.Empty<float>();

        // Downmix to mono while decoding.
        var mono = new float[frameCount];
        for (var frame = 0; frame < frameCount; frame++)
        {
            double sum = 0;
            var frameOffset = frame * blockAlign;
            for (var ch = 0; ch < channels; ch++)
            {
                var p = frameOffset + ch * bytesPerSample;
                sum += ReadSample(data, p, format, bits);
            }
            mono[frame] = (float)(sum / channels);
        }

        return sampleRate == TargetSampleRate ? mono : Resample(mono, sampleRate, TargetSampleRate);
    }

    private static double ReadSample(byte[] data, int p, int format, int bits)
    {
        if (format == 3 && bits == 32)
            return BinaryPrimitives.ReadSingleLittleEndian(data.AsSpan(p, 4));
        if (format == 3 && bits == 64)
            return BinaryPrimitives.ReadDoubleLittleEndian(data.AsSpan(p, 8));
        return bits switch
        {
            8 => (data[p] - 128) / 128.0,
            16 => BinaryPrimitives.ReadInt16LittleEndian(data.AsSpan(p, 2)) / 32768.0,
            24 => ((data[p] | (data[p + 1] << 8) | ((sbyte)data[p + 2] << 16))) / 8388608.0,
            32 => BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(p, 4)) / 2147483648.0,
            _ => throw new InvalidDataException($"Unsupported sample size: {bits} bits"),
        };
    }

    /// <summary>Linear-interpolation resampler, good enough for speech at 16 kHz.</summary>
    public static float[] Resample(float[] input, int fromRate, int toRate)
    {
        if (fromRate == toRate || input.Length == 0) return input;
        var ratio = (double)fromRate / toRate;
        var outLength = Math.Max(1, (int)Math.Round(input.Length / ratio));
        var output = new float[outLength];
        for (var i = 0; i < outLength; i++)
        {
            var pos = i * ratio;
            var index = (int)pos;
            var frac = pos - index;
            var a = input[Math.Min(index, input.Length - 1)];
            var b = input[Math.Min(index + 1, input.Length - 1)];
            output[i] = (float)(a + (b - a) * frac);
        }
        return output;
    }
}
