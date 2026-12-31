using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Crab.Core;

public sealed class TinyAsrException : Exception
{
    public TinyAsrException(string message) : base(message) { }
}

public sealed class AsrWord
{
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("join")] public bool? Join { get; set; }
    [JsonPropertyName("start")] public double? Start { get; set; }
    [JsonPropertyName("end")] public double? End { get; set; }
}

public sealed class AsrEvent
{
    [JsonPropertyName("type")] public string Type { get; set; } = "";
    [JsonPropertyName("words")] public List<AsrWord>? Words { get; set; }
    [JsonPropertyName("open")] public List<AsrWord>? Open { get; set; }
    [JsonPropertyName("tail")] public List<AsrWord>? Tail { get; set; }
}

/// <summary>Accumulates TinyASR streaming events into text, mirroring the upstream web demo and the macOS app.</summary>
public sealed class TranscriptBuilder
{
    public List<AsrWord> Committed { get; private set; } = new();
    public List<AsrWord> Open { get; private set; } = new();
    public List<AsrWord> Tail { get; private set; } = new();

    public void Apply(IReadOnlyList<AsrEvent> events)
    {
        foreach (var ev in events)
        {
            switch (ev.Type)
            {
                case "commit":
                    Committed.AddRange(ev.Words ?? new List<AsrWord>());
                    Open = new List<AsrWord>();
                    Tail = new List<AsrWord>();
                    break;
                case "replace":
                    // The paragraph model (tinypar) replaces the whole transcript with full-context paragraphs at finish.
                    Committed = ev.Words?.ToList() ?? new List<AsrWord>();
                    Open = new List<AsrWord>();
                    Tail = new List<AsrWord>();
                    break;
                case "partial":
                    Open = ev.Open ?? new List<AsrWord>();
                    Tail = ev.Tail ?? new List<AsrWord>();
                    break;
                default:
                    break; // "eou" and future events don't change the text
            }
        }
    }

    public bool HasText => Committed.Count > 0 || Open.Count > 0 || Tail.Count > 0;

    public string Text
    {
        get
        {
            var sb = new System.Text.StringBuilder();
            sb.Append(Render(Committed));
            if (Open.Count > 0)
            {
                if (Committed.Count > 0 && !(Open[0].Join ?? false)) sb.Append(' ');
                sb.Append(Render(Open));
            }
            if (Tail.Count > 0)
            {
                if ((Committed.Count > 0 || Open.Count > 0) && !(Tail[0].Join ?? false)) sb.Append(' ');
                sb.Append(Render(Tail));
            }
            return sb.ToString();
        }
    }

    /// <summary>One-line preview for the overlay and main window.</summary>
    public string DisplayText => Text.Replace("\n", " ").Replace("  ", " ").Trim();

    public static string Render(IReadOnlyList<AsrWord> words)
    {
        var sb = new System.Text.StringBuilder();
        for (var i = 0; i < words.Count; i++)
        {
            var word = words[i];
            if (word.Text is "\n" or "\n\n")
            {
                sb.Append(word.Text);
                continue;
            }
            if (i > 0 && !(word.Join ?? false)) sb.Append(' ');
            sb.Append(word.Text);
        }
        return sb.ToString();
    }
}

/// <summary>One loaded TinyASR model (native handle). TinyASR takes exactly one language per recognition.</summary>
public sealed class TinyAsrModel : IDisposable
{
    private IntPtr _pointer;
    private bool _disposed;
    public ModelPaths Paths { get; }
    public IReadOnlyList<string> Languages { get; }

    public static uint LibraryVersion => TinyAsrNative.tinyasr_version();

