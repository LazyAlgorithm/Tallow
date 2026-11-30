using System.Globalization;
using System.Text.Json;

namespace Tallow.ManagedBuild;

/// <summary>Mirrors Engine/Core/EngineDataVersion.bf, including strict manifest grammar.</summary>
internal static class EngineDataVersion
{
    /// <summary>Revision 2 advertises persisted shared physics pose ownership (format 2 0).</summary>
    public const uint Current = 2;
    public const string Key = "minimumEngineDataVersion";

    public static uint Read(string text)
    {
        uint minimum = 0;
        bool found = false;
        foreach (string raw in text.Split('\n'))
        {
            string line = raw.Trim();
            if (line.StartsWith('\uFEFF')) line = line[1..];
            if (line.Length == 0 || line.StartsWith('#')) continue;
            int eq = line.IndexOf('=');
            string key = (eq < 0 ? line : line[..eq]).Trim();
            if (key != Key)
            {
                if (eq < 0 && line.StartsWith(Key, StringComparison.Ordinal) && line.Length > Key.Length &&
                    (line[Key.Length] == ' ' || line[Key.Length] == '\t'))
                    throw new ArgumentException("Invalid or duplicate minimumEngineDataVersion; expected one unsigned decimal integer.");
                continue;
            }
            string value = eq < 0 ? "" : line[(eq + 1)..].Trim();
            if (found || value.Length == 0 || value.Any(c => c < '0' || c > '9') ||
                !uint.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out minimum))
                throw new ArgumentException("Invalid or duplicate minimumEngineDataVersion; expected one unsigned decimal integer.");
            found = true;
        }
        return minimum;
    }

    public static uint Accept(string text)
    {
        uint minimum = Read(text);
        if (minimum > Current)
            throw new ArgumentException($"This content requires minimumEngineDataVersion {minimum}; this engine supports {Current}. " +
                "Use a compatible engine; content was not opened or changed.");
        return minimum;
    }

    public static void CheckProject(string project)
    {
        string path = Path.Combine(project, "project.tallow");
        if (File.Exists(path)) Accept(File.ReadAllText(path));
    }

    /// <summary>The data revision the selected engine root implements: a source checkout states it in
    /// EngineDataVersion.bf; a package states optional data_revision in tallow-version.json (missing is zero).</summary>
    public static uint EngineRevision(string engineRoot)
    {
        string source = Path.Combine(engineRoot, "Engine", "src", "Core", "EngineDataVersion.bf");
        if (File.Exists(source))
        {
            string text = File.ReadAllText(source);
            int at = text.IndexOf("const uint32 Current", StringComparison.Ordinal);
            int equals = at < 0 ? -1 : text.IndexOf('=', at);
            int end = equals < 0 ? -1 : text.IndexOf(';', equals);
            if (equals < 0 || end < 0)
                return 0;
            string value = text[(equals + 1)..end].Trim();
            return uint.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out uint revision) ? revision : 0;
        }
        string manifest = Path.Combine(engineRoot, "tallow-version.json");
        if (!File.Exists(manifest))
            return 0;
        using JsonDocument document = JsonDocument.Parse(File.ReadAllText(manifest));
        return document.RootElement.TryGetProperty("data_revision", out var key) && key.TryGetUInt32(out uint parsed) ? parsed : 0;
    }

    /// <summary>Refuses a selected engine root that does not implement the project's data revision.</summary>
    public static void AttestEngine(string engineRoot, uint minimum)
    {
        if (minimum == 0)
            return;
        uint supported = EngineRevision(engineRoot);
        if (supported < minimum)
            throw new ArgumentException($"The selected engine {engineRoot} supports data revision {supported}; this project needs {minimum}. " +
                "Use a matching engine build.");
    }

    /// <summary>Refuses a source checkout's precompiled player that was built before the revision-defining source.
    /// A package's manifest already covers the player it ships; a missing player is reported by the exporter.</summary>
    public static void AttestPlayer(string engineRoot, string player, uint minimum)
    {
        if (minimum == 0 || !File.Exists(player))
            return;
        string source = Path.Combine(engineRoot, "Engine", "src", "Core", "EngineDataVersion.bf");
        if (!File.Exists(source))
            return;
        string log = player + ".build.txt";
        if (!File.Exists(log))
            throw new ArgumentException($"The precompiled player {player} has no build log; rebuild the Player workspace before exporting for data revision {minimum}.");
        if (File.GetLastWriteTimeUtc(log) < File.GetLastWriteTimeUtc(source))
            throw new ArgumentException($"The precompiled player {player} predates this engine's data revision {minimum}; rebuild the Player workspace before exporting.");
    }
}
