using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.5: the Sprite Editor's commands as text, one a line, for headless use (`--sprite-script <file>`). Names and paths
/// are quoted; relative paths are taken from the script's folder; `#` starts a comment line. The first failing command
/// stops the script, and a script that ends with unsaved changes fails. Commands are listed in
/// docs/2d-suite/evidence/d9/sprite-editor.md.
extension SpriteEditorSession
{
	static void ScriptPath(StringView folder, StringView file, String outPath)
	{
		if (!folder.IsEmpty && !Path.IsPathRooted(file)) outPath.AppendF("{}/", folder);
		outPath.Append(file);
	}

	static bool Malformed(String error)
	{
		error.Set("The command is malformed.");
		return false;
	}

	/// Reads `slice` arguments over the sheet's settings.
	static bool ReadSlicing(SpriteSheet.Line line, SpriteSlicing s)
	{
		let mode = line.Word();
		switch (mode)
		{
		case "manual": s.mode = .Manual;
		case "auto": s.mode = .Auto;
		case "grid":
			s.mode = .Grid;
			let by = line.Word();
			if (by == "cell")
			{
				s.cellWidth = line.Int(); s.cellHeight = line.Int();
				s.columns = s.rows = 0;
			}
			else if (by == "count")
			{
				s.columns = line.Int(); s.rows = line.Int();
				s.cellWidth = s.cellHeight = 0;
			}
			else return false;
		default: return false;
		}
		while (line.More)
		{
			switch (line.Word())
			{
			case "alpha": s.alphaThreshold = line.Int();
			case "merge": s.mergeDistance = line.Int();
			case "min": s.minSize = line.Int();
			case "offset": s.offsetX = line.Int(); s.offsetY = line.Int();
			case "spacing": s.spacingX = line.Int(); s.spacingY = line.Int();
			case "empty":
				let empty = line.Word();
				if (empty != "keep" && empty != "skip") return false;
				s.skipEmpty = empty == "skip";
			default: return false;
			}
		}
		return line.Done;
	}

