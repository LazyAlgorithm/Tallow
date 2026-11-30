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
			if (parsedMajor != 1 && parsedMajor != 2) return .UnsupportedMajor;
			// Unknown known-component fields cannot yet be preserved verbatim.
			// Refuse the whole document rather than permit a lossy editable load.
			if (minor != 0) return .UnsupportedMinor;
			major = (int32)parsedMajor;
		}
		return .None;
	}

	public static bool Accept(StringView text, out int32 major)
	{
		let error = Read(text, out major);
		if (error != .None)
		{
			Log.Error(scope $"Scene/prefab format rejected ({error}). This build reads unversioned content, format 1 0 and format 2 0; use an engine supporting the document's format. Content was not loaded.");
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
	/// revision 1 and format 2 is revision 2; unversioned legacy content is
	/// revision 0. A format-1 document that already carries a `poseowner` line is
	/// revision 2 in effect, so the revision-1 save that produced it is upgraded
	/// on the next explicit save and advertised to older engines now.
	public static uint32 DataRevision(StringView text)
	{
		if (Read(text, var major) != .None) return 0;
		let revision = SceneMigrations.DocumentRevision(major);
		return HasPhysicsOwner(text) ? Math.Max(revision, 2u) : revision;
	}

	/// One `poseowner <policy>` line at the start of a line. Field contents are
	/// never matched, and Auto is not serialized, so any such line needs revision 2.
	public static bool HasPhysicsOwner(StringView text)
	{
		for (var line in text.Split('\n'))
		{
			line.Trim();
			if (line.StartsWith("\xEF\xBB\xBF")) line = line.Substring(3);
			if (!line.StartsWith("poseowner") || line.Length <= "poseowner".Length) continue;
			let separator = line["poseowner".Length];
			if (separator == ' ' || separator == '\t') return true;
		}
		return false;
	}

	/// An explicit physics pose owner anywhere in the scene requires revision 2.
	/// The envelope is written before objects are serialized, so this inspects the
	/// authored scene rather than the partial text.
	static bool SceneHasPhysicsOwner(Scene scene)
	{
		if (scene == null) return false;
		for (let object in scene.Objects)
		{
			if (object == null || object.IsDestroyed) continue;
			if (object.Transform.physicsPoseOwner != .Auto) return true;
		}
		return false;
	}

	/// Writes the shared document envelope. Untouched legacy content stays
	/// schema 0; a revision-1 save writes 1 0; a document carrying an explicit
	/// physics pose owner writes 2 0, even when the scene was never versioned, so
	/// an older engine refuses it instead of silently dropping the owner.
	public static void Write(Scene scene, String text)
	{
		if (scene == null) return;
		let owner = SceneHasPhysicsOwner(scene);
		if (scene.SerializedFormat <= 0 && !owner) return;
		let revision = (owner || scene.SerializedFormat >= 2) ? 2 : 1;
		if (text.StartsWith("format 2 0\n")) return;
		if (text.StartsWith("format 1 0\n"))
		{
			if (revision >= 2)
			{
				let body = scope String(text.Substring("format 1 0\n".Length));
				text.Set("format 2 0\n");
				text.Append(body);
			}
			return;
		}
		text.Insert(0, revision >= 2 ? "format 2 0\n" : "format 1 0\n");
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
