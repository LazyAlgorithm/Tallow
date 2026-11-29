using System;
using System.Collections;
using System.IO;

namespace Tallow;

enum SceneFormatError { None, InvalidHeader, UnsupportedMajor, UnsupportedMinor }

/// Shared scene, prefab and object-fragment preflight. No scene/ECS mutation.
static class SceneFormat
{
	public static SceneFormatError Read(StringView text, out int32 major)
	{
		major = 0; // Unversioned content is the legacy format.
		bool found = false;
		List<StringView> tokens = scope .();
		List<String> storage = scope .();
		defer { ClearAndDeleteItems!(storage); }
		for (var line in text.Split('\n'))
		{
			line.Trim();
			// Pack-aware reads can retain a UTF-8 BOM. It must not hide a
			// future-version declaration from preflight.
			if (line.StartsWith("\xEF\xBB\xBF")) line = line.Substring(3);
			if (!line.StartsWith("format")) continue;
			tokens.Clear();
			SceneSerializer.Tokenize(line, tokens, storage);
			if (tokens.Count == 0 || tokens[0] != "format") continue;
			if (found || tokens.Count != 3 || line.Contains('"')) return .InvalidHeader;
			found = true;
			// Version numbers are unsigned decimal integers, with no signs,
			// exponents, quoting, truncation or overflow fallback to schema zero.
			for (int i = 1; i < 3; i++)
			{
				if (tokens[i].IsEmpty) return .InvalidHeader;
				for (let c in tokens[i].RawChars)
					if (c < '0' || c > '9') return .InvalidHeader;
			}
			if (!(uint32.Parse(tokens[1]) case .Ok(let parsedMajor))) return .InvalidHeader;
			if (!(uint32.Parse(tokens[2]) case .Ok(let minor))) return .InvalidHeader;
			if (parsedMajor != 1) return .UnsupportedMajor;
			// Unknown known-component fields cannot yet be preserved verbatim.
			// Refuse the whole document rather than permit a lossy editable load.
			if (minor != 0) return .UnsupportedMinor;
			major = 1;
		}
		return .None;
	}

	public static bool Accept(StringView text, out int32 major)
	{
		let error = Read(text, out major);
		if (error != .None)
		{
			Log.Error(scope $"Scene/prefab format rejected ({error}). This build reads unversioned content and format 1 0; use an engine supporting the document's format. Content was not loaded.");
			return false;
		}
		let migrationError = scope String();
		if (!SceneMigrations.Validate(SceneMigrations.DocumentRevision(major), migrationError))
		{
			Log.Error(migrationError);
			return false;
		}
		return true;
	}

	/// The data revision a serialized document declares. The format-1 envelope is
	/// revision 1; unversioned legacy content is revision 0.
	public static uint32 DataRevision(StringView text)
	{
		if (Read(text, var major) != .None) return 0;
		return SceneMigrations.DocumentRevision(major);
	}

	public static void Write(Scene scene, String text)
	{
		if (scene.SerializedFormat == 1 && !text.StartsWith("format 1 0\n"))
			text.Insert(0, "format 1 0\n");
	}

	/// Also protect a future document chosen as a save destination. Refusing
	/// its load must not allow a later Save As to silently strip its semantics.
	public static bool CanOverwrite(StringView path)
	{
		if (!File.Exists(path)) return true;
		let text = scope String();
		if (File.ReadAllText(path, text) case .Err)
		{
			Log.Error(scope $"Could not inspect scene/prefab before saving: {path}");
			return false;
		}
		return Accept(text, var major);
	}
}