    public TinyAsrModel(ModelPaths paths)
    {
        Paths = paths;
        var err = new byte[512];
        _pointer = TinyAsrNative.tinyasr_load_file(paths.Main, paths.Vad, err, (UIntPtr)err.Length);
        if (_pointer == IntPtr.Zero)
            throw new TinyAsrException($"Could not load the speech model: {TinyAsrNative.ErrorText(err)}");

        var count = TinyAsrNative.tinyasr_lang_count(_pointer);
        var languages = new List<string>();
        for (uint i = 0; i < count; i++)
        {
            var code = TinyAsrNative.tinyasr_lang(_pointer, i);
            if (code != IntPtr.Zero)
            {
                var text = Marshal.PtrToStringUTF8(code);
                if (!string.IsNullOrEmpty(text)) languages.Add(text);
            }
        }
        Languages = languages;

        TinyAsrNative.tinyasr_set_threads(_pointer, (uint)PerformanceThreads());

        if (File.Exists(paths.Para))
        {
            var paraErr = new byte[512];
            TinyAsrNative.tinyasr_set_para_file(_pointer, paths.Para, paraErr, (UIntPtr)paraErr.Length);
        }
    }

    /// <summary>Threads for TinyASR's own pool. Capped like the macOS build so it does not oversubscribe small laptops.</summary>
    public static int PerformanceThreads() => Math.Max(1, Math.Min(Environment.ProcessorCount, 8));

    internal IntPtr Handle
    {
        get
        {
            if (_disposed || _pointer == IntPtr.Zero) throw new ObjectDisposedException(nameof(TinyAsrModel));
            return _pointer;
        }
    }

    public TinyAsrSession MakeSession(string language, IEnumerable<string>? vocabulary = null)
        => new(this, language, vocabulary);

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_pointer != IntPtr.Zero)
        {
            TinyAsrNative.tinyasr_free(_pointer);
            _pointer = IntPtr.Zero;
        }
    }
}

/// <summary>A live streaming recognition session. Not thread-safe: use it from one serial worker.</summary>
public sealed class TinyAsrSession : IDisposable
{
    private IntPtr _pointer;
    private bool _disposed;
    public TranscriptBuilder Builder { get; } = new();

    internal TinyAsrSession(TinyAsrModel model, string language, IEnumerable<string>? vocabulary)
    {
        var err = new byte[512];
        _pointer = TinyAsrNative.tinyasr_session_new(
            model.Handle, language, IntPtr.Zero, 0, 0, err, (UIntPtr)err.Length);
        if (_pointer == IntPtr.Zero)
            throw new TinyAsrException($"Could not start recognition: {TinyAsrNative.ErrorText(err)}");

        var bias = vocabulary == null ? "" : string.Join(", ", vocabulary.Where(v => !string.IsNullOrWhiteSpace(v)));
        if (bias.Length > 0)
        {
            var c = Marshal.StringToCoTaskMemUTF8(bias);
            try
            {
                TinyAsrNative.tinyasr_session_set_context(_pointer, c, IntPtr.Zero, IntPtr.Zero, 1.5f);
            }
            finally
            {
                Marshal.FreeCoTaskMem(c);
            }
        }
    }

    /// <summary>Feeds 16 kHz mono float samples and returns the events produced so far.</summary>
    public IReadOnlyList<AsrEvent> Push(float[] samples, int offset, int count)
    {
        if (_disposed) throw new ObjectDisposedException(nameof(TinyAsrSession));
        if (count <= 0) return Array.Empty<AsrEvent>();
        float[] buffer;
        if (offset == 0 && count == samples.Length)
        {
            buffer = samples;
        }
        else
        {
            buffer = new float[count];
            Array.Copy(samples, offset, buffer, 0, count);
        }
        var json = TinyAsrNative.tinyasr_session_push(_pointer, buffer, (UIntPtr)count);
        var events = TinyAsrNative.DecodeEvents(json);
        Builder.Apply(events);
        return events;
    }

    public IReadOnlyList<AsrEvent> Push(float[] samples) => Push(samples, 0, samples.Length);

