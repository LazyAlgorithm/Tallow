using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11a: the 2D motion editor's commands as text, one a line, for headless use (`--motion2d-script <file>`). Names and
/// paths are quoted, paths are relative to the project, times are seconds, angles degrees, points rig units, and `#`
/// starts a comment line. The first failing command stops the script, and a script that ends with unsaved motion
/// changes or unkeyed pose changes fails. Commands are listed in docs/2d-suite/evidence/d11a/editor.md.
class Motion2DScript
{
	public Motion2DEditorSession session = new .() ~ delete _;

	static bool Malformed(String error)
	{
		error.Set("The command is malformed.");
		return false;
	}

	static bool ReadChannel(SpriteSheet.Line line, out Motion2DTrackKind kind)
	{
		let word = line.Word();
		kind = .Position;
		switch (word)
		{
		case "position": kind = .Position;
		case "rotation": kind = .Rotation;
		case "scale": kind = .Scale;
		case "weight": kind = .Weight;
		case "target": kind = .Target;
		case "slot": kind = .Attachment;
		case "order": kind = .Order;
		default: return false;
		}
		return true;
	}

	static StringView ChannelWord(Motion2DTrackKind kind)
	{
		switch (kind)
		{
		case .Position: return "position";
		case .Rotation: return "rotation";
		case .Scale: return "scale";
		case .Weight: return "weight";
		case .Target: return "target";
		case .Attachment: return "slot";
		case .Order: return "order";
		}
	}

	/// `<channel> ["<name>"]`: the draw order track has no name.
	static bool ReadTrack(SpriteSheet.Line line, out Motion2DTrackKind kind, out StringView name)
	{
		name = default;
		if (!ReadChannel(line, out kind))
			return false;
		if (kind != .Order)
			name = line.Quoted();
		return !line.bad;
	}

	static bool ReadLoop(StringView word, out Animation2DLoop mode)
	{
		mode = word == "once" ? .Once : (word == "pingpong" ? .PingPong : .Loop);
		return word == "once" || word == "loop" || word == "pingpong";
	}

	static void TrackRow(String row, Motion2DTrackKind kind, StringView name)
	{
		row.Append(ChannelWord(kind));
		if (kind != .Order)
			row.AppendF(" \"{}\"", name);
	}

	static void KeyRow(String row, Motion2DTrackKind kind, Motion2DKey key)
	{
		row.AppendF(" time {:0.####}", key.time);
		switch (kind)
		{
		case .Attachment: row.AppendF(" \"{}\"", key.attachment);
		case .Order:
			for (let move in key.moves)
				row.AppendF(" \"{}\" {}", move.slot, move.index);
		case .Rotation, .Weight: row.AppendF(" {:0.####}", key.value.x);
		default: row.AppendF(" {:0.####} {:0.####}", key.value.x, key.value.y);
		}
		if (key.curve == .Stepped)
			row.Append(" stepped");
		else if (key.curve == .Bezier)
			row.AppendF(" bezier {:0.####} {:0.####} {:0.####} {:0.####}", key.x1, key.y1, key.x2, key.y2);
	}

	/// The motion's tracks, keys (with `*` on selected ones) and events.
	void List(List<String> output)
	{
		let s = session;
		let motion = s.motion;
		output.Add(new $"motion \"{s.path}\" loop {motion.loop} length {motion.length:0.####} tracks {motion.tracks.Count} keys {Motion2DEditorSession.KeyCount(motion)} events {motion.events.Count}");
		for (let track in motion.tracks)
		{
			let head = new String("track ");
			TrackRow(head, track.kind, track.name);
			output.Add(head);
			for (let key in track.keys)
			{
				let row = new String("key");
				KeyRow(row, track.kind, key);
				if (s.IsSelected(track.kind, track.name, key.time))
					row.Append(" *");
				output.Add(row);
			}
		}
		for (int i < motion.events.Count)
		{
			let event = motion.events[i];
			output.Add(new $"event {i} time {event.time:0.####} \"{event.name}\" {event.value:0.####}");
		}
	}

	/// The pose at `time`: bones in rig units, then the slots in draw order.
	bool Pose(float time, bool changes, List<String> output, String error)
	{
		let s = session;
		let pose = scope Rig2DPose();
		if (!s.Evaluate(time, pose, changes))
		{
			error.Set("Open a 2D rig first.");
			return false;
		}
		let rig = s.Rig;
		for (int i < rig.bones.Count)
		{
			let local = pose.local[i];
			let world = pose.world[i];
			output.Add(new $"bone \"{rig.bones[i].name}\" local {local.x:0.###} {local.y:0.###} rotation {local.rotation:0.###} scale {local.scaleX:0.###} {local.scaleY:0.###} at {world.tx:0.###} {world.ty:0.###}");
		}
		let row = new String("order");
		for (let slot in pose.order)
		{
			let attachment = s.Attachment((int32)slot, time, changes);
			row.AppendF(" \"{}\"=\"{}\"", rig.slots[slot].name, attachment != null ? StringView(attachment.name) : "");
		}
		output.Add(row);
		return true;
	}

