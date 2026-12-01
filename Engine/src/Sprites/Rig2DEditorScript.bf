using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11a: the 2D rig editor's commands as text, one a line, for headless use (`--rig2d-script <file>`). Names and paths
/// are quoted, paths are relative to the project, angles are degrees, points rig units, and `#` starts a comment line.
/// Attachments and constraints are written as in a `.trig2d`. The first failing command stops the script, and a script
/// that ends with unsaved rig changes fails. Commands are listed in docs/2d-suite/evidence/d11a/rig-editor.md.
class Rig2DScript
{
	public Rig2DEditorSession session = new .() ~ delete _;

	static bool Malformed(String error)
	{
		error.Set("The command is malformed.");
		return false;
	}

	void Show(List<String> output)
	{
		let s = session;
		if (!s.IsOpen)
		{
			output.Add(new String("rig none"));
			return;
		}
		output.Add(new $"rig \"{s.path}\" skin \"{s.SkinName}\" follow {(s.meshesFollow ? "on" : "off")} ppu {s.doc.pixelsPerUnit:0.####} bones {s.doc.bones.Count} slots {s.doc.slots.Count} skins {s.doc.skins.Count} constraints {s.doc.constraints.Count} undo {s.UndoCount} redo {s.RedoCount}{(s.IsDirty ? " unsaved" : "")}");
	}

	/// The rig's source lines.
	bool List(List<String> output, String error)
	{
		if (!session.IsOpen) { error.Set("Open or create a 2D rig first."); return false; }
		let text = session.doc.ToText(.. scope .());
		for (let row in text.Split('\n'))
			if (!row.IsEmpty)
				output.Add(new String(row));
		return true;
	}

	/// The setup pose: bones in their parents' space, then their origins and tips in rig units.
	bool Pose(bool solve, List<String> output, String error)
	{
		let pose = scope Rig2DPose();
		if (!session.Evaluate(pose, solve)) { error.Set("Open or create a 2D rig first."); return false; }
		let rig = session.Rig;
		for (int i < rig.bones.Count)
		{
			let local = pose.local[i];
			let world = pose.world[i];
			let tip = world.Point(.(rig.bones[i].length, 0));
			output.Add(new $"bone \"{rig.bones[i].name}\" local {local.x:0.###} {local.y:0.###} rotation {local.rotation:0.###} scale {local.scaleX:0.###} {local.scaleY:0.###} at {world.tx:0.###} {world.ty:0.###} tip {tip.x:0.###} {tip.y:0.###}");
		}
		return true;
	}

	/// Where a slot's attachment puts its vertices in the solved setup pose, under the edited skin or the default one.
	bool Skinned(StringView slot, StringView name, List<String> output, String error)
	{
		let pose = scope Rig2DPose();
		if (!session.Evaluate(pose)) { error.Set("Open or create a 2D rig first."); return false; }
		let rig = session.Rig;
		let index = rig.FindSlot(slot);
		if (index < 0) { error.Set(scope $"The rig has no slot '{slot}'."); return false; }
		let attachment = session.Attachment(index, name);
		if (attachment == null) { error.Set("The slot shows no such attachment."); return false; }
		let positions = scope List<Vector2>();
		pose.Skin(attachment, positions);
		output.Add(new $"skinned \"{slot}\" \"{attachment.name}\" vertices {positions.Count} triangles {attachment.triangles.Count / 3}");
		for (int i < positions.Count)
			output.Add(new $"vertex {i} {positions[i].x:0.###} {positions[i].y:0.###} uv {attachment.vertices[i].uv.x:0.####} {attachment.vertices[i].uv.y:0.####}");
		return true;
	}

	/// `"<slot>" "<name>" "<picture>"`, which starts a region.
	static void ReadRegionHead(SpriteSheet.Line line, Rig2DDocAttachment into)
	{
		into.slot.Set(line.Quoted());
		into.name.Set(line.Quoted());
		into.picture.Set(line.Quoted());
	}

	bool Rename(SpriteSheet.Line line, String error)
	{
		let s = session;
		let kind = line.Word();
		if (kind == "attachment")
		{
			let slot = line.Quoted(), old = line.Quoted(), name = line.Quoted();
			return line.Done ? s.RenameAttachment(slot, old, name, error) : Malformed(error);
		}
		let from = line.Quoted(), to = line.Quoted();
		if (!line.Done) return Malformed(error);
		switch (kind)
		{
		case "bone": return s.RenameBone(from, to, error);
		case "slot": return s.RenameSlot(from, to, error);
		case "skin": return s.RenameSkin(from, to, error);
		case "constraint": return s.RenameConstraint(from, to, error);
		default: return Malformed(error);
		}
	}

