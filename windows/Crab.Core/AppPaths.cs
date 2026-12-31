using System.Runtime.InteropServices;

namespace Crab.Core;

/// <summary>Where Crab keeps local data. On Windows: %APPDATA%\Crab. Nothing here touches the network.</summary>
public static class AppPaths
{
    /// <summary>Overridable for tests via CRAB_DATA_DIR.</summary>
    public static string DataDirectory
    {
        get
        {
            var custom = Environment.GetEnvironmentVariable("CRAB_DATA_DIR");
            if (!string.IsNullOrWhiteSpace(custom)) return custom;
            var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            if (string.IsNullOrEmpty(appData)) appData = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config");
            return Path.Combine(appData, "Crab");
        }
    }

    public static string SettingsFile => Path.Combine(DataDirectory, "settings.json");
    public static string HistoryFile => Path.Combine(DataDirectory, "history.json");
    public static string LogFile => Path.Combine(DataDirectory, "crab.log");

    public static string ModelsDirectory
    {
        get
        {
            var custom = Environment.GetEnvironmentVariable("CRAB_MODELS_DIR");
            if (!string.IsNullOrWhiteSpace(custom)) return custom;
            return Path.Combine(DataDirectory, "models");
        }
    }

    public static bool IsWindows => RuntimeInformation.IsOSPlatform(OSPlatform.Windows);
    public static bool IsMacOS => RuntimeInformation.IsOSPlatform(OSPlatform.OSX);
    public static bool IsLinux => RuntimeInformation.IsOSPlatform(OSPlatform.Linux);

    public static void EnsureDataDirectory()
    {
        Directory.CreateDirectory(DataDirectory);
    }

    /// <summary>Appends a line to the local diagnostics log. Never throws.</summary>
    public static void Log(string message)
    {
        try
        {
            EnsureDataDirectory();
            var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {message}{Environment.NewLine}";
            File.AppendAllText(LogFile, line);
        }
        catch
        {
            // Diagnostics must never break dictation.
        }
    }
}
