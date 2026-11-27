using System.Globalization;

namespace Tallow.ManagedBuild;

/// <summary>Mirrors Engine/Core/EngineDataVersion.bf, including strict manifest grammar.</summary>
internal static class EngineDataVersion
{
    public const uint Current = 1;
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
}
