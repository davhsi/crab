using System.Diagnostics;
using System.Globalization;
using Crab.Core;

namespace Crab.Cli;

/// <summary>Headless entry point: transcribe a WAV, test cleanup, or exercise the hotkey state machine.
/// Mirrors `Crab --version|--transcribe|--clean-text|--gesture-selftest` from the macOS build.</summary>
public static class Program
{
    public static async Task<int> Main(string[] args)
    {
        try
        {
            if (args.Contains("--version"))
            {
                Console.WriteLine($"Crab {CrabInfo.Version} (TinyASR library {TinyAsrModel.LibraryVersion})");
                return 0;
            }

            if (args.Contains("--gesture-selftest"))
                return RunGestureSelfTest() ? 0 : 1;

            var cleanIndex = Array.IndexOf(args, "--clean-text");
            if (cleanIndex >= 0)
            {
                if (cleanIndex + 1 >= args.Length)
                {
                    Console.Error.WriteLine("usage: Crab.Cli --clean-text <text> [--cleanup polish|professional|casual] [--rules] [--vocab <terms>] [--replace <rules>] [--ai] [--endpoint <url>] [--model <name>]");
                    return 2;
                }
                var cleanSettings = new CrabSettings();
                if (Value(args, "--cleanup") is { } modeName && Enum.TryParse<CleanupMode>(modeName, true, out var mode))
                    cleanSettings.CleanupMode = mode;
                if (Value(args, "--vocab") is { } vocab) cleanSettings.Vocabulary = vocab;
                if (Value(args, "--replace") is { } replace) cleanSettings.Replacements = replace.Replace("\\n", "\n");
                cleanSettings.UseLocalAi = args.Contains("--ai") && !args.Contains("--rules");
                if (Value(args, "--endpoint") is { } endpoint) cleanSettings.AiEndpoint = endpoint;
                if (Value(args, "--model") is { } modelName) cleanSettings.AiModel = modelName;

                var result = await CleanupService.CleanAsync(args[cleanIndex + 1], cleanSettings);
                var note = result.Note != null ? $" — {result.Note}" : "";
                Console.Error.WriteLine($"crab: cleanup={result.Engine.Label()}{note}");
                Console.WriteLine(result.Text);
                return 0;
            }

            var transcribeIndex = Array.IndexOf(args, "--transcribe");
            if (transcribeIndex < 0)
            {
                Console.Error.WriteLine("usage: Crab.Cli --transcribe <audio.wav> [--language en] [--cleanup polish|professional|casual] [--raw] [--models <dir>] [--vocab <terms>] [--ai]");
                Console.Error.WriteLine("       Crab.Cli --clean-text <text> [--cleanup ...] [--rules] [--vocab ...] [--replace ...] [--ai]");
                Console.Error.WriteLine("       Crab.Cli --gesture-selftest");
                Console.Error.WriteLine("       Crab.Cli --version");
                return 2;
            }
            if (transcribeIndex + 1 >= args.Length)
            {
                Console.Error.WriteLine("usage: Crab.Cli --transcribe <audio.wav> [--language en] [--cleanup polish|professional|casual] [--raw] [--models <dir>]");
                return 2;
            }

            var wavPath = args[transcribeIndex + 1];
            var language = Value(args, "--language") ?? "en";
            var cleanupName = Value(args, "--cleanup");
            var raw = args.Contains("--raw");

            var paths = ModelLocator.Locate(Value(args, "--models"));
            if (paths == null)
            {
                Console.Error.WriteLine("crab: speech model files not found. Run scripts/fetch-models.sh or pass --models <dir>.");
                return 1;
            }

            var settings = new CrabSettings { Language = language, UseLocalAi = args.Contains("--ai") };
            if (Value(args, "--vocab") is { } vocabArg) settings.Vocabulary = vocabArg;
            if (raw) settings.CleanupMode = CleanupMode.Off;
            else if (cleanupName != null && Enum.TryParse<CleanupMode>(cleanupName, true, out var parsedMode)) settings.CleanupMode = parsedMode;
            else settings.CleanupMode = CleanupMode.Polish;

            var stopwatch = Stopwatch.StartNew();
            var samples = WavReader.Read(wavPath);
            var audioSeconds = samples.Length / 16000.0;
            string transcript;
            if (args.Contains("--stream"))
            {
                // Exercise the same streaming API the app uses: 100 ms pushes + full-context finish.
                using var model = new TinyAsrModel(paths);
                using var session = model.MakeSession(language, settings.VocabularyList);
                var offset = 0;
                while (offset < samples.Length)
                {
                    var count = Math.Min(1600, samples.Length - offset);
                    session.Push(samples, offset, count);
                    offset += count;
                }
                session.Finish();
                transcript = session.Builder.Text.Trim();
            }
            else
            {
                transcript = FileTranscriber.Transcribe(samples, language, paths, settings.VocabularyList);
            }
            stopwatch.Stop();
            var elapsed = stopwatch.Elapsed.TotalSeconds;
            Console.Error.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "crab: {0:0.00}s audio in {1:0.00}s ({2:0}x realtime){3}",
                audioSeconds, elapsed, audioSeconds / Math.Max(elapsed, 0.0001), args.Contains("--stream") ? " [stream]" : ""));

