using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D10: the 2D Animation editor's commands as text, one a line, for headless use (`--animation2d-script <file>`). Names
/// and paths are quoted, paths are relative to the project, frames and events are numbered from 0, and `#` starts a
/// comment line. The first failing command stops the script, and a script that ends with unsaved changes fails.
/// Commands are listed in docs/2d-suite/evidence/d10/editor.md.
class Animation2DScript
{
	public Animation2DEditorSession session = new .() ~ delete _;
	/// The controller (or direct clip) preview of the `controller` commands.
	public Animator2DPreview preview = new .() ~ delete _;

	static bool Malformed(String error)
	{
		error.Set("The command is malformed.");
		return false;
	}

	/// An optional `at <position>` ending a command; -1 without one.
	static bool ReadAt(SpriteSheet.Line line, out int32 at)
	{
		at = -1;
		if (line.More)
		{
			if (line.Word() != "at") return false;
			at = line.Int();
			if (at < 0) return false;
		}
		return line.Done;
	}

	/// A frame number, or -1 for the word `all`.
	static int32 ReadFrame(SpriteSheet.Line line)
	{
		let word = line.Word();
		if (word == "all") return -1;
		if (int32.Parse(word) case .Ok(let value))
			if (value >= 0) return value;
		return -2;
	}

	/// A region by ID (a number) or by quoted name.
	static bool ReadRegion(SpriteSheet.Line line, out uint32 id, String name)
	{
		id = 0;
		let word = line.Word();
		if (word.Length >= 2 && word[0] == '"')
		{
			name.Set(word.Substring(1, word.Length - 2));
			return !name.IsEmpty;
		}
		if (uint32.Parse(word) case .Ok(out id))
			return id > 0;
		return false;
	}

	void Show(List<String> output)
	{
		let look = scope Animation2DLook();
		let frame = session.PreviewFrame;
		if (frame < 0) { output.Add(new String("preview empty")); return; }
		look.Resolve(session.clip.frames[frame]);
		let row = new $"preview time {session.PreviewTime:0.####} frame {frame} {(session.IsPlaying ? "playing" : (session.IsFinished ? "finished" : "stopped"))}";
		if (look.valid)
			row.AppendF(" picture \"{}\" rect {} {} {} {} pivot {} {}", look.picture, look.rect.x, look.rect.y, look.rect.width,
				look.rect.height, look.pivot.x, look.pivot.y);
		output.Add(row);
	}

	void ShowController(List<String> output)
	{
		output.Add(new $"controller state \"{preview.CurrentState}\" clip \"{preview.CurrentClip}\" frame {preview.CurrentFrame} time {preview.NormalizedTime:0.####}{(preview.IsInTransition ? " in transition" : "")}{(preview.IsFinished ? " finished" : "")}");
		let controller = preview.Controller;
		let weights = scope List<float>();
		preview.BlendWeights(weights);
		if (!weights.IsEmpty)
		{
			let blend = controller.states[preview.CurrentStateIndex].blend;
			for (int i < Math.Min(weights.Count, blend.motions.Count))
				output.Add(new $"blend \"{blend.motions[i].clip}\" {weights[i]:0.####}");
		}
		preview.DescribeTransitions(output);
	}

	/// Prints the events not printed yet.
	void ShowEvents(List<String> output)
	{
		for (let event in preview.events) output.Add(new $"event {event}");
		ClearAndDeleteItems!(preview.events);
	}

