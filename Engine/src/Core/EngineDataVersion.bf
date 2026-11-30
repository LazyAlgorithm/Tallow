using System;
using System.IO;

namespace Tallow;

/// Monotonic data-compatibility revision, independent of release names and Git
/// ancestry. Revision 1 provides scene/prefab format 1 0 and this manifest gate.
/// Revision 2 advertises persisted shared physics pose ownership: a document
/// carrying a `poseowner` line is written as format 2 0 and raises the bound
/// project's floor, so a revision-1 engine refuses it instead of dropping the
/// owner. Documents without an explicit owner keep revision 1.
static class EngineDataVersion
{
	public const uint32 Current = 2;
	public const String Key = "minimumEngineDataVersion";

	/// Missing means legacy revision zero. Reject duplicate/malformed declarations
	/// rather than silently downgrade. Same grammar in Tallow.Build.
	public static bool Read(StringView text, out uint32 minimum, String error)
	{
		minimum = 0;
		bool found = false;
		for (var line in text.Split('\n'))
		{
			line.Trim();
			if (line.StartsWith("\xEF\xBB\xBF")) line = line.Substring(3);
			if (line.IsEmpty || line.StartsWith('#')) continue;
			let eq = line.IndexOf('=');
			var key = eq >= 0 ? line.Substring(0, eq) : line;
			key.Trim();
			if (key != Key)
			{
				if (eq < 0 && line.StartsWith(Key) && line.Length > Key.Length &&
					(line[Key.Length] == ' ' || line[Key.Length] == '\t')) return Invalid(error);
				continue;
			}
			if (found || eq < 0) return Invalid(error);
			found = true;
			var value = line.Substring(eq + 1);
			value.Trim();
			if (value.IsEmpty) return Invalid(error);
			for (let c in value.RawChars)
				if (c < '0' || c > '9') return Invalid(error);
			if (!(uint32.Parse(value) case .Ok(let parsed))) return Invalid(error);
			minimum = parsed;
		}
		return true;
	}

	static bool Invalid(String error)
	{
		error.Set("Invalid or duplicate minimumEngineDataVersion; expected one unsigned decimal integer.");
		return false;
	}

	public static bool Accept(StringView text, out uint32 minimum, String error)
	{
		if (!Read(text, out minimum, error)) return false;
		if (minimum <= Current) return true;
		error.Set(scope $"This content requires minimumEngineDataVersion {minimum}; this engine supports {Current}. Use a compatible engine; content was not opened or changed.");
		return false;
	}

	/// Must run before relocation, project generation, upgrade or editor startup.
	public static bool CheckProject(StringView path, String error)
	{
		let text = scope String();
		let file = scope $"{path}/project.tallow";
		if (!File.Exists(file)) return true; // Existing callers handle missing projects/legacy names.
		if (File.ReadAllText(file, text) case .Err)
		{
			error.Set(scope $"Could not inspect {file} before opening the project.");
			return false;
		}
		return Accept(text, var minimum, error);
	}
}
