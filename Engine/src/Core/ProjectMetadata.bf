using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// The bound project's published data-compatibility floor, and its transactional
/// publication. The editor binds a project when it opens it; a game, a bare test
/// or a standalone scene has no bound project and only the running engine's
/// support is checked. Raising the floor attests the project's selected engine
/// and precompiled player first, then replaces project.tallow atomically. A
/// failed document write restores the previous floor, so a save cannot leave a
/// requirement that no document uses.
static class ProjectMetadata
{
	static String sProject = new .() ~ delete _;
	static uint32 sPublished;
	// The revision this process raised the bound document to, for rollback.
	static uint32 sActivatedTo;

	public static bool Bound => !sProject.IsEmpty;
	public static uint32 Published => sPublished;

	/// The editor calls this after loading project.tallow; published is its
	/// accepted minimumEngineDataVersion.
	public static void Bind(StringView projectFolder, uint32 published)
	{
		sProject.Set(projectFolder);
		sPublished = published;
		sActivatedTo = 0;
	}

	public static void Unbind()
	{
		sProject.Clear();
		sPublished = 0;
		sActivatedTo = 0;
	}

	/// Raises the bound project's floor to revision when it is lower. revision 0
	/// needs no metadata. previous receives the floor the caller must restore if
	/// the document write it is preparing fails.
	public static bool Activate(uint32 revision, out uint32 previous, String error)
	{
		previous = sPublished;
		if (revision == 0) return true;
		if (revision > EngineDataVersion.Current)
		{
			error.Set(scope $"Cannot activate data revision {revision}; this engine supports {EngineDataVersion.Current}.");
			return false;
		}
		if (!Bound) return true;
		let document = scope String();
		if (!ReadDocument(document, var published, error)) return false;
		if (published >= revision)
		{
			sPublished = published;
			previous = published;
			return true;
		}
		if (!Attest(sProject, document, revision, error)) return false;
		let updated = scope String();
		if (!Raise(document, revision, updated))
		{
			error.Set(scope $"Could not publish data revision {revision}; {sProject}/project.tallow has an invalid declaration.");
			return false;
		}
		if (!AtomicFile.Write(scope $"{sProject}/project.tallow", updated, "project settings"))
		{
			error.Set(scope $"Could not publish data revision {revision} to {sProject}/project.tallow; the project was not changed.");
			return false;
		}
		sPublished = revision;
		sActivatedTo = revision;
		return true;
	}

	/// Puts the floor back after the document write Activate prepared for failed.
	/// A floor another writer raised in the meantime is retained.
	public static bool Restore(uint32 previous, String error)
	{
		if (!Bound || sActivatedTo == 0) return true;
		let raised = sActivatedTo;
		sActivatedTo = 0;
		let document = scope String();
		if (!ReadDocument(document, var published, error)) return false;
		if (published <= previous)
		{
			sPublished = published;
			return true;
		}
		if (published != raised)
		{
			error.Set(scope $"Project metadata changed while the save failed; data revision {published} is retained.");
			return false;
		}
		let updated = scope String();
		if (!Raise(document, previous, updated))
		{
			error.Set(scope $"Could not restore data revision {previous}; {sProject}/project.tallow has an invalid declaration.");
			return false;
		}
		if (!AtomicFile.Write(scope $"{sProject}/project.tallow", updated, "project settings"))
		{
			error.Set(scope $"Could not restore data revision {previous} to {sProject}/project.tallow.");
			return false;
		}
		sPublished = previous;
		return true;
	}