	bool Remove(SpriteSheet.Line line, String error)
	{
		let s = session;
		let kind = line.Word();
		if (kind == "attachment")
		{
			let slot = line.Quoted(), name = line.Quoted();
			return line.Done ? s.RemoveAttachment(slot, name, error) : Malformed(error);
		}
		let name = line.Quoted();
		if (!line.Done) return Malformed(error);
		switch (kind)
		{
		case "bone": return s.RemoveBone(name, error);
		case "slot": return s.RemoveSlot(name, error);
		case "skin": return s.RemoveSkin(name, error);
		case "constraint": return s.RemoveConstraint(name, error);
		default: return Malformed(error);
		}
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
		case "new", "open":
			let file = line.Quoted();
			if (!line.Done) return Malformed(error);
			return command == "new" ? s.New(file, error) : s.Open(file, error);
		case "save", "close", "undo", "redo", "show", "list":
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "save": return s.Save(error);
			case "close":
				if (s.IsDirty) { error.Set("There are unsaved changes: save them before 'close'."); return false; }
				s.Close();
			case "undo", "redo":
				if (command == "undo" ? s.Undo() : s.Redo()) return true;
				error.Set(s.status);
				return false;
			case "show": Show(output);
			default: return List(output, error);
			}
			return true;
		case "skin":
			let name = line.Quoted();
			return line.Done ? s.SetSkin(name, error) : Malformed(error);
		case "follow":
			let word = line.Word();
			if (!line.Done || (word != "on" && word != "off")) return Malformed(error);
			s.meshesFollow = word == "on";
			return true;
		case "ppu":
			let value = line.Float();
			return line.Done ? s.SetPixelsPerUnit(value, error) : Malformed(error);
		case "add-bone":
			// add-bone "<name>" "<parent>" [x y [rotation [length]]]
			let name = line.Quoted(), parent = line.Quoted();
			Rig2DTransform setup = .();
			float length = 0;
			if (line.More)
			{
				setup.x = line.Float();
				setup.y = line.Float();
				if (line.More) setup.rotation = line.Float();
				if (line.More) length = line.Float();
			}
			return line.Done ? s.AddBone(name, parent, setup, length, error) : Malformed(error);
		case "draw-bone":
			let name = line.Quoted(), parent = line.Quoted();
			let x1 = line.Float(), y1 = line.Float(), x2 = line.Float(), y2 = line.Float();
			return line.Done ? s.DrawBone(name, parent, .(x1, y1), .(x2, y2), error) : Malformed(error);
		case "bone":
			// bone "<name>" position x y | rotation d | scale x y | length l
			let name = line.Quoted();
			let field = line.Word();
			let x = line.Float();
			let y = (field == "position" || field == "scale") ? line.Float() : 0;
			if (!line.Done) return Malformed(error);
			switch (field)
			{
			case "position": return s.SetBonePosition(name, .(x, y), error);
			case "rotation": return s.SetBoneRotation(name, x, error);
			case "scale": return s.SetBoneScale(name, .(x, y), error);
			case "length": return s.SetBoneLength(name, x, error);
			default: return Malformed(error);
			}
		case "move-bone", "aim", "tip":
			let name = line.Quoted();
			let x = line.Float(), y = line.Float();
			if (!line.Done) return Malformed(error);
			if (command == "move-bone") return s.MoveBone(name, .(x, y), error);
			if (command == "aim") return s.AimBone(name, .(x, y), error);
			return s.SetBoneTip(name, .(x, y), error);
		case "pick":
			// pick <x> <y> [radius]
			let x = line.Float(), y = line.Float();
			let radius = line.More ? line.Float() : 8;
			if (!line.Done || !(radius >= 0)) return Malformed(error);
			if (s.Rig == null) { error.Set("Open or create a 2D rig first."); return false; }
			let bone = s.PickBone(.(x, y), radius);
			output.Add(new $"pick \"{(bone < 0 ? StringView() : StringView(s.Rig.bones[bone].name))}\"");
			return true;
		case "parent":
			// parent "<name>" "<parent>" [world|local]
			let name = line.Quoted(), parent = line.Quoted();
			let how = line.More ? line.Word() : "world";
			if (!line.Done || (how != "world" && how != "local")) return Malformed(error);
			return s.SetParent(name, parent, how == "world", error);
		case "add-slot":
			// add-slot "<name>" "<bone>" ["<attachment>"]
			let name = line.Quoted(), bone = line.Quoted();
			StringView attachment = default;
			if (line.More) attachment = line.Quoted();
			return line.Done ? s.AddSlot(name, bone, attachment, error) : Malformed(error);
		case "slot":
			// slot "<name>" bone "<bone>" | attachment "<name>" | color r g b a
			let name = line.Quoted();
			let field = line.Word();
			if (field == "color")
			{
				let r = line.Float(), g = line.Float(), b = line.Float(), a = line.Float();
				return line.Done ? s.SetSlotColor(name, .(r, g, b, a), error) : Malformed(error);
			}
			let value = line.Quoted();
			if (!line.Done) return Malformed(error);
			if (field == "bone") return s.SetSlotBone(name, value, error);
			if (field == "attachment") return s.SetSlotAttachment(name, value, error);
			return Malformed(error);
		case "order":
			let name = line.Quoted();
			let index = line.Int();
			return line.Done ? s.MoveSlot(name, index, error) : Malformed(error);
		case "add-skin":
			// add-skin "<name>" ["<copy from>"]
			let name = line.Quoted();
			StringView source = default;
			if (line.More) source = line.Quoted();
			return line.Done ? s.AddSkin(name, source, error) : Malformed(error);
		case "region":
			let region = new Rig2DDocAttachment();
			ReadRegionHead(line, region);
			Rig2DDocument.ReadRegion(line, region);
			if (!line.Done) { delete region; return Malformed(error); }
			return s.PutAttachment(region, error);
		case "region-set":
			// region-set "<slot>" "<name>" at x y rotation | size w h | pivot x y | uv u0 v0 u1 v1
			let slot = line.Quoted(), name = line.Quoted();
			let field = line.Word();
			float[4] v = default;
			let count = field == "at" ? 3 : (field == "uv" ? 4 : 2);
			for (int i < count)
				v[i] = line.Float();
			if (!line.Done) return Malformed(error);
			switch (field)
			{
			case "at":
				Rig2DTransform at = .();
				at.x = v[0]; at.y = v[1]; at.rotation = v[2];
				return s.SetRegionPlace(slot, name, at, error);
			case "size": return s.SetRegionSize(slot, name, .(v[0], v[1]), error);
			case "pivot": return s.SetRegionPivot(slot, name, .(v[0], v[1]), error);
			case "uv": return s.SetRegionUv(slot, name, v[0], v[1], v[2], v[3], error);
			default: return Malformed(error);
			}
		case "picture":
			let slot = line.Quoted(), name = line.Quoted(), picture = line.Quoted();
			return line.Done ? s.SetPicture(slot, name, picture, error) : Malformed(error);
		case "grid":
			// grid "<slot>" "<name>" "<picture>" <columns> <rows> uv .. at .. size .. pivot ..
			let region = scope Rig2DDocAttachment();
			ReadRegionHead(line, region);
			let columns = line.Int(), rows = line.Int();
			Rig2DDocument.ReadRegion(line, region);
			return line.Done ? s.PutGrid(region, columns, rows, error) : Malformed(error);
		case "to-mesh":
			// to-mesh "<slot>" "<name>" [columns rows]
			let slot = line.Quoted(), name = line.Quoted();
			int32 columns = 1, rows = 1;
			if (line.More)
			{
				columns = line.Int();
				rows = line.Int();
			}
			return line.Done ? s.ToMesh(slot, name, columns, rows, error) : Malformed(error);
		case "add-vertex":
			// add-vertex "<slot>" "<name>" x y u v ["<bone>" weight]...
			let slot = line.Quoted(), name = line.Quoted();
			let x = line.Float(), y = line.Float(), u = line.Float(), v = line.Float();
			let weights = scope List<Rig2DDocWeight>();
			defer { ClearAndDeleteItems!(weights); }
			Rig2DDocument.ReadWeights(line, weights);
			return line.Done ? s.AddVertex(slot, name, .(x, y), .(u, v), weights, error) : Malformed(error);
		case "vertex":
			// vertex "<slot>" "<name>" <index> position x y | uv u v
			let slot = line.Quoted(), name = line.Quoted();
			let index = line.Int();
			let field = line.Word();
			let x = line.Float(), y = line.Float();
			if (!line.Done) return Malformed(error);
			if (field == "position") return s.MoveVertex(slot, name, index, .(x, y), error);
			if (field == "uv") return s.SetVertexUv(slot, name, index, .(x, y), error);
			return Malformed(error);
		case "remove-vertex":
			let slot = line.Quoted(), name = line.Quoted();
			let index = line.Int();
			return line.Done ? s.RemoveVertex(slot, name, index, error) : Malformed(error);
		case "add-tri", "remove-tri":
			let slot = line.Quoted(), name = line.Quoted();
			let a = line.Int(), b = line.Int(), c = line.Int();
			if (!line.Done) return Malformed(error);
			return command == "add-tri" ? s.AddTriangle(slot, name, a, b, c, error) : s.RemoveTriangle(slot, name, a, b, c, error);
		case "weights":
			// weights "<slot>" "<name>" <index|all> ["<bone>" weight]...
			let slot = line.Quoted(), name = line.Quoted();
			let which = line.Word();
			int index = -1;
			if (which != "all")
			{
				if (!(int32.Parse(which) case .Ok(let value)) || value < 0) return Malformed(error);
				index = value;
			}
			let weights = scope List<Rig2DDocWeight>();
			defer { ClearAndDeleteItems!(weights); }
			Rig2DDocument.ReadWeights(line, weights);
			return line.Done ? s.SetWeights(slot, name, index, weights, error) : Malformed(error);
		case "weight":
			// weight "<slot>" "<name>" <index> "<bone>" <share>
			let slot = line.Quoted(), name = line.Quoted();
			let index = line.Int();
			let bone = line.Quoted();
			let share = line.Float();
			return line.Done ? s.SetWeight(slot, name, index, bone, share, error) : Malformed(error);
		case "auto-weights":
			// auto-weights "<slot>" "<name>" "<bone>"...
			let slot = line.Quoted(), name = line.Quoted();
			let bones = scope List<StringView>();
			while (line.More)
				bones.Add(line.Quoted());
			return line.Done ? s.AutoWeights(slot, name, bones, error) : Malformed(error);
		case "pick-vertex":
			// pick-vertex "<slot>" "<name>" <x> <y> [radius]
			let slot = line.Quoted(), name = line.Quoted();
			let x = line.Float(), y = line.Float();
			let radius = line.More ? line.Float() : 8;
			if (!line.Done || !(radius >= 0)) return Malformed(error);
			if (s.Rig == null) { error.Set("Open or create a 2D rig first."); return false; }
			output.Add(new $"pick-vertex {s.PickVertex(slot, name, .(x, y), radius)}");
			return true;
		case "ik", "transform", "limit":
			let constraint = new Rig2DDocConstraint();
			Rig2DDocument.ReadConstraint(command, line, constraint);
			if (!line.Done) { delete constraint; return Malformed(error); }
			return s.PutConstraint(constraint, error);
		case "constraint-order":
			let name = line.Quoted();
			let index = line.Int();
			return line.Done ? s.MoveConstraint(name, index, error) : Malformed(error);
		case "rename":
			// rename bone|slot|skin|constraint "<old>" "<new>"; rename attachment "<slot>" "<old>" "<new>"
			return Rename(line, error);
		case "remove":
			// remove bone|slot|skin|constraint "<name>"; remove attachment "<slot>" "<name>"
			return Remove(line, error);
		case "pose":
			// pose [solved|setup]
			let word = line.More ? line.Word() : "solved";
			if (!line.Done || (word != "solved" && word != "setup")) return Malformed(error);
			return Pose(word == "solved", output, error);
		case "skinned":
			// skinned "<slot>" ["<attachment>"]
			let slot = line.Quoted();
			StringView name = default;
			if (line.More) name = line.Quoted();
			return line.Done ? Skinned(slot, name, output, error) : Malformed(error);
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
		if (session.IsDirty) { error.Set("The script ended with unsaved rig changes: add 'save'."); return false; }
		return true;
	}

	/// `--rig2d-script <file>`: runs it in a new session. Returns the process exit code.
	public static int RunFile(StringView file)
	{
		let text = scope String();
		if (!(File.ReadAllText(file, text) case .Ok))
		{
			Console.Error.WriteLine(scope $"rig2d-script: could not read {file}.");
			return 1;
		}
		if (Assets.ProjectPath.IsEmpty)
		{
			Console.Error.WriteLine("rig2d-script: needs a loaded project: run with --game --project <folder> --headless.");
			return 1;
		}
		let script = scope Rig2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ok = script.Run(text, output, error);
		for (let row in output) Console.WriteLine(scope $"rig2d-script: {row}");
		if (!ok) Console.Error.WriteLine(scope $"rig2d-script: {file}: {error}");
		else Console.WriteLine("rig2d-script: done");
		return ok ? 0 : 1;
	}
}