            var cleaned = await CleanupService.CleanAsync(transcript, settings);
            if (cleaned.Note != null) Console.Error.WriteLine($"crab: {cleaned.Note}");
            Console.Error.WriteLine($"crab: cleanup={cleaned.Engine.Label()}");
            Console.WriteLine(cleaned.Text);
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"crab: {ex.Message}");
            return 1;
        }
    }

    private static string? Value(string[] args, string flag)
    {
        var index = Array.IndexOf(args, flag);
        return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
    }

    /// <summary>Headless check of the push-to-talk / double-tap timing state machine.</summary>
    private static bool RunGestureSelfTest()
    {
        static string Format(GestureAction action) => action switch
        {
            GestureAction.Press => "press",
            GestureAction.Release => "release",
            GestureAction.QuickTap => "quickTap",
            GestureAction.HandsFreeStart => "handsFreeStart",
            GestureAction.HandsFreeStop => "handsFreeStop",
            _ => action.ToString(),
        };

        static List<string> Timeline((double time, bool down)[] events, Dictionary<int, bool>? activeAtDown = null)
        {
            var recognizer = new HotkeyGestureRecognizer();
            var start = new DateTime(2024, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var output = new List<string>();
            for (var index = 0; index < events.Length; index++)
            {
                var at = start.AddSeconds(events[index].time);
                var action = events[index].down
                    ? recognizer.KeyDown(at, activeAtDown != null && activeAtDown.TryGetValue(index, out var active) ? active : true)
                    : recognizer.KeyUp(at);
                if (action == null) continue;
                output.Add($"{Format(action.Value)}@{events[index].time.ToString("0.00", CultureInfo.InvariantCulture)}");
            }
            return output;
        }

        var scenarios = new (string Name, (double, bool)[] Events, Dictionary<int, bool> Active, string[] Expected)[]
        {
            ("hold to talk", new[] { (0.0, true), (0.80, false) }, new(), new[] { "press@0.00", "release@0.80" }),
            ("single quick tap is dropped quietly", new[] { (0.0, true), (0.10, false) }, new(), new[] { "press@0.00", "quickTap@0.10" }),
            ("double-tap starts hands-free", new[] { (0.0, true), (0.09, false), (0.45, true), (0.54, false) }, new(), new[] { "press@0.00", "quickTap@0.09", "handsFreeStart@0.45" }),
            ("tap while hands-free stops it", new[] { (0.0, true), (0.09, false), (0.45, true), (0.54, false), (2.00, true), (2.08, false) }, new(), new[] { "press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "handsFreeStop@2.00" }),
            ("held second press behaves as push-to-talk", new[] { (0.0, true), (0.09, false), (0.45, true), (1.20, false) }, new(), new[] { "press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "release@1.20" }),
            ("expired hands-free does not swallow the next press", new[] { (0.0, true), (0.09, false), (0.45, true), (0.54, false), (2.00, true), (2.60, false) }, new() { [4] = false }, new[] { "press@0.00", "quickTap@0.09", "handsFreeStart@0.45", "press@2.00", "release@2.60" }),
            ("taps too far apart are not a double-tap", new[] { (0.0, true), (0.10, false), (1.00, true), (1.10, false) }, new(), new[] { "press@0.00", "quickTap@0.10", "press@1.00", "quickTap@1.10" }),
        };

        var allPassed = true;
        foreach (var scenario in scenarios)
        {
            var got = Timeline(scenario.Events, scenario.Active);
            if (got.SequenceEqual(scenario.Expected))
            {
                Console.WriteLine($"PASS  {scenario.Name}");
            }
            else
            {
                allPassed = false;
                Console.WriteLine($"FAIL  {scenario.Name}");
                Console.WriteLine($"      expected [{string.Join(", ", scenario.Expected)}]");
                Console.WriteLine($"      got      [{string.Join(", ", got)}]");
            }
        }
        Console.WriteLine(allPassed ? "gesture self-test: 7/7 passed" : "gesture self-test: FAILED");
        return allPassed;
    }
}