    public IReadOnlyList<AsrEvent> Finish()
    {
        if (_disposed) throw new ObjectDisposedException(nameof(TinyAsrSession));
        var json = TinyAsrNative.tinyasr_session_finish(_pointer);
        var events = TinyAsrNative.DecodeEvents(json);
        Builder.Apply(events);
        return events;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_pointer != IntPtr.Zero)
        {
            TinyAsrNative.tinyasr_session_free(_pointer);
            _pointer = IntPtr.Zero;
        }
    }
}

/// <summary>Whole-file full-context transcription (CLI and tests).</summary>
public static class FileTranscriber
{
    public static string Transcribe(float[] samples, string language, ModelPaths paths, IEnumerable<string>? vocabulary = null)
    {
        using var model = new TinyAsrModel(paths);
        return Transcribe(model, samples, language, vocabulary);
    }

    public static string Transcribe(TinyAsrModel model, float[] samples, string language, IEnumerable<string>? vocabulary = null)
    {
        var err = new byte[512];
        var file = TinyAsrNative.tinyasr_file_new(model.Handle, language, 0, err, (UIntPtr)err.Length);
        if (file == IntPtr.Zero)
            throw new TinyAsrException($"Could not transcribe the audio: {TinyAsrNative.ErrorText(err)}");
        try
        {
            var bias = vocabulary == null ? "" : string.Join(", ", vocabulary.Where(v => !string.IsNullOrWhiteSpace(v)));
            if (bias.Length > 0)
            {
                var c = Marshal.StringToCoTaskMemUTF8(bias);
                try
                {
                    TinyAsrNative.tinyasr_file_set_context(file, c, IntPtr.Zero, IntPtr.Zero, 1.5f);
                }
                finally
                {
                    Marshal.FreeCoTaskMem(c);
                }
            }

            var words = new List<AsrWord>();
            void Drain()
            {
                while (true)
                {
                    var pointer = TinyAsrNative.tinyasr_file_next(file);
                    if (pointer == IntPtr.Zero) break;
                    var json = Marshal.PtrToStringUTF8(pointer);
                    if (string.IsNullOrEmpty(json)) continue;
                    var chunk = JsonSerializer.Deserialize<List<AsrWord>>(json, TinyAsrNative.JsonOptions);
                    if (chunk != null) words.AddRange(chunk);
                }
            }

            var offset = 0;
            while (offset < samples.Length)
            {
                var count = Math.Min(80_000, samples.Length - offset);
                var chunk = new float[count];
                Array.Copy(samples, offset, chunk, 0, count);
                TinyAsrNative.tinyasr_file_push(file, chunk, (UIntPtr)count);
                Drain();
                offset += count;
            }
            TinyAsrNative.tinyasr_file_finish(file);
            Drain();
            return TranscriptBuilder.Render(words).Trim();
        }
        finally
        {
            TinyAsrNative.tinyasr_file_free(file);
        }
    }
}

/// <summary>P/Invoke surface of TinyASR's C API (vendor/tinyasr/include/tinyasr.h).</summary>
internal static class TinyAsrNative
{
    private const string Library = "tinyasr";