	/// Runs one command. `output` receives what `list` and `diagnose` print.
	public bool Execute(StringView text, StringView folder, List<String> output, String error)
	{
		error.Clear();
		let line = scope SpriteSheet.Line();
		if (!line.Split(text)) { error.Set("Unterminated quoted text."); return false; }
		if (line.tokens.IsEmpty || line.tokens[0].StartsWith('#')) return true;
		let command = line.Word();
		switch (command)
		{
		case "import", "open", "atlas":
			let file = line.Quoted();
			if (!line.Done) return Malformed(error);
			let full = ScriptPath(folder, file, .. scope .());
			if (command == "import") return Import(full, error);
			if (command == "open") return Open(full, error);
			if (!OpenAtlas(full, error)) return false;
			return !IsOpen || AddSheetToAtlas(error);
		case "save", "reimport", "undo", "redo", "pack", "list", "diagnose":
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "save": return Save(error);
			case "reimport": return Reimport(error);
			case "pack":
				if (!Pack(error)) return false;
				for (let message in atlasReport.messages) output.Add(new String(message));
				output.Add(new String(status));
				return true;
			case "undo", "redo":
				if (command == "undo" ? Undo() : Redo()) return true;
				error.Set(status);
				return false;
			case "list":
				if (!RequireOpen(error)) return false;
				for (let r in sheet.regions)
					output.Add(new $"region {r.id} \"{r.name}\" rect {r.rect.x} {r.rect.y} {r.rect.width} {r.rect.height} pivot {r.pivot.x} {r.pivot.y} border {r.border.left} {r.border.bottom} {r.border.right} {r.border.top}");
				for (let r in sheet.retired)
					output.Add(new $"removed {r.id} \"{r.name}\" redirect {r.redirect} suggestion {Suggestion(r.id)}");
				for (let clip in sheet.clips)
				{
					let row = new $"clip \"{clip.name}\" {clip.loop ? "loop" : "once"}";
					for (let frame in clip.frames) row.AppendF(" {}:{}", frame.region, frame.duration);
					output.Add(row);
				}
				return true;
			default:
				if (!RequireOpen(error)) return false;
				Diagnose(output);
				return true;
			}
		case "slice":
			if (!RequireOpen(error)) return false;
			let slicing = scope SpriteSlicing();
			slicing.CopyFrom(sheet.slicing);
			if (!ReadSlicing(line, slicing)) return Malformed(error);
			if (!Slice(slicing, error)) return false;
			for (let message in report.messages) output.Add(new String(message));
			output.Add(new String(status));
			return true;
		case "prefix":
			let prefix = line.Quoted();
			if (!line.Done || !(prefix.IsEmpty || SpriteSheet.IsValidName(prefix))) return Malformed(error);
			return Edit(error, scope [&] () => { sheet.slicing.prefix.Set(prefix); return true; });
		case "default-pivot":
			let pivot = Vector2(line.Float(), line.Float());
			if (!line.Done) return Malformed(error);
			return Edit(error, scope [&] () => { sheet.slicing.pivot = pivot; return true; });
		case "add":
			let name = line.Quoted();
			let rect = SpriteRect(line.Int(), line.Int(), line.Int(), line.Int());
			if (!line.Done) return Malformed(error);
			return AddRegion(rect, name, error);
		case "rect":
			let id = line.UInt();
			let rect = SpriteRect(line.Int(), line.Int(), line.Int(), line.Int());
			return line.Done ? SetRect(id, rect, error) : Malformed(error);
		case "rename":
			let id = line.UInt();
			let name = line.Quoted();
			return line.Done ? Rename(id, name, error) : Malformed(error);
		case "pivot":
			let id = line.UInt();
			let pivot = Vector2(line.Float(), line.Float());
			return line.Done ? SetPivot(id, pivot, error) : Malformed(error);
		case "border":
			let id = line.UInt();
			let border = SpriteBorder(line.Int(), line.Int(), line.Int(), line.Int());
			return line.Done ? SetBorder(id, border, error) : Malformed(error);
		case "remove", "restore":
			let id = line.UInt();
			if (!line.Done) return Malformed(error);
			return command == "remove" ? Remove(id, error) : RestoreRegion(id, error);
		case "remap":
			let removed = line.UInt(), replacement = line.UInt();
			return line.Done ? Remap(removed, replacement, error) : Malformed(error);
		case "ppu":
			let value = line.Float();
			return line.Done ? SetPixelsPerUnit(value, error) : Malformed(error);
		case "clip":
			let name = line.Quoted();
			let mode = line.Word();
			if (mode != "loop" && mode != "once") return Malformed(error);
			let frames = scope List<SpriteClipFrame>();
			while (line.More)
			{
				let frame = line.Word();
				let at = frame.IndexOf(':');
				if (at <= 0) return Malformed(error);
				uint32 region;
				float seconds;
				if (!(uint32.Parse(frame.Substring(0, at)) case .Ok(out region))) return Malformed(error);
				if (!(float.Parse(frame.Substring(at + 1)) case .Ok(out seconds))) return Malformed(error);
				frames.Add(.(region, seconds));
			}
			return line.Done ? SetClip(name, mode == "loop", frames, error) : Malformed(error);
		case "unclip":
			let name = line.Quoted();
			return line.Done ? RemoveClip(name, error) : Malformed(error);
		case "atlas-remove":
			let name = line.Quoted();
			return line.Done ? RemoveSheetFromAtlas(name, error) : Malformed(error);
		case "atlas-set":
			let settings = scope SpriteAtlasSettings();
			settings.CopyFrom(atlas.settings);
			while (line.More)
			{
				switch (line.Word())
				{
				case "size": settings.maxSize = line.Int();
				case "padding": settings.padding = line.Int();
				case "extrude": settings.extrude = line.Int();
				case "mips": settings.mipLevels = line.Int();
				case "rotation":
					let rotation = line.Word();
					if (rotation != "allow" && rotation != "never") return Malformed(error);
					settings.rotation = rotation == "allow" ? .Allow : .Never;
				case "trim":
					settings.trim = line.Flag();
					settings.alphaThreshold = line.Int();
				default: return Malformed(error);
				}
			}
			return line.Done ? SetAtlasSettings(settings, error) : Malformed(error);
		default:
			error.AppendF("Unknown command '{}'.", command);
			return false;
		}
	}

	/// Runs a whole script. Stops at the first failure, naming its line.
	public bool RunScript(StringView text, StringView folder, List<String> output, String error)
	{
		int number = 0;
		for (let raw in text.Split('\n'))
		{
			number++;
			let problem = scope String();
			if (!Execute(raw, folder, output, problem))
			{
				error.Set(scope $"line {number}: {problem}");
				return false;
			}
		}
		if (IsDirty) { error.Set("The script ended with unsaved sprite sheet changes: add 'save'."); return false; }
		if (IsAtlasDirty) { error.Set("The script ended with unsaved atlas changes: add 'pack'."); return false; }
		return true;
	}

	/// `--sprite-script <file>`: runs it in a new session. Returns the process exit code.
	public static int RunScriptFile(StringView file)
	{
		let text = scope String();
		if (!(File.ReadAllText(file, text) case .Ok))
		{
			Console.Error.WriteLine(scope $"sprite-script: could not read {file}.");
			return 1;
		}
		let folder = Path.GetDirectoryPath(file, .. scope .());
		let session = scope SpriteEditorSession();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ok = session.RunScript(text, folder, output, error);
		for (let row in output) Console.WriteLine(scope $"sprite-script: {row}");
		if (!ok) Console.Error.WriteLine(scope $"sprite-script: {file}: {error}");
		else Console.WriteLine("sprite-script: done");
		return ok ? 0 : 1;
	}
}
