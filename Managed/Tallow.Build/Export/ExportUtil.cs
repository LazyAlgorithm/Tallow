using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace Tallow.ManagedBuild.Export;

/// <summary>An export stops: <see cref="Usage"/> for a wrong command line or project (exit 2), else exit 1.</summary>
internal sealed class ExportException(string message, bool usage = false) : Exception(message)
{
    public bool Usage { get; } = usage;
}

/// <summary>The platforms a game is exported for.</summary>
internal enum Target { Linux, Windows, MacOS, Web, Android, IOS }

internal static class ExportUtil
{
    public static bool HostWindows => OperatingSystem.IsWindows();
    public static bool HostMac => OperatingSystem.IsMacOS();
    public static bool HostLinux => OperatingSystem.IsLinux();

    /// <summary>An environment value for <see cref="Run"/> that removes the variable.</summary>
    public const string Unset = "\u0000unset";

    /// <summary>Some networks give a computer IPv6 addresses that lead nowhere. A browser turns to IPv4 at once, but .NET waits
    /// two minutes for each address, longer than NuGet waits for an answer: exports stood still for ten minutes. If nuget.org
    /// does not answer over IPv6 within two seconds, the .NET commands started from here do without it.</summary>
    public static void AvoidDeadIPv6()
    {
        if (Environment.GetEnvironmentVariable(NoIPv6) != null)
            return;
        try
        {
            using var socket = new Socket(AddressFamily.InterNetworkV6, SocketType.Stream, ProtocolType.Tcp);
            if (socket.ConnectAsync("api.nuget.org", 443).Wait(2000))
                return;
        }
        catch (Exception)
        {
            return; // no IPv6 here, or refused: .NET finds that out at once too
        }
        Environment.SetEnvironmentVariable(NoIPv6, "1");
        // A build server started earlier would go on using it.
        Environment.SetEnvironmentVariable("DOTNET_CLI_USE_MSBUILD_SERVER", "0");
    }

    const string NoIPv6 = "DOTNET_SYSTEM_NET_DISABLEIPV6";

    /// <summary>For this program's own downloads. It must leave dead IPv6 addresses out itself: .NET has read the setting
    /// before <see cref="AvoidDeadIPv6"/> makes it.</summary>
    public static HttpClient Http(TimeSpan timeout)
    {
        AvoidDeadIPv6();
        var handler = new SocketsHttpHandler();
        if (Environment.GetEnvironmentVariable(NoIPv6) == "1")
            handler.ConnectCallback = async (context, cancel) =>
            {
                var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
                try
                {
                    // By address: given the name, .NET tries IPv6 here all the same, as the setting was made while it runs.
                    IPAddress[] addresses = await Dns.GetHostAddressesAsync(context.DnsEndPoint.Host, AddressFamily.InterNetwork, cancel);
                    await socket.ConnectAsync(addresses, context.DnsEndPoint.Port, cancel);
                    return new NetworkStream(socket, true);
                }
                catch
                {
                    socket.Dispose();
                    throw;
                }
            };
        return new HttpClient(handler) { Timeout = timeout };
    }

    /// <summary>A program's output, both streams (standard error after standard output).</summary>
    public sealed record Result(int ExitCode, string Output, string Error)
    {
        public string All => Output + Error;
    }

    /// <summary>Runs a program and waits for it. With <paramref name="capture"/> its output is returned, otherwise
    /// it goes to this program's own.</summary>
    public static Result Run(string file, IEnumerable<string> arguments, bool capture = false, string? directory = null,
        IDictionary<string, string>? environment = null)
    {
        var start = new ProcessStartInfo(file)
        {
            UseShellExecute = false,
            RedirectStandardOutput = capture,
            RedirectStandardError = capture,
        };
        foreach (string argument in arguments)
            start.ArgumentList.Add(argument);
        if (directory != null)
            start.WorkingDirectory = directory;
        if (environment != null)
            foreach (var (key, value) in environment)
            {
                // Unset marks a variable to take out rather than set.
                if (value == Unset)
                    start.Environment.Remove(key);
                else
                    start.Environment[key] = value;
            }
        using Process process = Process.Start(start) ?? throw new ExportException($"Could not start {file}.");
        if (!capture)
        {
            process.WaitForExit();
            return new Result(process.ExitCode, "", "");
        }
        Task<string> output = process.StandardOutput.ReadToEndAsync();
        Task<string> error = process.StandardError.ReadToEndAsync();
        process.WaitForExit();
        return new Result(process.ExitCode, output.Result, error.Result);
    }