	/// Runs one command. `output` receives what `list`, `diagnose`, `show` and the preview commands print.
	public bool Execute(StringView text, List<String> output, String error)
	{
		error.Clear();
		let line = scope SpriteSheet.Line();
		if (!line.Split(text)) { error.Set("Unterminated quoted text."); return false; }
		if (line.tokens.IsEmpty || line.tokens[0].StartsWith('#')) return true;
		let command = line.Word();
		let s = session;
		switch (command)
		{
		case "new", "open":
			let file = line.Quoted();
			if (!line.Done) return Malformed(error);
			return command == "new" ? s.New(file, error) : s.Open(file, error);
		case "save", "close", "undo", "redo", "list", "diagnose", "show", "play", "rewind":
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "save": return s.Save(error);
			case "close":
				if (s.IsDirty) { error.Set("There are unsaved changes: add 'save' before 'close'."); return false; }
				s.Close();
				return true;
			case "undo", "redo":
				if (command == "undo" ? s.Undo() : s.Redo()) return true;
				error.Set(s.status);
				return false;
			case "show": Show(output); return true;
			case "play": s.Play(); return true;
			case "rewind": s.Rewind(); return true;
			case "diagnose": s.Diagnose(output); return true;
			default:
				if (!s.IsOpen) { error.Set("Open or create a 2D animation clip first."); return false; }
				output.Add(new $"clip \"{s.path}\" loop {s.clip.loop} frames {s.clip.frames.Count} length {s.PreviewLength:0.####}");
				for (int i < s.clip.frames.Count)
				{
					let frame = s.clip.frames[i];
					let row = new $"frame {i} ";
					if (frame.image.IsEmpty) row.AppendF("sheet \"{}\" {} \"{}\"", frame.sheet, frame.region, frame.regionName);
					else row.AppendF("image \"{}\"", frame.image);
					row.AppendF(" duration {}", frame.duration);
					if (frame.hasPivot) row.AppendF(" pivot {} {}", frame.pivot.x, frame.pivot.y);
					for (let event in frame.events) row.AppendF(" event \"{}\" {}", event.name, event.value);
					output.Add(row);
				}
				return true;
			}
		case "add-image":
			let picture = line.Quoted();
			if (!ReadAt(line, let at)) return Malformed(error);
			return s.AddImage(picture, at, error);
		case "add-region":
			let file = line.Quoted();
			let name = scope String();
			if (!ReadRegion(line, let id, name)) return Malformed(error);
			if (!ReadAt(line, let at)) return Malformed(error);
			return s.AddRegion(file, id, name, at, error);
		case "add-sheet":
			let file = line.Quoted();
			StringView animation = default;
			if (line.More) animation = line.Quoted();
			return line.Done ? s.AddSheet(file, animation, error) : Malformed(error);
		case "set-image":
			let index = line.Int();
			let picture = line.Quoted();
			return line.Done ? s.SetImage(index, picture, error) : Malformed(error);
		case "set-region":
			let index = line.Int();
			let file = line.Quoted();
			let name = scope String();
			if (!ReadRegion(line, let id, name) || !line.Done) return Malformed(error);
			return s.SetRegion(index, file, id, name, error);
		case "remove", "duplicate", "select":
			let index = line.Int();
			if (!line.Done) return Malformed(error);
			if (command == "remove") return s.RemoveFrame(index, error);
			if (command == "duplicate") return s.DuplicateFrame(index, error);
			if (index < 0 || index >= s.clip.frames.Count) { error.Set(scope $"The clip has no frame {index}."); return false; }
			s.Select(index);
			return true;
		case "move":
			let from = line.Int(), to = line.Int();
			return line.Done ? s.MoveFrame(from, to, error) : Malformed(error);
		case "duration":
			let index = ReadFrame(line);
			let seconds = line.Float();
			return line.Done && index >= -1 ? s.SetDuration(index, seconds, error) : Malformed(error);
		case "frame-rate", "default-duration", "speed", "scrub", "advance":
			let value = line.Float();
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "frame-rate": return s.SetFrameRate(value, error);
			case "default-duration":
				if (value < Animation2DClip.MinDuration || value > Animation2DClip.MaxDuration) return Malformed(error);
				s.frameSeconds = value;
			case "speed": s.previewSpeed = value;
			case "scrub": s.Scrub(value);
			default: s.Advance(value);
			}
			return true;
		case "step":
			let delta = line.Int();
			if (!line.Done) return Malformed(error);
			s.StepFrames(delta);
			return true;
		case "events":
			if (!line.Done) return Malformed(error);
			for (let event in s.fired) output.Add(new $"event {event}");
			ClearAndDeleteItems!(s.fired);
			return true;
		case "loop":
			let mode = line.Word();
			if (!line.Done || (mode != "once" && mode != "loop" && mode != "pingpong")) return Malformed(error);
			return s.SetLoop(mode == "once" ? .Once : (mode == "loop" ? .Loop : .PingPong), error);
		case "pivot", "pivot-at":
			let index = ReadFrame(line);
			if (index < -1) return Malformed(error);
			if (command == "pivot" && line.More && line.tokens.Back == "none")
			{
				line.Word();
				return line.Done ? s.ClearPivot(index, error) : Malformed(error);
			}
			let x = line.Float(), y = line.Float();
			if (!line.Done) return Malformed(error);
			return command == "pivot" ? s.SetPivot(index, .(x, y), error) : s.SetPivotAt(index, x, y, error);
		case "event":
			let index = line.Int();
			let name = line.Quoted();
			let value = line.More ? line.Float() : 0;
			return line.Done ? s.AddEvent(index, name, value, error) : Malformed(error);
		case "event-set":
			let index = line.Int(), event = line.Int();
			let name = line.Quoted();
			let value = line.Float();
			return line.Done ? s.SetEvent(index, event, name, value, error) : Malformed(error);
		case "event-remove":
			let index = line.Int(), event = line.Int();
			return line.Done ? s.RemoveEvent(index, event, error) : Malformed(error);
		case "controller":
			let controller = line.Quoted();
			let clips = line.Quoted();
			StringView first = default;
			if (line.More) first = line.Quoted();
			if (!line.Done) return Malformed(error);
			if (!preview.Start(clips, controller, first, error)) return false;
			ShowController(output);
			ShowEvents(output);
			return true;
		case "param", "state", "controller-speed", "controller-seek", "controller-update", "controller-show":
			if (!preview.IsRunning) { error.Set("Start a preview with 'controller' first."); return false; }
			switch (command)
			{
			case "param":
				let name = line.Quoted();
				let value = line.Float();
				if (!line.Done) return Malformed(error);
				if (!preview.SetFloat(name, value)) { error.Set(scope $"The controller has no parameter '{name}'."); return false; }
				return true;
			case "state":
				let name = line.Quoted();
				let fade = line.More ? line.Float() : 0;
				if (!line.Done) return Malformed(error);
				if (!preview.Play(name, fade)) { error.Set(scope $"There is no state or clip '{name}'."); return false; }
			case "controller-speed", "controller-seek":
				let value = line.Float();
				if (!line.Done) return Malformed(error);
				if (command == "controller-speed") preview.SetSpeed(value);
				else preview.Seek(value);
				return true;
			case "controller-update":
				// <seconds> [number of updates it is divided into]
				let seconds = line.Float();
				let count = line.More ? line.Int() : 1;
				if (!line.Done || count < 1 || count > 100000 || !(seconds >= 0)) return Malformed(error);
				for (int32 i < count)
					preview.Update(seconds / count);
			default:
				if (!line.Done) return Malformed(error);
			}
			ShowController(output);
			ShowEvents(output);
			return true;
		default:
			error.AppendF("Unknown command '{}'.", command);
			return false;
		}
	}

	/// Runs a whole script. Stops at the first failure, naming its line.
	public bool Run(StringView text, List<String> output, String error)
	{
		int number = 0;
		for (let raw in text.Split('\n'))
		{
			number++;
			let problem = scope String();
			if (!Execute(raw, output, problem))
			{
				error.Set(scope $"line {number}: {problem}");
				return false;
			}
		}
		if (session.IsDirty) { error.Set("The script ended with unsaved clip changes: add 'save'."); return false; }
		return true;
	}

	/// `--animation2d-script <file>`: runs it in a new session. Returns the process exit code.
	public static int RunFile(StringView file)
	{
		let text = scope String();
		if (!(File.ReadAllText(file, text) case .Ok))
		{
			Console.Error.WriteLine(scope $"animation2d-script: could not read {file}.");
			return 1;
		}
		if (Assets.ProjectPath.IsEmpty)
		{
			Console.Error.WriteLine("animation2d-script: needs a loaded project: run with --game --project <folder> --headless.");
			return 1;
		}
		let script = scope Animation2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ok = script.Run(text, output, error);
		for (let row in output) Console.WriteLine(scope $"animation2d-script: {row}");
		if (!ok) Console.Error.WriteLine(scope $"animation2d-script: {file}: {error}");
		else Console.WriteLine("animation2d-script: done");
		return ok ? 0 : 1;
	}
}
