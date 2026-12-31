using System.Text.Json;
using System.Text.Json.Serialization;

namespace Crab.Core;

public sealed class HistoryEntry
{
    public DateTime At { get; set; }
    public string Text { get; set; } = "";
    public string Raw { get; set; } = "";
    public string Engine { get; set; } = "";
    public string? Note { get; set; }
    public string? App { get; set; }
}

/// <summary>Local transcript history: the last 300 entries in %APPDATA%\Crab\history.json. Audio is never stored.</summary>
public static class HistoryStore
{
    public const int MaxEntries = 300;

    private static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static List<HistoryEntry> Load()
    {
        try
        {
            if (!File.Exists(AppPaths.HistoryFile)) return new List<HistoryEntry>();
            var entries = JsonSerializer.Deserialize<List<HistoryEntry>>(File.ReadAllText(AppPaths.HistoryFile), Options);
            return entries ?? new List<HistoryEntry>();
        }
        catch
        {
            return new List<HistoryEntry>();
        }
    }

    public static void Append(HistoryEntry entry)
    {
        try
        {
            AppPaths.EnsureDataDirectory();
            var entries = Load();
            entries.Add(entry);
            if (entries.Count > MaxEntries) entries = entries.GetRange(entries.Count - MaxEntries, MaxEntries);
            File.WriteAllText(AppPaths.HistoryFile, JsonSerializer.Serialize(entries, Options));
        }
        catch (Exception ex)
        {
            AppPaths.Log("history save failed: " + ex.Message);
        }
    }
}