    internal static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
    };

    private static readonly string[] CandidateNames =
    {
        "tinyasr.dll",
        "libtinyasr.dylib",
        "libtinyasr.so",
        "tinyasr.dylib",
        "tinyasr.so",
    };

    static TinyAsrNative()
    {
        NativeLibrary.SetDllImportResolver(typeof(TinyAsrNative).Assembly, Resolve);
    }

    /// <summary>Called once so the resolver is registered before the first P/Invoke.</summary>
    public static void Initialize()
    {
        _ = tinyasr_version();
    }

    private static IntPtr Resolve(string libraryName, Assembly assembly, DllImportSearchPath? searchPath)
    {
        if (!string.Equals(libraryName, Library, StringComparison.OrdinalIgnoreCase) &&
            !libraryName.StartsWith("tinyasr", StringComparison.OrdinalIgnoreCase))
        {
            return IntPtr.Zero;
        }

        var roots = new List<string>();
        var explicitPath = Environment.GetEnvironmentVariable("CRAB_TINYASR_LIB");
        if (!string.IsNullOrWhiteSpace(explicitPath) && File.Exists(explicitPath))
        {
            if (NativeLibrary.TryLoad(explicitPath, out var handle)) return handle;
        }

        var baseDir = AppContext.BaseDirectory;
        roots.Add(baseDir);
        roots.Add(Path.Combine(baseDir, "runtimes", "win-x64", "native"));
        roots.Add(Path.Combine(baseDir, "native"));
        roots.Add(Path.Combine(baseDir, "osx-arm64", "native"));
        roots.Add(Path.Combine(baseDir, "osx-x64", "native"));
        roots.Add(Path.Combine(baseDir, "linux-x64", "native"));

        // Development fallback: walk up to the repo root and look in vendor/tinyasr/target/release.
        var dir = new DirectoryInfo(baseDir);
        for (var i = 0; i < 7 && dir != null; i++, dir = dir.Parent)
        {
            roots.Add(Path.Combine(dir.FullName, "vendor", "tinyasr", "target", "release"));
        }

        foreach (var root in roots)
        {
            foreach (var name in CandidateNames)
            {
                var candidate = Path.Combine(root, name);
                if (File.Exists(candidate) && NativeLibrary.TryLoad(candidate, out var handle)) return handle;
            }
        }
        return IntPtr.Zero;
    }

    internal static string ErrorText(byte[] buffer)
    {
        var length = Array.IndexOf(buffer, (byte)0);
        if (length < 0) length = buffer.Length;
        var text = System.Text.Encoding.UTF8.GetString(buffer, 0, length);
        return string.IsNullOrEmpty(text) ? "unknown error" : text;
    }

    internal static IReadOnlyList<AsrEvent> DecodeEvents(IntPtr pointer)
    {
        if (pointer == IntPtr.Zero) return Array.Empty<AsrEvent>();
        var json = Marshal.PtrToStringUTF8(pointer);
        if (string.IsNullOrEmpty(json) || json == "[]") return Array.Empty<AsrEvent>();
        try
        {
            return JsonSerializer.Deserialize<List<AsrEvent>>(json, JsonOptions) ?? (IReadOnlyList<AsrEvent>)Array.Empty<AsrEvent>();
        }
        catch (JsonException)
        {
            return Array.Empty<AsrEvent>();
        }
    }

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern uint tinyasr_version();

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_load_file(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string asrPath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string vadPath,
        byte[] err, UIntPtr errLen);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern int tinyasr_set_para_file(
        IntPtr m, [MarshalAs(UnmanagedType.LPUTF8Str)] string paraPath, byte[] err, UIntPtr errLen);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_free(IntPtr m);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_set_threads(IntPtr m, uint threads);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern uint tinyasr_lang_count(IntPtr m);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_lang(IntPtr m, uint i);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_session_new(
        IntPtr m, [MarshalAs(UnmanagedType.LPUTF8Str)] string lang, IntPtr clock, uint beam, int lowCpu,
        byte[] err, UIntPtr errLen);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_session_push(IntPtr s, float[] pcm, UIntPtr n);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_session_finish(IntPtr s);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_session_set_context(
        IntPtr s, IntPtr title, IntPtr description, IntPtr caption, float score);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_session_free(IntPtr s);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_file_new(
        IntPtr m, [MarshalAs(UnmanagedType.LPUTF8Str)] string lang, uint beam, byte[] err, UIntPtr errLen);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_file_set_context(
        IntPtr f, IntPtr title, IntPtr description, IntPtr caption, float score);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_file_push(IntPtr f, float[] pcm, UIntPtr n);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_file_finish(IntPtr f);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr tinyasr_file_next(IntPtr f);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void tinyasr_file_free(IntPtr f);
}