	/// Whether the settings' selected engine, and its precompiled player when one
	/// exists for this machine, support revision. A source checkout states its
	/// revision in EngineDataVersion.bf; a packaged engine states it as the
	/// optional data_revision in tallow-version.json (missing means legacy zero).
	public static bool Attest(StringView projectFolder, StringView settingsText, uint32 revision, String error)
	{
		let selected = scope String();
		if (!SelectedEngine(settingsText, selected) || selected.IsEmpty) return true;
		let root = scope String();
		if (Path.IsPathRooted(selected))
			root.Set(selected);
		else
			root.AppendF("{}/{}", projectFolder, selected);
		Normalize(root);

		uint32 supported = 0;
		let source = scope $"{root}/Engine/src/Core/EngineDataVersion.bf";
		if (File.Exists(source))
		{
			let text = scope String();
			if ((File.ReadAllText(source, text) case .Err) || !SourceRevision(text, out supported))
			{
				error.Set(scope $"Selected engine {root} does not state its data revision; use this engine or a matching build.");
				return false;
			}
		}
		else
		{
			let manifest = scope $"{root}/tallow-version.json";
			if (!File.Exists(manifest))
			{
				error.Set(scope $"Selected engine {root} is not a Tallow engine; its data revision cannot be attested.");
				return false;
			}
			let text = scope String();
			if (File.ReadAllText(manifest, text) case .Err)
			{
				error.Set(scope $"Could not inspect the selected engine's {manifest}.");
				return false;
			}
			// An engine package written before data revisions existed supports zero.
			if (!JsonUint(text, "data_revision", out supported)) supported = 0;
		}
		if (supported < revision)
		{
			error.Set(scope $"Selected engine {root} supports data revision {supported}; this content needs {revision}. Use a matching engine.");
			return false;
		}
		return AttestPlayer(root, source, revision, error);
	}

	/// Where this machine's precompiled player lives for an engine root.
	public static void HostPlayerPath(StringView engineRoot, String outPath)
	{
#if BF_PLATFORM_WINDOWS
		let platform = "Win64";
		let suffix = ".exe";
#elif BF_PLATFORM_MACOS
		let platform = "macOS";
		let suffix = "";
#else
		let platform = "Linux64";
		let suffix = "";
#endif
		outPath.AppendF("{}/Player/build/Release_{}/TallowPlayer/TallowPlayer{}", engineRoot, platform, suffix);
	}

	/// A source checkout's player is attested by its build log: the log must be at
	/// least as new as the revision-defining source. A package's manifest covers
	/// the player it ships. No player for this machine means nothing to attest.
	static bool AttestPlayer(StringView root, StringView source, uint32 revision, String error)
	{
		if (!File.Exists(source)) return true;
		let player = scope String();
		HostPlayerPath(root, player);
		if (!File.Exists(player)) return true;
		let log = scope String(player)..Append(".build.txt");
		if (!File.Exists(log))
		{
			error.Set(scope $"The precompiled player {player} has no build log; rebuild the player before activating data revision {revision}.");
			return false;
		}
		DateTime built;
		if (!Written(log, out built))
		{
			error.Set(scope $"Could not inspect the precompiled player {player}; rebuild it before activating data revision {revision}.");
			return false;
		}
		DateTime sourceTime;
		if (!Written(source, out sourceTime))
		{
			error.Set(scope $"Could not inspect the precompiled player {player}; rebuild it before activating data revision {revision}.");
			return false;
		}
		if (built < sourceTime)
		{
			error.Set(scope $"The precompiled player {player} predates this engine's data revision {revision}; rebuild the player before activating it.");
			return false;
		}
		return true;
	}

	static bool Written(StringView path, out DateTime time)
	{
		time = default;
		if (!(File.GetLastWriteTimeUtc(path) case .Ok(let stamp))) return false;
		time = stamp;
		return true;
	}

	static bool ReadDocument(String text, out uint32 published, String error)
	{
		published = 0;
		let file = scope $"{sProject}/project.tallow";
		if (File.ReadAllText(file, text) case .Err)
		{
			error.Set(scope $"Could not inspect {file} before activating its data revision.");
			return false;
		}
		return EngineDataVersion.Accept(text, out published, error);
	}

	static bool SettingsLine(StringView text, StringView wanted, String output)
	{
		for (var line in text.Split('\n'))
		{
			line.Trim();
			if (line.StartsWith("\xEF\xBB\xBF")) line = line.Substring(3);
			let equals = line.IndexOf('=');
			if (equals < 0) continue;
			var key = line.Substring(0, equals);
			key.Trim();
			if (key != wanted) continue;
			var value = line.Substring(equals + 1);
			value.Trim();
			output.Set(value);
			return true;
		}
		return false;
	}