    /// <summary>Like <see cref="Run"/>, but a program that cannot be started counts as a failure (exit -1).</summary>
    public static Result TryRun(string file, IEnumerable<string> arguments, bool capture = true, string? directory = null,
        IDictionary<string, string>? environment = null)
    {
        try
        {
            return Run(file, arguments, capture, directory, environment);
        }
        catch (Exception exception) when (exception is System.ComponentModel.Win32Exception or ExportException)
        {
            return new Result(-1, "", exception.Message);
        }
    }

    /// <summary>A program on PATH (with .exe on Windows), or null.</summary>
    public static string? Which(string name)
    {
        string path = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (string folder in path.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (string candidate in HostWindows ? new[] { name + ".exe", name } : new[] { name })
            {
                string full = Path.Combine(folder, candidate);
                if (File.Exists(full))
                    return full;
            }
        }
        return null;
    }

    /// <summary>Copies a folder's files and folders (links followed), skipping names <paramref name="skip"/> says to.</summary>
    public static void CopyTree(string source, string target, Func<string, bool>? skip = null)
    {
        Directory.CreateDirectory(target);
        foreach (string file in Directory.EnumerateFiles(source))
        {
            string name = Path.GetFileName(file);
            if (skip == null || !skip(name))
                File.Copy(file, Path.Combine(target, name), true);
        }
        foreach (string folder in Directory.EnumerateDirectories(source))
        {
            string name = Path.GetFileName(folder);
            if (skip == null || !skip(name))
                CopyTree(folder, Path.Combine(target, name), skip);
        }
    }

