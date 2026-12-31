using NAudio.Wave;
using Crab.Core;

namespace Crab.App;

/// <summary>Captures the default microphone as 16 kHz mono 16-bit PCM (exactly what TinyASR wants) via
/// winmm's waveIn through NAudio. Windows resamples the device stream to 16 kHz for us.</summary>
internal sealed class MicrophoneCapture : IDisposable
{
    private WaveInEvent? _waveIn;
    private volatile bool _active;

    /// <summary>Raised on a thread-pool thread with 16 kHz mono float samples and their 0...1-ish RMS level.</summary>
    public event Action<float[], float>? Samples;
    public event Action<string>? Error;

    public bool IsCapturing => _waveIn != null;

    public void Start()
    {
        if (_waveIn != null) return;
        try
        {
            var waveIn = new WaveInEvent
            {
                DeviceNumber = -1, // WAVE_MAPPER: the current default recording device
                WaveFormat = new WaveFormat(16_000, 16, 1),
                BufferMilliseconds = 100,
                NumberOfBuffers = 4,
            };
            waveIn.DataAvailable += OnDataAvailable;
            waveIn.RecordingStopped += OnRecordingStopped;
            _active = true;
            _waveIn = waveIn;
            waveIn.StartRecording();
            AppPaths.Log("audio capture started (16 kHz mono)");
        }
        catch (Exception ex)
        {
            _active = false;
            try { _waveIn?.Dispose(); } catch { }
            _waveIn = null;
            AppPaths.Log("audio capture failed to start: " + ex.Message);
            throw new InvalidOperationException("Could not open the microphone. Check that one is connected and that Settings → Privacy & security → Microphone allows desktop apps.", ex);
        }
    }

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        if (!_active || e.BytesRecorded < 2) return;
        var count = e.BytesRecorded / 2;
        var samples = new float[count];
        double sumSquares = 0;
        for (var i = 0; i < count; i++)
        {
            var raw = (short)(e.Buffer[i * 2] | (e.Buffer[i * 2 + 1] << 8));
            var value = raw / 32768f;
            samples[i] = value;
            sumSquares += value * value;
        }
        var rms = count > 0 ? (float)Math.Sqrt(sumSquares / count) : 0f;
        Samples?.Invoke(samples, rms);
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        if (e.Exception != null)
        {
            AppPaths.Log("audio capture stopped with error: " + e.Exception.Message);
            if (_active) Error?.Invoke(e.Exception.Message);
        }
    }

    public void Stop()
    {
        var waveIn = _waveIn;
        _waveIn = null;
        _active = false;
        if (waveIn == null) return;
        try { waveIn.StopRecording(); } catch (Exception ex) { AppPaths.Log("audio stop: " + ex.Message); }
        try { waveIn.Dispose(); } catch { }
        AppPaths.Log("audio capture stopped");
    }

    public void Dispose() => Stop();
}
