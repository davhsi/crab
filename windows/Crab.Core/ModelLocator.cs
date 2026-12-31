namespace Crab.Core;

/// <summary>The on-device model files TinyASR needs. Everything is local: nothing here touches the network.</summary>
public sealed class ModelPaths
{
    public string Directory { get; }
    public string Main { get; }      // en-es-it-pt.tzf
    public string Vad { get; }       // silero_vad.onnx
    public string Para { get; }      // tinypar.tpar
    public string? Lid { get; }      // tinylid.bin (optional, not wired yet)
    public string PackName { get; }

    public ModelPaths(string directory, string main, string vad, string para, string? lid, string packName)
    {
        Directory = directory;
        Main = main;
        Vad = vad;
        Para = para;
        Lid = lid;
        PackName = packName;
    }

    public string Identity => Main + "|" + Vad + "|" + Para;
}

public static class ModelLocator
{
    public const string PackFile = "en-es-it-pt.tzf";
    public const string VadFile = "silero_vad.onnx";
    public const string ParaFile = "tinypar.tpar";
    public const string LidFile = "tinylid.bin";

    /// <summary>Looks for a model directory in the usual places: explicit dir, CRAB_MODELS_DIR,
    /// the app folder, %APPDATA%\Crab\models, and (for development) the repository's models/ folder.</summary>
    public static ModelPaths? Locate(string? explicitDirectory = null)
    {
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(explicitDirectory)) candidates.Add(explicitDirectory);
        var env = Environment.GetEnvironmentVariable("CRAB_MODELS_DIR");
        if (!string.IsNullOrWhiteSpace(env)) candidates.Add(env);
        var baseDir = AppContext.BaseDirectory;
        candidates.Add(Path.Combine(baseDir, "models"));
        candidates.Add(AppPaths.ModelsDirectory);

        // Development fallbacks: walk up from bin/<config>/<tfm> to the repository's windows/ and root models/.
        var dir = new DirectoryInfo(baseDir);
        for (var i = 0; i < 6 && dir != null; i++, dir = dir.Parent)
        {
            candidates.Add(Path.Combine(dir.FullName, "models"));
            candidates.Add(Path.Combine(dir.FullName, "windows", "models"));
        }

        foreach (var candidate in candidates.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            var main = Path.Combine(candidate, PackFile);
            var vad = Path.Combine(candidate, VadFile);
            if (!File.Exists(main) || !File.Exists(vad)) continue;
            var para = Path.Combine(candidate, ParaFile);
            var lid = Path.Combine(candidate, LidFile);
            return new ModelPaths(
                candidate,
                main,
                vad,
                para,
                File.Exists(lid) ? lid : null,
                Path.GetFileName(candidate.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)));
        }
        return null;
    }
}