    /// <summary>Puts <paramref name="source"/> at <paramref name="destination"/>, as a hard link when the two are on
    /// the same filesystem (no extra space and no reading: a build's staging folder links the project's assets, which
    /// it only ever reads), else as a copy. A file already there is replaced.</summary>
    public static void LinkFile(string source, string destination, bool executable = false)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        if (File.Exists(destination) || Directory.Exists(destination))
            DeleteFileOrFolder(destination);
        try
        {
            File.CreateHardLink(destination, source);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or PlatformNotSupportedException)
        {
            File.Copy(source, destination, true);
        }
        if (executable)
            MakeExecutable(destination);
    }

    /// <summary><see cref="CopyTree"/> with every file hard-linked where it can be.</summary>
    public static void LinkTree(string source, string target, Func<string, bool>? skip = null)
    {
        Directory.CreateDirectory(target);
        foreach (string file in Directory.EnumerateFiles(source))
        {
            string name = Path.GetFileName(file);
            if (skip == null || !skip(name))
                LinkFile(file, Path.Combine(target, name));
        }
        foreach (string folder in Directory.EnumerateDirectories(source))
        {
            string name = Path.GetFileName(folder);
            if (skip == null || !skip(name))
                LinkTree(folder, Path.Combine(target, name), skip);
        }
    }

    static void DeleteFileOrFolder(string path)
    {
        if (Directory.Exists(path))
            Directory.Delete(path, true);
        else
            File.Delete(path);
    }

    /// <summary>Every file under a folder, as (path relative to it with forward slashes, full path), in name order.</summary>
    public static List<(string Relative, string Full)> Files(string folder)
    {
        var found = new List<(string, string)>();
        if (!Directory.Exists(folder))
            return found;
        foreach (string file in Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories))
            found.Add((Path.GetRelativePath(folder, file).Replace('\\', '/'), file));
        found.Sort((a, b) => string.CompareOrdinal(a.Item1, b.Item1));
        return found;
    }

    /// <summary>Whether any part of a relative path starts with a dot (hidden files and folders).</summary>
    public static bool Hidden(string relative) => relative.Split('/').Any(part => part.StartsWith('.'));

    public static long Size(string folder) =>
        Directory.Exists(folder) ? Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories).Sum(file => new FileInfo(file).Length) : 0;

    /// <summary>Python's os.path.splitext for '/'-separated paths: (root, extension with its dot, or "").</summary>
    public static (string Root, string Extension) SplitExt(string path)
    {
        int slash = path.LastIndexOf('/');
        int dot = path.LastIndexOf('.');
        if (dot <= slash)
            return (path, "");
        // Leading dots of the file name are not an extension (.gitignore).
        int start = slash + 1;
        while (start < dot && path[start] == '.')
            start++;
        if (start == dot)
            return (path, "");
        return (path[..dot], path[dot..]);
    }

    public static string DirName(string path)
    {
        int slash = path.LastIndexOf('/');
        return slash < 0 ? "" : path[..slash];
    }

    public static string BaseName(string path) => path[(path.LastIndexOf('/') + 1)..];

    /// <summary>Python's fnmatch: * and ? match any characters (slashes too), [...] sets, [!...] negated sets.</summary>
    public static bool FnMatch(string name, string pattern, bool ignoreCase = false)
    {
        var regex = new StringBuilder("^");
        for (int i = 0; i < pattern.Length; i++)
        {
            char c = pattern[i];
            if (c == '*')
                regex.Append(".*");
            else if (c == '?')
                regex.Append('.');
            else if (c == '[')
            {
                int j = i + 1;
                if (j < pattern.Length && pattern[j] == '!')
                    j++;
                if (j < pattern.Length && pattern[j] == ']')
                    j++;
                while (j < pattern.Length && pattern[j] != ']')
                    j++;
                if (j >= pattern.Length)
                    regex.Append("\\[");
                else
                {
                    string set = pattern[(i + 1)..j].Replace("\\", "\\\\");
                    if (set.StartsWith('!'))
                        set = "^" + set[1..];
                    else if (set.StartsWith('^'))
                        set = "\\" + set;
                    regex.Append('[').Append(set).Append(']');
                    i = j;
                }
            }
            else
                regex.Append(Regex.Escape(c.ToString()));
        }
        regex.Append('$');
        return Regex.IsMatch(name, regex.ToString(), RegexOptions.Singleline | RegexOptions.CultureInvariant |
            (ignoreCase ? RegexOptions.IgnoreCase : RegexOptions.None));
    }

    /// <summary>Reads key = value lines (project.tallow, .import files).</summary>
    public static Dictionary<string, string> ReadSettings(string path, Dictionary<string, string>? defaults = null)
    {
        var settings = defaults != null ? new Dictionary<string, string>(defaults) : new Dictionary<string, string>();
        if (!File.Exists(path))
            return settings;
        foreach (string line in ReadText(path).Split('\n'))
        {
            int equals = line.IndexOf('=');
            if (equals >= 0)
                settings[line[..equals].Trim()] = line[(equals + 1)..].Trim();
        }
        return settings;
    }

    /// <summary>A text file, invalid UTF-8 replaced (Python's errors='replace'); line ends normalised to \n.</summary>
    public static string ReadText(string path) => File.ReadAllText(path, new UTF8Encoding(false, false)).Replace("\r\n", "\n");

    /// <summary>The game's icon: the one project.tallow names (icon), else icon.png in the project or its src, else Tallow's.</summary>
    public static string Icon(string engine, string project, Dictionary<string, string> settings) =>
        new[] { settings.Get("icon") is { Length: > 0 } chosen ? Path.Combine(project, chosen) : "", Path.Combine(project, "icon.png"),
            Path.Combine(project, "src", "icon.png") }.FirstOrDefault(File.Exists) ?? Path.Combine(engine, "icon.png");

    public static string Get(this Dictionary<string, string> settings, string key, string fallback = "") =>
        settings.TryGetValue(key, out string? value) ? value : fallback;

    static readonly uint[] CrcTable = MakeCrcTable();

    static uint[] MakeCrcTable()
    {
        var table = new uint[256];
        for (uint n = 0; n < 256; n++)
        {
            uint c = n;
            for (int k = 0; k < 8; k++)
                c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[n] = c;
        }
        return table;
    }

    /// <summary>zlib's CRC-32.</summary>
    public static uint Crc32(ReadOnlySpan<byte> data)
    {
        uint crc = 0xFFFFFFFFu;
        foreach (byte b in data)
            crc = CrcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
        return crc ^ 0xFFFFFFFFu;
    }

    /// <summary>The same checksum for a file read a block at a time (for assets too big to hold in memory).</summary>
    public static uint Crc32(Stream stream)
    {
        uint crc = 0xFFFFFFFFu;
        var buffer = new byte[1 << 20];
        int read;
        while ((read = stream.Read(buffer, 0, buffer.Length)) > 0)
            for (int i = 0; i < read; i++)
                crc = CrcTable[(crc ^ buffer[i]) & 0xFF] ^ (crc >> 8);
        return crc ^ 0xFFFFFFFFu;
    }

    /// <summary>The cache folder for downloads and build helpers (Python's ~/.cache/tallow on Linux).</summary>
    public static string CacheFolder()
    {
        if (HostWindows)
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Tallow", "cache");
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (HostMac)
            return Path.Combine(home, "Library", "Caches", "tallow");
        string? xdg = Environment.GetEnvironmentVariable("XDG_CACHE_HOME");
        return Path.Combine(string.IsNullOrEmpty(xdg) ? Path.Combine(home, ".cache") : xdg, "tallow");
    }

    /// <summary>Whether a file is a program or library for Linux or macOS (ELF, Mach-O) or a script: what must be
    /// executable once unpacked there.</summary>
    public static bool LooksExecutable(string path)
    {
        Span<byte> head = stackalloc byte[4];
        using (var stream = File.OpenRead(path))
            if (stream.Read(head) < 4)
                return false;
        uint magic = (uint)(head[0] << 24 | head[1] << 16 | head[2] << 8 | head[3]);
        return magic is 0x7F454C46 or 0xCFFAEDFE or 0xCEFAEDFE or 0xFEEDFACF or 0xFEEDFACE or 0xCAFEBABE || (head[0] == '#' && head[1] == '!');
    }

    /// <summary>Zips a game folder as <paramref name="zipPath"/> (one top folder, named like the game's), with each
    /// file's Unix permissions: programs and libraries executable, everything else readable. A folder made on Windows
    /// has no permissions to keep, and a Linux or macOS player cannot start from a zip without them, so a game for
    /// those systems is shared as this zip.</summary>
    public static void WriteZip(string folder, string zipPath)
    {
        string root = Path.GetFileName(folder.TrimEnd('/', '\\'));
        string temporary = zipPath + ".tmp";
        File.Delete(temporary);
        using (var zip = System.IO.Compression.ZipFile.Open(temporary, System.IO.Compression.ZipArchiveMode.Create))
        {
            var directory = zip.CreateEntry(root + "/");
            directory.ExternalAttributes = unchecked((int)(0x41ED_0000u | 0x10u)); // drwxr-xr-x, and the DOS folder flag
            foreach (string file in Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories).Order(StringComparer.Ordinal))
            {
                string relative = Path.GetRelativePath(folder, file).Replace('\\', '/');
                var entry = System.IO.Compression.ZipFileExtensions.CreateEntryFromFile(zip, file, root + "/" + relative,
                    System.IO.Compression.CompressionLevel.Optimal);
                uint mode = LooksExecutable(file) ? 0x81EDu : 0x81A4u; // -rwxr-xr-x or -rw-r--r--
                entry.ExternalAttributes = unchecked((int)(mode << 16));
            }
        }
        MarkUnixZip(temporary);
        File.Move(temporary, zipPath, true);
    }

    /// <summary>Marks every entry of a zip as made on Unix ("version made by" 3). unzip and macOS's Archive Utility
    /// read an entry's permissions only then, and .NET writes the system it runs on (on Windows, 0).</summary>
    static void MarkUnixZip(string path)
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.ReadWrite);
        // The end of central directory record (at most 64 KB of comment after it): where the central directory starts
        // and how many entries it has.
        int tailLength = (int)Math.Min(stream.Length, 22 + 65535 + 20);
        byte[] tail = new byte[tailLength];
        stream.Seek(-tailLength, SeekOrigin.End);
        stream.ReadExactly(tail);
        int end = -1;
        for (int i = tailLength - 22; i >= 0; i--)
            if (BitConverter.ToUInt32(tail, i) == 0x06054B50)
            {
                end = i;
                break;
            }
        if (end < 0)
            throw new ExportException($"{path} is not a zip file.");
        long offset = BitConverter.ToUInt32(tail, end + 16);
        long count = BitConverter.ToUInt16(tail, end + 10);
        byte[] buffer = new byte[56];
        if (offset == 0xFFFFFFFF || count == 0xFFFF)
        {
            // Zip64: the real values are in the Zip64 end record, which its locator (just before) points at.
            long record = (long)BitConverter.ToUInt64(tail, end - 20 + 8);
            stream.Seek(record, SeekOrigin.Begin);
            stream.ReadExactly(buffer, 0, 56);
            count = (long)BitConverter.ToUInt64(buffer, 32);
            offset = (long)BitConverter.ToUInt64(buffer, 48);
        }
        long at = offset;
        for (long i = 0; i < count; i++)
        {
            stream.Seek(at, SeekOrigin.Begin);
            stream.ReadExactly(buffer, 0, 46);
            if (BitConverter.ToUInt32(buffer, 0) != 0x02014B50)
                throw new ExportException($"{path}: unexpected zip layout.");
            stream.Seek(at + 5, SeekOrigin.Begin);
            stream.WriteByte(3); // version made by: Unix
            at += 46 + BitConverter.ToUInt16(buffer, 28) + BitConverter.ToUInt16(buffer, 30) + BitConverter.ToUInt16(buffer, 32);
        }
    }

    public static void MakeExecutable(string path)
    {
        if (!OperatingSystem.IsWindows() && File.Exists(path))
            File.SetUnixFileMode(path, File.GetUnixFileMode(path) | UnixFileMode.UserExecute | UnixFileMode.GroupExecute |
                UnixFileMode.OtherExecute);
    }

    /// <summary>This machine's .NET runtime identifier: linux-x64, win-x64, osx-arm64...</summary>
    public static string HostRid()
    {
        string os = HostWindows ? "win" : HostMac ? "osx" : "linux";
        string arch = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "arm64" : "x64";
        return $"{os}-{arch}";
    }
}