	static bool SelectedEngine(StringView text, String output) => SettingsLine(text, "engine", output);

	/// Ordered rewrite of the single minimumEngineDataVersion line. revision 0
	/// removes it at the same line so a restored document keeps its other bytes.
	static bool Raise(StringView text, uint32 revision, String output)
	{
		bool found = false;
		var start = 0;
		while (start <= text.Length)
		{
			var end = text.IndexOf('\n', start);
			bool last = end < 0;
			if (last) end = text.Length;
			let line = text.Substring(start, end - start);
			if (SettingsKeyLine(line))
			{
				found = true;
				if (revision > 0)
				{
					output.AppendF("{} = {}", EngineDataVersion.Key, revision);
					if (!last) output.Append('\n');
				}
			}
			else
			{
				output.Append(line);
				if (!last) output.Append('\n');
			}
			if (last) break;
			start = end + 1;
		}
		if (!found && revision > 0)
		{
			let line = scope $"{EngineDataVersion.Key} = {revision}\n";
			output.Insert(0, line);
		}
		return true;
	}

	static bool SettingsKeyLine(StringView lineIn)
	{
		var line = lineIn;
		line.Trim();
		if (line.StartsWith("\xEF\xBB\xBF")) line = line.Substring(3);
		let equals = line.IndexOf('=');
		if (equals < 0) return false;
		var key = line.Substring(0, equals);
		key.Trim();
		return key == EngineDataVersion.Key;
	}

	/// The uint value of a top-level JSON key, for an engine package manifest.
	static bool JsonUint(StringView text, StringView key, out uint32 value)
	{
		value = 0;
		let quoted = scope $"\"{key}\"";
		var at = text.IndexOf(quoted);
		if (at < 0) return false;
		at += quoted.Length;
		while (at < text.Length && (text[at] == ' ' || text[at] == '\t' || text[at] == '\r' || text[at] == '\n')) at++;
		if (at >= text.Length || text[at] != ':') return false;
		at++;
		while (at < text.Length && (text[at] == ' ' || text[at] == '\t' || text[at] == '\r' || text[at] == '\n')) at++;
		var end = at;
		while (end < text.Length && text[end].IsDigit) end++;
		if (end == at) return false;
		if (!(uint32.Parse(text.Substring(at, end - at)) case .Ok(let parsed))) return false;
		value = parsed;
		return true;
	}

	/// `public const uint32 Current = N;` in a source checkout's EngineDataVersion.bf.
	static bool SourceRevision(StringView text, out uint32 revision)
	{
		revision = 0;
		let marker = "const uint32 Current";
		var at = text.IndexOf(marker);
		if (at < 0) return false;
		at += marker.Length;
		let statementEnd = text.IndexOf(';', at);
		if (statementEnd < 0) return false;
		let statement = text.Substring(at, statementEnd - at);
		let equals = statement.IndexOf('=');
		if (equals < 0) return false;
		var value = statement.Substring(equals + 1);
		value.Trim();
		if (value.IsEmpty) return false;
		for (let c in value.RawChars)
			if (c < '0' || c > '9') return false;
		if (!(uint32.Parse(value) case .Ok(let parsed))) return false;
		revision = parsed;
		return true;
	}

	/// Resolves `.`, `..`, repeated and mixed separators; a Windows drive keeps its form.
	static void Normalize(String path)
	{
		List<StringView> parts = scope .();
		path.Replace('\\', '/');
		for (let part in path.Split('/'))
		{
			if (part.IsEmpty || part == ".") continue;
			if (part == "..")
			{
				if (parts.Count > 0) parts.PopBack();
				continue;
			}
			parts.Add(part);
		}
		let resolved = scope String();
		for (let part in parts)
		{
			// A Windows path starts with its drive (C:), not with a slash.
			if (!(@part.Index == 0 && part.EndsWith(':')))
				resolved.Append('/');
			resolved.Append(part);
		}
		if (resolved.IsEmpty) resolved.Append('/');
		path.Set(resolved);
	}
}