	void Show(List<String> output)
	{
		let s = session;
		output.Add(new $"playhead time {s.Time:0.####} mode {s.Mode} {(s.IsPlaying ? "playing" : (s.IsFinished ? "finished" : "stopped"))} pending {s.PendingCount} selected {s.selection.Count}{(s.IsDirty ? " unsaved" : "")}");
	}

	/// Runs one command. `output` receives what the printing commands report.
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
		case "rig":
			// rig "<file>" ["<skin>"]
			let file = line.Quoted();
			StringView skin = default;
			if (line.More) skin = line.Quoted();
			return line.Done ? s.OpenRig(file, skin, error) : Malformed(error);
		case "skin":
			let name = line.Quoted();
			return line.Done ? s.SetSkin(name, error) : Malformed(error);
		case "new":
			// new "<file>" [length] [once|loop|pingpong]
			let file = line.Quoted();
			let length = line.More ? line.Float() : 1;
			var mode = Animation2DLoop.Loop;
			if (line.More && !ReadLoop(line.Word(), out mode)) return Malformed(error);
			return line.Done ? s.New(file, length, mode, error) : Malformed(error);
		case "open":
			let file = line.Quoted();
			return line.Done ? s.Open(file, error) : Malformed(error);
		case "save", "close", "undo", "redo", "list", "show", "play", "pause", "rewind", "reset", "key", "select-all",
			"select-none", "delete", "copy", "cut", "copy-pose", "events", "ghosts":
			if (command == "reset" && line.More)
			{
				let bone = line.Quoted();
				return line.Done ? s.ResetBone(bone, error) : Malformed(error);
			}
			if (command == "key" && line.More)
			{
				// key <channel> ["<name>"]
				if (!ReadTrack(line, let kind, let name) || !line.Done) return Malformed(error);
				return s.KeyChannel(kind, name, error);
			}
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "save": return s.Save(error);
			case "close":
				if (s.IsDirty || s.PendingCount > 0) { error.Set("There are unsaved changes: save or reset them before 'close'."); return false; }
				s.Close();
			case "undo", "redo":
				if (command == "undo" ? s.Undo() : s.Redo()) return true;
				error.Set(s.status);
				return false;
			case "list": List(output);
			case "show": Show(output);
			case "play": return s.Play(error);
			case "pause": s.Pause();
			case "rewind": s.Rewind();
			case "reset": s.ResetPose();
			case "key": return s.KeyPose(error);
			case "select-all": s.SelectAll();
			case "select-none": s.ClearSelection();
			case "delete": return s.DeleteSelected(error);
			case "copy": return s.Copy(error);
			case "cut": return s.Cut(error);
			case "copy-pose": return s.CopyPose(error);
			case "events":
				for (let event in s.fired) output.Add(new $"fired {event}");
				ClearAndDeleteItems!(s.fired);
			default:
				let ghosts = scope List<Motion2DGhost>();
				s.Ghosts(ghosts);
				for (let ghost in ghosts)
					output.Add(new $"ghost {ghost.offset} time {ghost.time:0.####}");
			}
			return true;
		case "mode":
			let word = line.Word();
			if (!line.Done || (word != "pose" && word != "animate")) return Malformed(error);
			return s.SetMode(word == "pose" ? .Pose : .Animate, error);
		case "bone":
			// bone "<name>" position|rotation|scale <values>
			let name = line.Quoted();
			if (!ReadChannel(line, let kind) || kind > .Scale) return Malformed(error);
			let x = line.Float();
			let y = kind == .Rotation ? 0 : line.Float();
			return line.Done ? s.SetBone(name, kind, .(x, y), error) : Malformed(error);
		case "move-bone", "aim", "target":
			let name = line.Quoted();
			let x = line.Float(), y = line.Float();
			if (!line.Done) return Malformed(error);
			if (command == "move-bone") return s.MoveBone(name, .(x, y), error);
			if (command == "aim") return s.AimBone(name, .(x, y), error);
			return s.SetTarget(name, .(x, y), error);
		case "pick":
			// pick <x> <y> [radius]
			let x = line.Float(), y = line.Float();
			let radius = line.More ? line.Float() : 8;
			if (!line.Done || !(radius >= 0)) return Malformed(error);
			if (s.Rig == null) { error.Set("Open a 2D rig first."); return false; }
			let bone = s.PickBone(.(x, y), radius);
			output.Add(new $"pick \"{(bone < 0 ? StringView() : StringView(s.Rig.bones[bone].name))}\"");
			return true;
		case "weight":
			let name = line.Quoted();
			let weight = line.Float();
			return line.Done ? s.SetWeight(name, weight, error) : Malformed(error);
		case "slot":
			let slot = line.Quoted();
			let attachment = line.Quoted();
			return line.Done ? s.SetAttachment(slot, attachment, error) : Malformed(error);
		case "order":
			let slot = line.Quoted();
			let index = line.Int();
			return line.Done ? s.MoveSlot(slot, index, error) : Malformed(error);
		case "scrub", "advance", "speed", "length", "paste", "shift":
			let value = line.Float();
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "scrub": s.Scrub(value);
			case "advance": s.Advance(value);
			case "speed": s.previewSpeed = value;
			case "length": return s.SetLength(value, error);
			case "paste": return s.Paste(value, error);
			default: return s.ShiftSelected(value, error);
			}
			return true;
		case "loop", "preview-loop":
			let word = line.Word();
			if (command == "preview-loop" && word == "motion" && line.Done) { s.previewLoop = null; return true; }
			if (!ReadLoop(word, let mode) || !line.Done) return Malformed(error);
			if (command == "loop") return s.SetLoop(mode, error);
			s.previewLoop = mode;
			return true;
		case "select", "select-add":
			// select <time> <channel> ["<name>"]
			let time = line.Float();
			if (!ReadTrack(line, let kind, let name) || !line.Done) return Malformed(error);
			return s.SelectKey(kind, name, time, command == "select-add", error);
		case "select-range":
			let from = line.Float(), to = line.Float();
			if (!line.Done) return Malformed(error);
			s.SelectRange(from, to);
			return true;
		case "remove-track":
			if (!ReadTrack(line, let kind, let name) || !line.Done) return Malformed(error);
			return s.RemoveTrack(kind, name, error);
		case "curve":
			// curve linear|stepped|bezier [x1 y1 x2 y2]
			let word = line.Word();
			if (word == "bezier")
			{
				let x1 = line.Float(), y1 = line.Float(), x2 = line.Float(), y2 = line.Float();
				return line.Done ? s.SetCurve(.Bezier, x1, y1, x2, y2, error) : Malformed(error);
			}
			if (!line.Done || (word != "linear" && word != "stepped")) return Malformed(error);
			return s.SetCurve(word == "linear" ? .Linear : .Stepped, 0, 0, 0, 0, error);
		case "value":
			let x = line.Float();
			let y = line.More ? line.Float() : 0;
			return line.Done ? s.SetValue(.(x, y), error) : Malformed(error);
		case "sample":
			// sample <channel> "<name>" <from> <to> <count>: a curve's values
			if (!ReadTrack(line, let kind, let name)) return Malformed(error);
			let from = line.Float(), to = line.Float();
			let count = line.Int();
			if (!line.Done || count < 2 || count > 1000 || kind == .Attachment || kind == .Order) return Malformed(error);
			let track = s.motion.FindTrack(kind, name);
			if (track == null) { error.Set("The motion has no such track."); return false; }
			for (int32 i < count)
			{
				let time = from + (to - from) * i / (count - 1);
				let value = track.Sample(time);
				let row = new $"sample time {time:0.####} {value.x:0.####}";
				if (kind != .Rotation && kind != .Weight)
					row.AppendF(" {:0.####}", value.y);
				output.Add(row);
			}
			return true;
		case "paste-pose":
			// paste-pose ["<bone>"...]
			let bones = scope List<StringView>();
			while (line.More)
				bones.Add(line.Quoted());
			return line.Done ? s.PastePose(bones, error) : Malformed(error);
		case "event":
			// event <time> "<name>" [value]
			let time = line.Float();
			let name = line.Quoted();
			let value = line.More ? line.Float() : 0;
			return line.Done ? s.AddEvent(time, name, value, error) : Malformed(error);
		case "event-set":
			let index = line.Int();
			let time = line.Float();
			let name = line.Quoted();
			let value = line.Float();
			return line.Done ? s.SetEvent(index, time, name, value, error) : Malformed(error);
		case "event-remove":
			let index = line.Int();
			return line.Done ? s.RemoveEvent(index, error) : Malformed(error);
		case "onion":
			// onion <before> <after> [step]
			let before = line.Int(), after = line.Int();
			let step = line.More ? line.Float() : s.OnionStep;
			return line.Done ? s.SetOnion(before, after, step, error) : Malformed(error);
		case "pose":
			// pose [<time>]: at the playhead with the unkeyed changes, or the motion alone at a time
			let given = line.More;
			let time = given ? line.Float() : s.Time;
			return line.Done ? Pose(time, !given, output, error) : Malformed(error);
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
		if (session.IsDirty) { error.Set("The script ended with unsaved motion changes: add 'save'."); return false; }
		if (session.PendingCount > 0) { error.Set("The script ended with unkeyed pose changes: add 'key' or 'reset'."); return false; }
		return true;
	}

	/// `--motion2d-script <file>`: runs it in a new session. Returns the process exit code.
	public static int RunFile(StringView file)
	{
		let text = scope String();
		if (!(File.ReadAllText(file, text) case .Ok))
		{
			Console.Error.WriteLine(scope $"motion2d-script: could not read {file}.");
			return 1;
		}
		if (Assets.ProjectPath.IsEmpty)
		{
			Console.Error.WriteLine("motion2d-script: needs a loaded project: run with --game --project <folder> --headless.");
			return 1;
		}
		let script = scope Motion2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ok = script.Run(text, output, error);
		for (let row in output) Console.WriteLine(scope $"motion2d-script: {row}");
		if (!ok) Console.Error.WriteLine(scope $"motion2d-script: {file}: {error}");
		else Console.WriteLine("motion2d-script: done");
		return ok ? 0 : 1;
	}
}
