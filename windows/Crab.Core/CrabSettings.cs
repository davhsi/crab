using System.Text.Json;
using System.Text.Json.Serialization;

namespace Crab.Core;

public enum HotkeyChoice
{
    RightCtrl,
    RightAlt,
    RightShift,
}

public enum InsertMethod
{
    Paste,
    Type,
}

public enum CleanupMode
{
    Off,
    Polish,
    Professional,
    Casual,
}

public enum CleanupEngine
{
    None,
    Rules,
    LocalAi,
}

public static class Labels
{
    public static string Label(this HotkeyChoice hotkey) => hotkey switch
    {
        HotkeyChoice.RightCtrl => "Right Ctrl",
        HotkeyChoice.RightAlt => "Right Alt",
        HotkeyChoice.RightShift => "Right Shift",
        _ => hotkey.ToString(),
    };

    public static string Hint(this HotkeyChoice hotkey) => hotkey switch
    {
        HotkeyChoice.RightCtrl => "Hold Right Ctrl to talk, or double-tap it to start and stop hands-free. Most Windows laptop Fn keys are handled by firmware and never reach apps, so Right Ctrl is the default.",
        HotkeyChoice.RightAlt => "Hold Right Alt to talk, or double-tap it for hands-free. If AltGr is used for your keyboard layout, prefer Right Ctrl.",
        HotkeyChoice.RightShift => "Hold Right Shift to talk, or double-tap it for hands-free.",
        _ => string.Empty,
    };

    public static string Label(this InsertMethod method) => method switch
    {
        InsertMethod.Paste => "Paste (recommended)",
        InsertMethod.Type => "Type keystrokes",
        _ => method.ToString(),
    };

    public static string Label(this CleanupMode mode) => mode switch
    {
        CleanupMode.Off => "Raw transcript",
        CleanupMode.Polish => "Clean up",
        CleanupMode.Professional => "Professional",
        CleanupMode.Casual => "Casual",
        _ => mode.ToString(),
    };

    public static string Label(this CleanupEngine engine) => engine switch
    {
        CleanupEngine.None => "Raw",
        CleanupEngine.Rules => "Built-in rules",
        CleanupEngine.LocalAi => "Local AI (on this PC)",
        _ => engine.ToString(),
    };
}

public sealed class CrabSettings
{
    public HotkeyChoice Hotkey { get; set; } = HotkeyChoice.RightCtrl;
    public string Language { get; set; } = "en";
    public InsertMethod InsertMethod { get; set; } = InsertMethod.Paste;
    public CleanupMode CleanupMode { get; set; } = CleanupMode.Polish;

    /// <summary>Opt-in local LLM polish (Ollama / llama.cpp / LM Studio on loopback). Off by default on Windows:
    /// there is no Apple Intelligence equivalent that ships with every PC.</summary>
    public bool UseLocalAi { get; set; } = false;
    public string AiEndpoint { get; set; } = "http://127.0.0.1:11434/v1";
    public string AiModel { get; set; } = "qwen2.5:3b-instruct";
    public string AiApiKey { get; set; } = "";

    public string Vocabulary { get; set; } = "";
    public string Replacements { get; set; } = "";
    public bool SaveHistory { get; set; } = true;
    public bool ShowOverlay { get; set; } = true;
    public bool LaunchAtLogin { get; set; } = false;
    public bool HasCompletedOnboarding { get; set; } = true;

    [JsonIgnore]
    public string[] VocabularyList => Vocabulary
        .Split(new[] { ',', '\n', ';' }, StringSplitOptions.RemoveEmptyEntries)
        .Select(part => part.Trim())
        .Where(part => part.Length > 0)
        .ToArray();

    [JsonIgnore]
    public IReadOnlyList<ReplacementRule> ReplacementRules => Crab.Core.ReplacementRule.ParseLines(Replacements);
}

public sealed record ReplacementRule(string From, string To)
{
    /// <summary>Lines like "tiny asr -> TinyASR" or "open ai => OpenAI".</summary>
    public static IReadOnlyList<ReplacementRule> ParseLines(string text)
    {
        var rules = new List<ReplacementRule>();
        foreach (var rawLine in text.Split('\n'))
        {
            var line = rawLine.Trim();
            if (line.Length == 0) continue;
            foreach (var separator in new[] { "=>", "->", "→" })
            {
                var index = line.IndexOf(separator, StringComparison.Ordinal);
                if (index < 0) continue;
                var from = line[..index].Trim();
                var to = line[(index + separator.Length)..].Trim();
                if (from.Length > 0)
                {
                    rules.Add(new ReplacementRule(from, to));
                    break;
                }
            }
        }
        return rules;
    }
}

public static class SettingsStore
{
    private static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static CrabSettings Load()
    {
        try
        {
            if (!File.Exists(AppPaths.SettingsFile)) return new CrabSettings();
            var json = File.ReadAllText(AppPaths.SettingsFile);
            var loaded = JsonSerializer.Deserialize<CrabSettings>(json, Options);
            return loaded ?? new CrabSettings();
        }
        catch
        {
            return new CrabSettings();
        }
    }

    public static void Save(CrabSettings settings)
    {
        AppPaths.EnsureDataDirectory();
        var json = JsonSerializer.Serialize(settings, Options);
        File.WriteAllText(AppPaths.SettingsFile, json);
    }
}
