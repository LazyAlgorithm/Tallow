using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// `--rig2d-editor-test`: D11a's headless check of the 2D rig editor: files, source round trips, bones and the meshes
/// that follow them, slots, skins, regions, meshes and weights, constraints, undo and scripts. Uses a temporary project
/// folder and no window.
static class Rig2DEditorTest
{
	static int sChecks, sFailed;

	static void Check(bool condition, StringView what)
	{
		sChecks++;
		if (!condition)
		{
			sFailed++;
			Console.WriteLine(scope $"D11a rig editor FAIL: {what}");
		}
	}

	static void Succeeds(bool ok, String error, StringView what) => Check(ok, scope $"{what}: {error}");

	static String Text(Rig2DEditorSession s, String outText)
	{
		s.doc.ToText(outText);
		return outText;
	}

	/// The one-step jobs: a dropped picture, an IK chain, painting and vertices moved together.
	static void Jobs()
	{
		let s = scope Rig2DEditorSession();
		let error = scope String();
		let name = scope String();
		Succeeds(s.New("Assets/jobs.trig2d", error), error, "new jobs rig");
		s.AddBone("upper", "root", .() { x = 10, y = 20, rotation = 90 }, 50, error);
		s.AddBone("lower", "upper", .() { x = 50, rotation = -40 }, 40, error);

		var steps = s.UndoCount;
		Succeeds(s.AddPicture("Assets/hand.png", "upper", .(30, 45), .(20, 10), name, error), error, "drop a picture");
		let corners = scope List<Vector2>();
		Check(name == "hand" && s.UndoCount == steps + 1 && Skinned(s, "hand", "hand", corners), "one step, named by its file");
		Check(Near(corners[0], 20, 40) && Near(corners[2], 40, 50), "upright on a turned bone, where it was dropped");
		Succeeds(s.AddPicture("Assets/hand.png", "root", .(30, 45), .(4, 4), name, error), error, "again");
		Check(name == "hand2" && s.PickSlot(.(30, 45)) == 1 && s.PickSlot(.(38, 45)) == 0 && s.PickSlot(.(0, 0)) == -1, "the front slot is picked");
		Check(!s.AddPicture("Assets/hand.png", "none", .(0, 0), .(4, 4), name, error), "an unknown bone is refused");

		for (int turn < 2)
		{
			if (turn == 1) { s.Undo(); s.SetBoneRotation("lower", 40, error); }
			let before = World(s, "lower");
			steps = s.UndoCount;
			Succeeds(s.AddIK("lower", name, error), error, "add IK");
			let pose = scope Rig2DPose();
			s.Evaluate(pose, true);
			let after = pose.world[s.Rig.FindBone("lower")];
			Check(s.UndoCount == steps + 1 && s.doc.FindBone(name).parent == "root" && s.doc.FindConstraint(name).bone == "upper" &&
				Math.Abs(after.a - before.a) < 0.01f && Math.Abs(after.b - before.b) < 0.01f && Math.Abs(after.ty - before.ty) < 0.05f,
				"the chain stays as it was, bent either way");
		}
		Check(!s.AddIK("lower", name, error) && !s.AddIK("root", name, error), "a chain once, and only with a length");

		Succeeds(s.ToMesh("hand", "hand", 2, 1, error), error, "mesh");
		Rig2DDocAttachment mesh() => Att(s, "default", "hand", "hand");
		let amounts = scope List<float>() { 1, 0.5f, 0, 0, 0, 0 };
		Succeeds(s.PaintWeights("hand", "hand", "lower", amounts, .Add, error), error, "paint");
		Check(Weighted(mesh().vertices[0], "lower=1") && mesh().vertices[1].weights.Count == 2 && Near(mesh().vertices[1].weights[0].weight, 0.5f) &&
			mesh().vertices[2].weights.IsEmpty, "painted by amount from the slot's bone");
		steps = s.UndoCount;
		s.BeginGesture();
		amounts[1] = 0.5f; amounts[0] = 0.5f;
		s.PaintWeights("hand", "hand", "lower", amounts, .Subtract, error);
		amounts[1] = 1;
		Succeeds(s.PaintWeights("hand", "hand", "lower", amounts, .Subtract, error), error, "brush off");
		s.EndGesture();
		Check(s.UndoCount == steps + 1 && Weighted(mesh().vertices[0], "lower=1") && Weighted(mesh().vertices[1], "upper=1"),
			"a stroke is one step; a vertex of one bone keeps it");
		Succeeds(s.PaintWeights("hand", "hand", "lower", scope .() { 0, 1, 0, 0, 0, 0 }, .Smooth, error), error, "smooth");
		Check(mesh().vertices[1].weights.Count == 2 && mesh().vertices[1].weights[0].bone == "upper", "smoothing brings the neighbours in");
		Check(!s.PaintWeights("hand", "hand", "lower", scope .() { 1 }, .Add, error), "amounts must match");
		let was = mesh().vertices[5].position;
		Succeeds(s.MoveVertices("hand", "hand", scope .() { 4, 5 }, .(1, 2), error), error, "move two vertices");
		Check(Near(mesh().vertices[5].position, was.x + 1, was.y + 2), "both moved");
		Succeeds(s.RemoveVertices("hand", "hand", scope .() { 0, 3 }, error), error, "remove two vertices");
		Check(mesh().vertices.Count == 4 && mesh().triangles.Count == 6 && !s.RemoveVertices("hand", "hand", scope .() { 0, 1 }, error) &&
			mesh().vertices.Count == 4, "their triangles went; the last ones stay");
	}

	/// A command that must fail, say why, and change nothing.
	static void Refuses(Rig2DEditorSession s, bool ok, String error, StringView what, StringView before)
	{
		Check(!ok && !error.IsEmpty, scope $"refused: {what}");
		Check(Text(s, scope .()) == before, scope $"unchanged after: {what}");
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 0.001f;
	static bool Near(Vector2 a, float x, float y) => Near(a.x, x) && Near(a.y, y);

	static Rig2DDocAttachment Att(Rig2DEditorSession s, StringView skin, StringView slot, StringView name) => s.doc.FindSkin(skin)?.Find(slot, name);
	static Rig2DDocVertex Vert(Rig2DEditorSession s, int index) => Att(s, "default", "arm", "arm").vertices[index];
	static Rig2DDocBone Bone(Rig2DEditorSession s, StringView name) => s.doc.FindBone(name);

	/// A vertex's weights as `bone=share` words.
	static bool Weighted(Rig2DDocVertex vertex, StringView expected)
	{
		let row = scope String();
		for (let weight in vertex.weights)
		{
			if (!row.IsEmpty) row.Append(' ');
			row.AppendF("{}={:0.####}", weight.bone, weight.weight);
		}
		return row == expected;
	}

	static Affine2 World(Rig2DEditorSession s, StringView bone)
	{
		let pose = scope Rig2DPose();
		s.Evaluate(pose, false);
		return pose.world[s.Rig.FindBone(bone)];
	}

	static bool SameWorld(Affine2 a, Affine2 b) =>
		Near(a.a, b.a) && Near(a.b, b.b) && Near(a.c, b.c) && Near(a.d, b.d) && Near(a.tx, b.tx) && Near(a.ty, b.ty);

	/// The posed positions of a slot's attachment in the setup pose, solved or not.
	static bool Skinned(Rig2DEditorSession s, StringView slot, StringView name, List<Vector2> positions, bool solve = false)
	{
		positions.Clear();
		let pose = scope Rig2DPose();
		if (!s.Evaluate(pose, solve))
			return false;
		let attachment = s.Attachment(s.Rig.FindSlot(slot), name);
		if (attachment == null)
			return false;
		pose.Skin(attachment, positions);
		return true;
	}

	/// The setup pose puts every vertex of the arm mesh where its source says.
	static bool Bound(Rig2DEditorSession s)
	{
		let positions = scope List<Vector2>();
		if (!Skinned(s, "arm", "arm", positions))
			return false;
		let mesh = Att(s, "default", "arm", "arm");
		if (positions.Count != mesh.vertices.Count)
			return false;
		for (int i < positions.Count)
			if (!Near(positions[i], mesh.vertices[i].position.x, mesh.vertices[i].position.y))
				return false;
		return true;
	}

	/// Everything a cooked rig holds, apart from the checksum of its source.
	static bool Cooked(StringView text, List<uint8> data)
	{
		let rig = scope Rig2D();
		if (!rig.Compile(text, scope .()))
			return false;
		rig.sourceCrc = 0;
		rig.Serialize(data);
		return true;
	}

	const String Rich =
		"""
		trig2d 1 0
		ppu 32.5
		bone "root" "" 0.1 -0.2 0 1 1 0
		bone "upper" "root" 0 120 33.333332 1 1 100.125
		bone "lower" "upper" 100 0 -12.5 -1 1.25 100
		bone "reach" "root" 100.00001 220 0 1 1 0
		bone "eye" "root" 1234567.9 0.000012345 0 1 1 0
		slot "back" "root" "plate"
		slot "arm" "upper" "arm" color 0.25 0.5 0.75 0.8
		slot "spare" "lower" ""
		skin "default"
		region "back" "plate" "Assets/plate.png" uv 0 0.125 0.5 1 at 3 4 15 size 40 20 pivot 0.25 0.75
		mesh "arm" "arm" ""
		v 0 105 0 1 "upper" 3
		v 100 105 0.5 1 "upper" 1 "lower" 2
		v 100 135 0.5 0
		tri 0 1 2
		skin "wide"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 44 22 pivot 0.5 0.5
		ik "reach arm" target "reach" mix 0.75 bend -1 bones "upper" "lower"
		transform "look" bone "eye" target "reach" mix 0.5 0.25 0 offset 10 1 -1
		limit "elbow" bone "lower" range -90 45
		""";

	const String RigFile = "Assets/hero.trig2d";

	static void RoundTrip()
	{
		let document = scope Rig2DDocument();
		let first = scope String(), second = scope String(), error = scope String();
		let rig = scope Rig2D();
		Succeeds(rig.Compile(Rich, error), error, "the sample compiles");
		document.Read(Rich);
		document.ToText(first);
		let original = scope List<uint8>(), written = scope List<uint8>();
		Check(Cooked(Rich, original) && Cooked(first, written) && original.Count == written.Count, "written text compiles");
		bool same = original.Count == written.Count;
		for (int i < Math.Min(original.Count, written.Count))
			same &= original[i] == written[i];
		Check(same, "writing keeps every cooked byte");
		document.Read(first);
		document.ToText(second);
		Check(first == second, "writing is stable");
		Check(first.Contains("region \"back\" \"plate\" \"Assets/plate.png\"") && first.Contains("v 100 105 0.5 1 \"upper\" 1 \"lower\" 2\n") &&
			first.Contains("slot \"back\" \"root\" \"plate\"\n"), "regions, written weights and plain slots are kept");
		document.Read(scope $"\u{FEFF}{Rich}");
		document.ToText(second..Clear());
		Check(first == second, "a byte order mark is skipped");
	}

	static void Files(Rig2DEditorSession s)
	{
		let error = scope String();
		Check(!s.Save(error) && !s.AddBone("a", "", .(), 0, error) && !s.Undo() && !s.SetSkin("", error), "commands need an open rig");
		Check(!s.Open("Assets/none.trig2d", error) && !s.IsOpen && s.Rig == null, "a missing rig is refused");
		Check(!s.New("../out.trig2d", error) && !s.New("/elsewhere/out.trig2d", error) && !s.New("Assets/out.tmotion2d", error), "a rig is a .trig2d inside the project");
		Succeeds(s.New("Assets/first.trig2d", error), error, "new rig");
		Check(s.IsDirty && s.UndoCount == 0 && s.doc.bones.Count == 1 && s.doc.bones[0].name == "root" && s.doc.skins.Count == 1 && s.Rig != null,
			"a new rig has a root and the default skin, unsaved");
		Check(!File.Exists(Assets.ResolvePath("Assets/first.trig2d", .. scope .())), "nothing is written before save");
		Check(!s.New("Assets/second.trig2d", error) && !s.Open("Assets/first.trig2d", error) && s.path == "Assets/first.trig2d", "unsaved changes guard new and open");
		Succeeds(s.Save(error), error, "save");
		Check(!s.IsDirty && !s.New("Assets/first.trig2d", error), "new refuses an existing file");
		let written = scope String();
		File.ReadAllText(Assets.ResolvePath("Assets/first.trig2d", .. scope .()), written).IgnoreError();
		Check(written == "trig2d 1 0\nppu 100\nbone \"root\" \"\" 0 0 0 1 1 0\nskin \"default\"\n", "the new rig's source");
		Succeeds(s.SetPixelsPerUnit(50, error), error, "pixels per unit");
		Check(s.IsDirty && s.Rig.pixelsPerUnit == 50, "the compiled rig follows");
		Check(!s.SetPixelsPerUnit(0, error) && !s.SetPixelsPerUnit(float.NaN, error), "pixels per unit is positive");
		Check(s.Undo() && !s.IsDirty && s.Rig.pixelsPerUnit == 100, "undo returns to the saved rig");
		s.Close();
		Check(!s.IsOpen && s.Rig == null && !s.IsDirty && s.UndoCount == 0 && s.doc.bones.IsEmpty, "close");
		Succeeds(s.Open("Assets/first.trig2d", error), error, "open");
		File.WriteAllText(Assets.ResolvePath("Assets/bad.trig2d", .. scope .()), "trig2d 1 0\nppu 100\nbone \"a\" \"b\" 0 0 0 1 1 0\nskin \"default\"\n").IgnoreError();
		Check(!s.Open("Assets/bad.trig2d", error) && s.path == "Assets/first.trig2d" && error.Contains("3"), "a broken rig leaves the open one and names its line");
		Succeeds(s.Open(Assets.ResolvePath("Assets/first.trig2d", .. scope .()), error), error, "open by full path");
		Check(s.path == "Assets/first.trig2d", "the path is kept relative");
		s.Close();
	}

	/// Builds the hero rig the later checks change: torso, a two-bone arm, an IK target and an arm mesh.
	static void Building(Rig2DEditorSession s)
	{
		let error = scope String();
		Succeeds(s.New(RigFile, error), error, "new hero");
		Rig2DTransform up = .();
		up.rotation = 90;
		Succeeds(s.AddBone("torso", "root", up, 150, error), error, "add a bone");
		Succeeds(s.DrawBone("upper", "root", .(0, 120), .(100, 120), error), error, "draw a bone");
		Succeeds(s.DrawBone("lower", "upper", .(100, 120), .(200, 120), error), error, "draw its child");
		Rig2DTransform reach = .();
		reach.x = 150; reach.y = 170;
		Succeeds(s.AddBone("reach", "root", reach, 0, error), error, "add a target");
		let lower = Bone(s, "lower");
		Check(Near(lower.setup.x, 100) && Near(lower.setup.y, 0) && Near(lower.setup.rotation, 0) && Near(lower.length, 100), "a drawn bone is local to its parent");
		Succeeds(s.DrawBone("down", "torso", .(0, 150), .(0, 100), error), error, "draw under a turned bone");
		Check(Near(Bone(s, "down").setup.x, 150) && Near(Math.Abs(Bone(s, "down").setup.rotation), 180) && Near(Bone(s, "down").length, 50), "its place and turn are the parent's");
		Succeeds(s.RemoveBone("down", error), error, "remove a bare bone");

		Check(!s.AddSlot("arm", "upper", "arm", error) && s.doc.slots.IsEmpty, "a slot cannot show an attachment no skin has");
		Succeeds(s.AddSlot("torso", "torso", "", error), error, "add a slot");
		Succeeds(s.AddSlot("arm", "upper", "", error), error, "add another");

		let body = new Rig2DDocAttachment();
		body.slot.Set("torso");
		body.name.Set("body");
		body.at = .();
		body.at.x = 75;
		body.size = .(150, 60);
		Succeeds(s.PutAttachment(body, error), error, "add a region");
		Succeeds(s.SetSlotAttachment("torso", "body", error), error, "show it");

		let arm = scope Rig2DDocAttachment();
		arm.slot.Set("arm");
		arm.name.Set("arm");
		arm.at = .();
		arm.at.x = 100;
		arm.size = .(200, 30);
		Succeeds(s.PutGrid(arm, 2, 1, error), error, "add a grid mesh");
		Succeeds(s.SetSlotAttachment("arm", "arm", error), error, "show the mesh");
		let mesh = Att(s, "default", "arm", "arm");
		Check(mesh.isMesh && mesh.vertices.Count == 6 && mesh.triangles.Count == 12, "the grid's size");
		Check(Near(Vert(s, 0).position, 0, 105) && Near(Vert(s, 0).uv, 0, 1) && Near(Vert(s, 2).position, 200, 105) &&
			Near(Vert(s, 4).position, 100, 135) && Near(Vert(s, 4).uv, 0.5f, 0), "grid vertices are in rig space, v from the top");
		int32[12] cells = .(0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4);
		bool tris = true;
		for (int i < 12)
			tris &= mesh.triangles[i] == cells[i];
		Check(tris && Bound(s), "grid triangles, bound to the slot's bone");

		let weights = scope List<Rig2DDocWeight>();
		defer { ClearAndDeleteItems!(weights); }
		weights.Add(new .("upper", 1));
		Succeeds(s.SetWeights("arm", "arm", -1, weights, error), error, "weight every vertex");
		weights.Add(new .("lower", 1));
		Succeeds(s.SetWeights("arm", "arm", 1, weights, error), error, "weight the middle");
		Succeeds(s.SetWeights("arm", "arm", 4, weights, error), error, "and its pair");
		delete weights.PopFront();
		Succeeds(s.SetWeights("arm", "arm", 2, weights, error), error, "weight the end");
		Succeeds(s.SetWeights("arm", "arm", 5, weights, error), error, "and its pair");
		Check(Weighted(Vert(s, 0), "upper=1") && Weighted(Vert(s, 1), "upper=0.5 lower=0.5") && Weighted(Vert(s, 5), "lower=1") && Bound(s),
			"weights are normalized and keep the setup shape");

		let ik = new Rig2DDocConstraint();
		ik.kind = .IK;
		ik.name.Set("arm");
		ik.target.Set("reach");
		ik.bone.Set("upper");
		ik.child.Set("lower");
		Succeeds(s.PutConstraint(ik, error), error, "add IK");
		let pose = scope Rig2DPose();
		s.Evaluate(pose);
		let tip = pose.world[s.Rig.FindBone("lower")].Point(.(100, 0));
		Check(Near(tip, 150, 170), "the solved pose reaches the target");
		Check(Near(World(s, "lower").tx, 100), "the setup pose is unsolved");
		Succeeds(s.Save(error), error, "save hero");
		Check(!s.IsDirty, "hero saved");
	}

	static void Bones(Rig2DEditorSession s)
	{
		let error = scope String();
		let start = s.doc.ToText(.. scope .());
		let steps = s.UndoCount;

		// A turned bone carries what is weighted to it.
		Succeeds(s.SetBoneRotation("upper", 90, error), error, "turn the upper arm");
		Check(s.UndoCount == steps + 1, "one step");
		Check(Near(Vert(s, 0).position, 15, 120) && Near(Vert(s, 1).position, 15, 220) && Near(Vert(s, 2).position, 15, 320), "vertices follow their bones");
		Check(Near(Att(s, "default", "torso", "body").at.x, 75) && Bound(s), "regions keep their local place; the mesh is bound anew");
		Check(s.Undo() && Text(s, scope .()) == start && !s.IsDirty, "undo restores bones and vertices");
		Check(s.Redo() && Near(Vert(s, 2).position, 15, 320), "redo");
		s.Undo();

		s.meshesFollow = false;
		Succeeds(s.SetBoneRotation("upper", 90, error), error, "turn without the mesh");
		Check(Near(Vert(s, 2).position, 200, 105) && Bound(s), "vertices stay and are bound anew");
		s.Undo();
		s.meshesFollow = true;

		Succeeds(s.SetBonePosition("root", .(10, 20), error), error, "move the root");
		Check(Near(Vert(s, 0).position, 10, 125) && Near(Vert(s, 2).position, 210, 125), "the whole rig moves");
		s.Undo();
		Succeeds(s.SetBoneScale("lower", .(2, 1), error), error, "scale a bone");
		Check(Near(Vert(s, 2).position, 300, 105) && Near(Vert(s, 1).position, 100, 105), "scaling follows");
		s.Undo();
		Succeeds(s.SetBoneLength("upper", 70, error), error, "set a length");
		Check(Near(Vert(s, 1).position, 100, 105) && Bone(s, "upper").length == 70, "a length moves nothing");
		s.Undo();

		// Weightless vertices follow the slot's bone.
		let none = scope List<Rig2DDocWeight>();
		s.SetWeights("arm", "arm", 3, none, error);
		Succeeds(s.SetBoneRotation("upper", 90, error), error, "turn with a weightless vertex");
		Check(Vert(s, 3).weights.IsEmpty && Near(Vert(s, 3).position, -15, 120) && Bound(s), "it follows its slot's bone");
		s.Undo();
		s.Undo();

		Succeeds(s.MoveBone("lower", .(60, 130), error), error, "drag a bone");
		Check(Near(Bone(s, "lower").setup.x, 60) && Near(Bone(s, "lower").setup.y, 10) && Near(World(s, "lower").ty, 130), "dragged in parent space");
		s.Undo();
		Succeeds(s.AimBone("lower", .(100, 220), error), error, "aim a bone");
		Check(Near(Bone(s, "lower").setup.rotation, 90) && Bone(s, "lower").length == 100, "aiming turns it");
		Succeeds(s.AimBone("lower", .(0, 119), error), error, "aim past half a turn");
		Check(Bone(s, "lower").setup.rotation > 180, "by the nearest turn");
		Succeeds(s.SetBoneTip("lower", .(100, 170), error), error, "drag a tip");
		Check(Near(Bone(s, "lower").setup.rotation, 90) && Near(Bone(s, "lower").length, 50), "turn and length");
		s.Undo(); s.Undo(); s.Undo();
		Check(Text(s, scope .()) == start, "bone edits undone");

		Check(s.PickBone(.(50, 121), 8) == s.Rig.FindBone("upper") && s.PickBone(.(150, 119), 8) == s.Rig.FindBone("lower") &&
			s.PickBone(.(150, 170), 8) == s.Rig.FindBone("reach") && s.PickBone(.(500, 500), 8) == -1, "picking in the setup pose");

		Check(Near(World(s, "lower").tx, 100), "before reparenting");
		s.RemoveConstraint("arm", error);
		let was = World(s, "lower");
		Succeeds(s.SetParent("lower", "torso", true, error), error, "reparent in place");
		Check(Bone(s, "lower").parent == "torso" && SameWorld(World(s, "lower"), was) && Near(Vert(s, 2).position, 200, 105) && Bound(s), "it stays where it is");
		Check(Near(Bone(s, "lower").setup.x, 120) && Near(Bone(s, "lower").setup.y, -100) && Near(Bone(s, "lower").setup.rotation, -90), "with new local numbers");
		s.Undo();
		Succeeds(s.SetParent("lower", "root", false, error), error, "reparent keeping local numbers");
		Check(Near(Bone(s, "lower").setup.x, 100) && Near(World(s, "lower").ty, 0) && Near(Vert(s, 2).position, 200, -15) && Bound(s), "it and its mesh move");
		s.Undo();
		Succeeds(s.SetParent("upper", "reach", true, error), error, "reparent under a later bone");
		Check(s.doc.bones.IndexOf(Bone(s, "reach")) < s.doc.bones.IndexOf(Bone(s, "upper")) &&
			s.doc.bones.IndexOf(Bone(s, "upper")) < s.doc.bones.IndexOf(Bone(s, "lower")), "parents stay before children");
		s.Undo();
		Succeeds(s.SetParent("upper", "", true, error), error, "make a root");
		Check(Near(World(s, "upper").ty, 120), "a new root stays");
		s.Undo();

		Succeeds(s.SetBoneScale("upper", .(-1, 1.5f), error), error, "mirror a bone");
		let mirrored = World(s, "upper");
		Succeeds(s.SetParent("upper", "torso", true, error), error, "reparent a mirrored bone");
		Check(SameWorld(World(s, "upper"), mirrored) && Bone(s, "upper").setup.scaleX < 0, "it stays mirrored and in place");
		s.Undo(); s.Undo();

		Rig2DTransform skew = .();
		skew.scaleX = 2;
		s.AddBone("wide", "root", skew, 0, error);
		Rig2DTransform tilt = .();
		tilt.rotation = 45;
		s.AddBone("tilt", "root", tilt, 10, error);
		let before = s.doc.ToText(.. scope .());
		Refuses(s, s.SetParent("tilt", "wide", true, error), error, "a reparent that needs shear", before);
		Refuses(s, s.SetParent("upper", "lower", true, error), error, "a parent below the bone", before);
		Refuses(s, s.SetParent("upper", "upper", false, error), error, "its own parent", before);
		Refuses(s, s.SetParent("upper", "none", true, error), error, "an unknown parent", before);
		Refuses(s, s.AddBone("upper", "root", .(), 0, error), error, "a bone name in use", before);
		Refuses(s, s.AddBone("a\"b", "root", .(), 0, error), error, "a name with a quote", before);
		Refuses(s, s.AddBone("", "root", .(), 0, error), error, "an empty name", before);
		Refuses(s, s.AddBone("new", "none", .(), 0, error), error, "an unknown parent for a new bone", before);
		Refuses(s, s.AddBone("new", "root", .(), -1, error), error, "a negative length", before);
		Refuses(s, s.DrawBone("new", "root", .(1, 1), .(1, 1), error), error, "a bone of no length drawn", before);
		Refuses(s, s.AimBone("upper", .(0, 120), error), error, "aiming at the origin", before);
		Refuses(s, s.SetBoneRotation("none", 1, error), error, "an unknown bone", before);
		Refuses(s, s.SetBoneRotation("upper", float.NaN, error), error, "a rotation that is not a number", before);
		Refuses(s, s.SetBoneScale("upper", .(0, 1), error), error, "a weighted bone scaled flat", before);
		let count = s.UndoCount;
		Succeeds(s.SetBoneRotation("tilt", 45, error), error, "an unchanged value");
		Check(s.UndoCount == count, "leaves no step");
		s.Undo(); s.Undo(); s.Undo();
		Check(Text(s, scope .()) == start, "reparenting undone");

		Succeeds(s.RenameBone("upper", "shoulder", error), error, "rename a bone");
		Check(Bone(s, "lower").parent == "shoulder" && s.doc.FindSlot("arm").bone == "shoulder" && Weighted(Vert(s, 1), "shoulder=0.5 lower=0.5") &&
			s.doc.FindConstraint("arm").bone == "shoulder", "references follow");
		Succeeds(s.RenameBone("lower", "forearm", error), error, "rename the child");
		Succeeds(s.RenameBone("reach", "hand target", error), error, "rename the target");
		Check(s.doc.FindConstraint("arm").child == "forearm" && s.doc.FindConstraint("arm").target == "hand target", "constraint references follow");
		Succeeds(s.RenameBone(Bone(s, "torso").name, "chest", error), error, "rename by the bone's own name");
		Check(s.doc.FindSlot("torso").bone == "chest", "slot follows");
		let renamed = s.doc.ToText(.. scope .());
		Refuses(s, s.RenameBone("shoulder", "forearm", error), error, "a rename onto another bone", renamed);
		s.Undo(); s.Undo(); s.Undo(); s.Undo();
		Check(Text(s, scope .()) == start, "renames undone");

		Refuses(s, s.RemoveBone("upper", error), error, "removing a parent", start);
		Refuses(s, s.RemoveBone("torso", error), error, "removing a slot's bone", start);
		Refuses(s, s.RemoveBone("reach", error), error, "removing a constraint's target", start);
		Refuses(s, s.RemoveBone("none", error), error, "removing an unknown bone", start);
		s.AddBone("twist", "root", .(), 0, error);
		let weights = scope List<Rig2DDocWeight>();
		defer { ClearAndDeleteItems!(weights); }
		weights.Add(new .("upper", 3));
		weights.Add(new .("twist", 1));
		Succeeds(s.SetWeights("arm", "arm", 0, weights, error), error, "weight to a third bone");
		delete weights.PopFront();
		Succeeds(s.SetWeights("arm", "arm", 3, weights, error), error, "a vertex on it alone");
		Succeeds(s.RemoveBone("twist", error), error, "remove a weighted bone");
		Check(Weighted(Vert(s, 0), "upper=1") && Vert(s, 3).weights.IsEmpty && Bound(s), "the others share its weight; alone, the vertex follows the slot");
		s.Undo(); s.Undo(); s.Undo(); s.Undo();
		Check(Text(s, scope .()) == start && !s.IsDirty, "removals undone");
	}

	static void Slots(Rig2DEditorSession s)
	{
		let error = scope String();
		let start = s.doc.ToText(.. scope .());
		Succeeds(s.SetSlotColor("arm", .(1, 0.5f, 0, 1), error), error, "color a slot");
		Check(s.Rig.slots[1].color == Color(1, 0.5f, 0, 1), "compiled color");
		Succeeds(s.MoveSlot("arm", 0, error), error, "draw it first");
		Check(s.Rig.slots[0].name == "arm", "draw order");
		Succeeds(s.MoveSlot("arm", 99, error), error, "past the end");
		Check(s.doc.slots[1].name == "arm", "clamped");
		Succeeds(s.RenameSlot("arm", "limb", error), error, "rename a slot");
		Check(Att(s, "default", "limb", "arm") != null && s.doc.FindSlot("limb").attachment == "arm", "attachments follow");
		Succeeds(s.SetSlotBone("limb", "lower", error), error, "move a slot to another bone");
		Check(Near(Att(s, "default", "limb", "arm").vertices[0].position, 0, 105), "mesh vertices stay");
		let before = s.doc.ToText(.. scope .());
		Refuses(s, s.AddSlot("limb", "root", "", error), error, "a slot name in use", before);
		Refuses(s, s.AddSlot("new", "none", "", error), error, "a slot on no bone", before);
		Refuses(s, s.RenameSlot("limb", "torso", error), error, "a rename onto another slot", before);
		Refuses(s, s.SetSlotAttachment("limb", "none", error), error, "an attachment no skin has", before);
		Refuses(s, s.SetSlotColor("limb", .(float.NaN, 0, 0, 1), error), error, "a color that is not a number", before);
		Succeeds(s.RemoveSlot("limb", error), error, "remove a slot");
		Check(s.doc.slots.Count == 1 && s.doc.FindSkin("default").attachments.Count == 1, "its attachments go");
		while (Text(s, scope .()) != start && s.Undo()) {}
		Check(Text(s, scope .()) == start, "slot edits undone");

		Succeeds(s.AddSkin("wide", "default", error), error, "copy a skin");
		Check(s.doc.FindSkin("wide").attachments.Count == 2 && s.SkinName == "default", "attachments are copied");
		Succeeds(s.SetSkin("wide", error), error, "edit it");
		Succeeds(s.SetRegionSize("torso", "body", .(150, 120), error), error, "change its region");
		Check(Att(s, "wide", "torso", "body").size.y == 120 && Att(s, "default", "torso", "body").size.y == 60, "only in that skin");
		let positions = scope List<Vector2>();
		Check(Skinned(s, "torso", "body", positions) && Near(positions[0], 60, 0), "the edited skin shows");
		Succeeds(s.SetRegionPlace("torso", "body", .() { x = 80, rotation = 0 }, error), error, "place a region");
		Succeeds(s.SetRegionPivot("torso", "body", .(0, 0), error), error, "pivot");
		Succeeds(s.SetRegionUv("torso", "body", 0.25f, 0, 0.75f, 1, error), error, "uv");
		Succeeds(s.SetPicture("torso", "body", "Assets/body.png", error), error, "picture");
		Check(Skinned(s, "torso", "body", positions) && Near(positions[0], 0, 80) && Near(s.Attachment(0, "body").vertices[0].uv, 0.25f, 1) &&
			s.Attachment(0, "body").picture == "Assets/body.png", "the compiled region follows");
		Succeeds(s.RemoveAttachment("arm", "arm", error), error, "remove a skin's attachment");
		Check(s.doc.FindSlot("arm").attachment == "arm" && Skinned(s, "arm", "arm", positions) && positions.Count == 6, "the default skin's shows instead");
		let wide = s.doc.ToText(.. scope .());
		Refuses(s, s.SetRegionSize("torso", "body", .(0, 1), error), error, "an empty region", wide);
		Refuses(s, s.SetRegionSize("arm", "arm", .(1, 1), error), error, "an attachment the skin lacks", wide);
		Refuses(s, s.SetPicture("torso", "body", "../out.png", error), error, "a picture outside the project", wide);
		Refuses(s, s.RemoveSkin("default", error), error, "removing the default skin", wide);
		Refuses(s, s.RenameSkin("default", "base", error), error, "renaming the default skin", wide);
		Refuses(s, s.AddSkin("wide", "", error), error, "a skin name in use", wide);
		Refuses(s, s.AddSkin("new", "none", error), error, "a copy of no skin", wide);
		Check(!s.SetSkin("none", error) && s.SkinName == "wide", "an unknown skin is not chosen");
		Succeeds(s.RenameSkin("wide", "broad", error), error, "rename the edited skin");
		Check(s.SkinName == "broad", "it stays chosen");

		let extra = new Rig2DDocAttachment();
		extra.slot.Set("torso");
		extra.name.Set("cape");
		extra.at = .();
		extra.size = .(10, 10);
		Succeeds(s.PutAttachment(extra, error), error, "an attachment only this skin has");
		Succeeds(s.SetSlotAttachment("torso", "cape", error), error, "show it");
		Succeeds(s.RenameAttachment("torso", "cape", "cloak", error), error, "rename it");
		Check(s.doc.FindSlot("torso").attachment == "cloak", "the slot follows");
		Succeeds(s.RenameAttachment("torso", "body", "trunk", error), error, "rename a copied one");
		Succeeds(s.SetSlotAttachment("torso", "body", error), error, "the default still has the old name");
		Succeeds(s.SetSlotAttachment("torso", "cloak", error), error, "show the cloak again");
		Succeeds(s.RemoveSkin("broad", error), error, "remove a skin");
		Check(s.doc.FindSlot("torso").attachment.IsEmpty && s.SkinName == "default", "what only it had is no longer shown");
		Check(s.Undo() && s.doc.FindSlot("torso").attachment == "cloak", "undo brings both back");
		while (Text(s, scope .()) != start && s.Undo()) {}
		Check(Text(s, scope .()) == start && s.SkinName == "default" && !s.IsDirty, "skin edits undone");

		let replace = new Rig2DDocAttachment();
		replace.slot.Set("torso");
		replace.name.Set("body");
		replace.at = .();
		replace.size = .(20, 20);
		Succeeds(s.PutAttachment(replace, error), error, "replace an attachment");
		Check(s.doc.FindSkin("default").attachments.Count == 2 && s.doc.FindSkin("default").attachments[0].size.x == 20, "in its place");
		s.Undo();
		let orphan = new Rig2DDocAttachment();
		orphan.slot.Set("none");
		orphan.name.Set("x");
		orphan.size = .(1, 1);
		Refuses(s, s.PutAttachment(orphan, error), error, "an attachment on no slot", start);
		let flat = new Rig2DDocAttachment();
		flat.slot.Set("torso");
		flat.name.Set("x");
		Refuses(s, s.PutAttachment(flat, error), error, "a region without a size", start);
	}

	static void Meshes(Rig2DEditorSession s)
	{
		let error = scope String();
		let start = s.doc.ToText(.. scope .());
		let region = scope List<Vector2>(), mesh = scope List<Vector2>();
		Skinned(s, "torso", "body", region);
		Check(region.Count == 4 && Near(region[0], 30, 0) && Near(region[2], -30, 150), "the region on a turned bone");
		Succeeds(s.ToMesh("torso", "body", 1, 1, error), error, "region to mesh");
		Check(Att(s, "default", "torso", "body").isMesh && Skinned(s, "torso", "body", mesh) && mesh.Count == 4, "a mesh now");
		// A grid runs row by row; a region goes round.
		int[4] order = .(0, 1, 3, 2);
		bool same = true;
		for (int i < 4)
			same &= Near(mesh[i], region[order[i]].x, region[order[i]].y);
		Check(same, "the mesh covers the region");
		let converted = s.doc.ToText(.. scope .());
		Refuses(s, s.ToMesh("torso", "body", 1, 1, error), error, "a mesh to mesh", converted);
		Refuses(s, s.SetRegionSize("torso", "body", .(1, 1), error), error, "resizing a mesh", converted);
		s.Undo();
		Succeeds(s.ToMesh("torso", "body", 4, 3, error), error, "a finer grid");
		Check(Att(s, "default", "torso", "body").vertices.Count == 20 && Att(s, "default", "torso", "body").triangles.Count == 72, "its size");
		s.Undo();
		Refuses(s, s.ToMesh("torso", "body", 0, 1, error), error, "no columns", start);
		Refuses(s, s.ToMesh("torso", "body", 64, 1, error), error, "too many columns", start);
		Refuses(s, s.AddVertex("torso", "body", .(0, 0), .(0, 0), scope .(), error), error, "a vertex on a region", start);
		Check(error.Contains("mesh first"), "and says how");

		let none = scope List<Rig2DDocWeight>();
		Succeeds(s.AddVertex("arm", "arm", .(250, 120), .(1, 0.5f), none, error), error, "add a vertex");
		Succeeds(s.AddTriangle("arm", "arm", 2, 6, 5, error), error, "add a triangle");
		Check(Att(s, "default", "arm", "arm").vertices.Count == 7 && Att(s, "default", "arm", "arm").triangles.Count == 15 && Bound(s), "a longer mesh");
		Succeeds(s.MoveVertex("arm", "arm", 6, .(260, 125), error), error, "move it");
		Succeeds(s.SetVertexUv("arm", "arm", 6, .(0.9f, 0.4f), error), error, "map it");
		Check(Near(Vert(s, 6).position, 260, 125) && Near(Vert(s, 6).uv, 0.9f, 0.4f) && Bound(s), "moved");
		Check(s.PickVertex("arm", "arm", .(258, 125), 4) == 6 && s.PickVertex("arm", "arm", .(1, 106), 4) == 0 &&
			s.PickVertex("arm", "arm", .(50, 50), 4) == -1 && s.PickVertex("arm", "none", .(0, 0), 4) == -1, "pick vertices");
		let before = s.doc.ToText(.. scope .());
		Refuses(s, s.AddTriangle("arm", "arm", 5, 2, 6, error), error, "the same triangle again", before);
		Refuses(s, s.AddTriangle("arm", "arm", 0, 0, 1, error), error, "a repeated corner", before);
		Refuses(s, s.AddTriangle("arm", "arm", 0, 1, 7, error), error, "a vertex past the end", before);
		Refuses(s, s.RemoveTriangle("arm", "arm", 0, 1, 2, error), error, "a triangle that is not there", before);
		Refuses(s, s.MoveVertex("arm", "arm", -1, .(0, 0), error), error, "a negative vertex", before);
		Refuses(s, s.MoveVertex("arm", "arm", 0, .(float.NaN, 0), error), error, "a position that is not a number", before);
		Succeeds(s.RemoveTriangle("arm", "arm", 6, 5, 2, error), error, "remove it by any order");
		s.Undo();
		Succeeds(s.RemoveVertex("arm", "arm", 0, error), error, "remove a vertex");
		let trimmed = Att(s, "default", "arm", "arm");
		Check(trimmed.vertices.Count == 6 && trimmed.triangles.Count == 9 && trimmed.triangles[0] == 0 && trimmed.triangles[1] == 1 && trimmed.triangles[2] == 4,
			"its triangles go and later vertices move down");
		while (Text(s, scope .()) != start && s.Undo()) {}
		Check(Text(s, scope .()) == start, "mesh edits undone");
		s.RemoveVertex("arm", "arm", 1, error);
		let last = s.doc.ToText(.. scope .());
		Refuses(s, s.RemoveVertex("arm", "arm", 3, error), error, "the last triangles", last);
		s.Undo();

		let weights = scope List<Rig2DDocWeight>();
		defer { ClearAndDeleteItems!(weights); }
		Succeeds(s.SetWeight("arm", "arm", 0, "lower", 0.25f, error), error, "paint a share");
		Check(Weighted(Vert(s, 0), "upper=0.75 lower=0.25") && Bound(s), "the others keep the rest");
		Succeeds(s.SetWeight("arm", "arm", 0, "torso", 0.5f, error), error, "a third bone");
		Check(Weighted(Vert(s, 0), "upper=0.375 lower=0.125 torso=0.5"), "in proportion");
		Succeeds(s.SetWeight("arm", "arm", 0, "torso", 0, error), error, "take it off");
		Check(Weighted(Vert(s, 0), "upper=0.75 lower=0.25"), "the rest grows back");
		Succeeds(s.SetWeight("arm", "arm", 0, "lower", 1, error), error, "the whole vertex");
		Check(Weighted(Vert(s, 0), "lower=1"), "one bone");
		let whole = s.doc.ToText(.. scope .());
		Refuses(s, s.SetWeight("arm", "arm", 0, "lower", 0.5f, error), error, "no bone for the rest", whole);
		Refuses(s, s.SetWeight("arm", "arm", 0, "none", 0.5f, error), error, "an unknown bone", whole);
		Refuses(s, s.SetWeight("arm", "arm", 0, "upper", 1.5f, error), error, "a share over 1", whole);
		s.SetWeights("arm", "arm", 3, weights, error);
		Succeeds(s.SetWeight("arm", "arm", 3, "lower", 0.2f, error), error, "paint a weightless vertex");
		Check(Weighted(Vert(s, 3), "upper=0.8 lower=0.2"), "its slot's bone had it all");
		while (Text(s, scope .()) != start && s.Undo()) {}

		for (let bone in StringView[?]("root", "torso", "upper", "lower", "reach"))
			weights.Add(new .(bone, 1));
		Refuses(s, s.SetWeights("arm", "arm", 0, weights, error), error, "five bones", start);
		ClearAndDeleteItems!(weights);
		weights.Add(new .("upper", 1));
		weights.Add(new .("upper", 1));
		Refuses(s, s.SetWeights("arm", "arm", 0, weights, error), error, "a bone twice", start);
		weights[1].bone.Set("lower");
		weights[1].weight = 0;
		Refuses(s, s.SetWeights("arm", "arm", -1, weights, error), error, "an empty share", start);
		weights[1].weight = 1;
		weights[0].bone.Set("none");
		Refuses(s, s.SetWeights("arm", "arm", -1, weights, error), error, "an unknown bone's weight", start);

		StringView[2] bones = .("upper", "lower");
		Succeeds(s.SetWeights("arm", "arm", -1, scope .(), error), error, "clear all weights");
		Succeeds(s.AutoWeights("arm", "arm", bones, error), error, "automatic weights");
		Check(Weighted(Vert(s, 0), "upper=1") && Weighted(Vert(s, 1), "upper=0.5 lower=0.5") && Weighted(Vert(s, 2), "lower=1") &&
			Weighted(Vert(s, 3), "upper=1") && Weighted(Vert(s, 4), "upper=0.5 lower=0.5") && Weighted(Vert(s, 5), "lower=1") && Bound(s), "by distance");
		StringView[5] all = .("root", "torso", "upper", "lower", "reach");
		Succeeds(s.AutoWeights("arm", "arm", all, error), error, "five candidates");
		bool limited = true;
		for (let vertex in Att(s, "default", "arm", "arm").vertices)
		{
			float total = 0;
			for (let weight in vertex.weights)
				total += weight.weight;
			limited &= vertex.weights.Count >= 1 && vertex.weights.Count <= 4 && Near(total, 1);
		}
		Check(limited && Bound(s), "up to four shares adding to 1");
		let auto = s.doc.ToText(.. scope .());
		s.Undo();
		s.AutoWeights("arm", "arm", all, error);
		Check(Text(s, scope .()) == auto, "automatic weights repeat");
		StringView[2] twice = .("upper", "upper");
		Refuses(s, s.AutoWeights("arm", "arm", twice, error), error, "a bone named twice", auto);
		Refuses(s, s.AutoWeights("arm", "arm", default, error), error, "no bones", auto);
		while (Text(s, scope .()) != start && s.Undo()) {}
		Check(Text(s, scope .()) == start, "weights undone");
	}

	static Rig2DDocConstraint Constraint(Rig2DConstraintKind kind, StringView name, StringView bone, StringView target = default)
	{
		let c = new Rig2DDocConstraint();
		c.kind = kind;
		c.name.Set(name);
		c.bone.Set(bone);
		c.target.Set(target);
		return c;
	}

	static void Constraints(Rig2DEditorSession s)
	{
		let error = scope String();
		let start = s.doc.ToText(.. scope .());
		let limit = Constraint(.Limit, "elbow", "lower");
		limit.min = -10; limit.max = 10;
		Succeeds(s.PutConstraint(limit, error), error, "add a limit");
		let copy = Constraint(.Transform, "follow", "torso", "reach");
		copy.mixTranslate = 0.5f;
		Succeeds(s.PutConstraint(copy, error), error, "add a transform constraint");
		Check(s.Rig.constraints.Count == 3 && s.doc.constraints[2].name == "follow", "added last");
		let tighter = Constraint(.Limit, "elbow", "lower");
		tighter.min = -5; tighter.max = 5;
		Succeeds(s.PutConstraint(tighter, error), error, "replace one");
		Check(s.doc.constraints.Count == 3 && s.doc.constraints[1].max == 5 && s.Rig.constraints[1].max == 5, "in its place");
		let pose = scope Rig2DPose();
		s.Evaluate(pose);
		Check(Math.Abs(pose.local[s.Rig.FindBone("lower")].rotation) <= 5.001f, "the limit applies after IK");
		Succeeds(s.MoveConstraint("follow", 0, error), error, "order them");
		Check(s.Rig.constraints[0].name == "follow", "applied first");
		Succeeds(s.RenameConstraint("follow", "lean", error), error, "rename one");
		let before = s.doc.ToText(.. scope .());
		Refuses(s, s.RenameConstraint("lean", "elbow", error), error, "a constraint name in use", before);
		Refuses(s, s.PutConstraint(Constraint(.IK, "bad", "upper", "none"), error), error, "an unknown target", before);
		Refuses(s, s.PutConstraint(Constraint(.IK, "bad", "upper", "lower"), error), error, "a target the constraint moves", before);
		let apart = Constraint(.IK, "bad", "torso", "reach");
		apart.child.Set("lower");
		Refuses(s, s.PutConstraint(apart, error), error, "a chain that is not parent and child", before);
		let strong = Constraint(.IK, "bad", "torso", "reach");
		strong.mix = 2;
		Refuses(s, s.PutConstraint(strong, error), error, "a mix over 1", before);
		Refuses(s, s.RemoveConstraint("none", error), error, "removing an unknown constraint", before);
		Succeeds(s.RemoveConstraint("lean", error), error, "remove one");
		Check(s.Rig.constraints.Count == 2, "removed");
		while (Text(s, scope .()) != start && s.Undo()) {}
		Check(Text(s, scope .()) == start && !s.IsDirty, "constraint edits undone");
	}

	static void History(Rig2DEditorSession s)
	{
		let error = scope String();
		for (int i < Rig2DEditorSession.MaxUndo + 6)
			s.SetBoneRotation("torso", i, error);
		Check(s.UndoCount == Rig2DEditorSession.MaxUndo, "undo is bounded");
		int undone = 0;
		while (s.Undo()) undone++;
		Check(undone == Rig2DEditorSession.MaxUndo && s.RedoCount == undone && Bone(s, "torso").setup.rotation == 5 && s.status.Contains("Nothing"), "the oldest steps went");
		let revision = s.Revision;
		Succeeds(s.SetBoneRotation("torso", 12, error), error, "a new change");
		Check(s.RedoCount == 0 && s.Revision > revision, "drops redo and tells the window");
		Check(!s.SetBoneRotation("none", 1, error) && s.UndoCount == 1 && s.status == error, "a failure keeps history and reports");
		Check(!s.Open(RigFile, error), "unsaved changes guard open");
		s.Undo();
		// A drag is one step, each command starting again from where the drag did.
		let rotation = Bone(s, "torso").setup.rotation;
		let steps = s.UndoCount;
		s.BeginGesture();
		s.SetBoneRotation("torso", 30, error);
		s.SetBoneRotation("torso", 45, error);
		s.EndGesture();
		Check(s.UndoCount == steps + 1 && Bone(s, "torso").setup.rotation == 45, "a gesture is one step");
		Check(s.Undo() && Bone(s, "torso").setup.rotation == rotation && s.UndoCount == steps, "undone whole");
		s.BeginGesture();
		s.SetBoneRotation("torso", 30, error);
		s.SetBoneRotation("torso", rotation, error);
		s.EndGesture();
		Check(s.UndoCount == steps && Bone(s, "torso").setup.rotation == rotation, "a gesture back to its start leaves no step");
		s.Close();
		Succeeds(s.Open(RigFile, error), error, "reopen");
	}

	static void Scripts()
	{
		let script = scope Rig2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ran = script.Run(
			"""
			# a rig from nothing
			new "Assets/scripted.trig2d"
			ppu 64
			add-bone "hip" "root" 0 10
			draw-bone "thigh" "hip" 0 10 0 -40
			draw-bone "shin" "thigh" 0 -40 0 -90
			add-bone "foot target" "root" 20 -80 0 5
			add-slot "leg" "thigh"
			region "leg" "leg" "" uv 0 0 1 1 at 50 0 0 size 100 20 pivot 0.5 0.5
			to-mesh "leg" "leg" 2 1
			slot "leg" attachment "leg"
			slot "leg" color 1 0 0 1
			auto-weights "leg" "leg" "thigh" "shin"
			weights "leg" "leg" 0 "thigh" 1
			weight "leg" "leg" 0 "hip" 0.5
			add-vertex "leg" "leg" 0 -100 0.5 1 "shin" 1
			add-tri "leg" "leg" 0 1 6
			vertex "leg" "leg" 6 position 0 -95
			vertex "leg" "leg" 6 uv 1 1
			pick-vertex "leg" "leg" 1 -95
			remove-tri "leg" "leg" 6 1 0
			remove-vertex "leg" "leg" 6
			ik "leg" target "foot target" mix 1 bend 1 bones "thigh" "shin"
			limit "knee" bone "shin" range -150 0
			constraint-order "knee" 0
			add-skin "boot" "default"
			skin "boot"
			picture "leg" "leg" "Assets/boot.png"
			region "leg" "spur" "" uv 0 0 1 1 at 90 0 0 size 5 5 pivot 0.5 0.5
			region-set "leg" "spur" at 95 1 30
			region-set "leg" "spur" size 6 7
			region-set "leg" "spur" pivot 0 1
			region-set "leg" "spur" uv 0 0 0.5 0.5
			grid "leg" "cuff" "" 1 2 uv 0 0 1 1 at 10 0 0 size 20 20 pivot 0.5 0.5
			rename attachment "leg" "spur" "star"
			remove attachment "leg" "cuff"
			skin "default"
			add-slot "extra" "hip"
			order "extra" 0
			rename slot "extra" "spare"
			remove slot "spare"
			add-skin "temp"
			rename skin "temp" "scratch"
			remove skin "scratch"
			add-bone "stray" "hip"
			rename bone "stray" "loose"
			parent "loose" "shin"
			parent "loose" "root" local
			bone "loose" position 1 2
			bone "loose" rotation 3
			bone "loose" scale 1 2
			bone "loose" length 4
			move-bone "loose" 5 6
			aim "loose" 5 20
			tip "loose" 15 6
			remove bone "loose"
			rename constraint "knee" "bend"
			transform "copy" bone "hip" target "foot target" mix 0 0 0 offset 0 0 0
			remove constraint "copy"
			follow off
			bone "shin" rotation 0
			follow on
			pick 0 -60
			undo
			redo
			show
			list
			pose setup
			pose
			skinned "leg"
			save
			close
			open "Assets/scripted.trig2d"
			""", output, error);
		Succeeds(ran, error, "a script runs");
		let joined = scope String();
		for (let row in output) { joined.Append(row); joined.Append('\n'); }
		Check(joined.Contains("pick-vertex 6\n") && joined.Contains("pick \"shin\"\n"), "picking prints");
		Check(joined.Contains("rig \"Assets/scripted.trig2d\" skin \"default\" follow on ppu 64 bones 5 slots 1 skins 2 constraints 2 "), "the summary prints");
		Check(joined.Contains("bone \"shin\" \"thigh\" 50 0 0 1 1 50\n") && joined.Contains("limit \"bend\" bone \"shin\" range -150 0\n"), "the source lists");
		Check(joined.Contains("bone \"shin\" local 50 0 rotation 0 scale 1 1 at 0 -40 tip 0 -90\n"), "the setup pose prints");
		Check(joined.Contains("skinned \"leg\" \"leg\" vertices 6 triangles 4\n") && joined.Contains("vertex 0 "), "skinned vertices print");

		for (let bad in StringView[?]("add-bone \"a\"", "bone \"hip\" colour 1", "bone \"hip\" position 1", "parent \"hip\" \"root\" sideways", "follow maybe",
			"region \"leg\" \"x\" \"\"", "region-set \"leg\" \"leg\" depth 1 1", "to-mesh \"leg\" \"leg\" 2", "weights \"leg\" \"leg\" -1", "weights \"leg\" \"leg\" some",
			"ik \"x\" target \"hip\"", "rename motion \"a\" \"b\"", "remove \"hip\"", "pose later", "pick 1", "save now", "frobnicate", "open \"unterminated"))
			Check(!script.Execute(bad, output, error) && !error.IsEmpty, scope $"refused command: {bad}");
		Check(!script.session.IsDirty, "refused commands change nothing");
		Check(!script.Run("ppu 64\n\nbone \"none\" rotation 1\nppu 32", output, error) && error.StartsWith("line 3:") && script.session.doc.pixelsPerUnit == 64, "a failure stops at its line");
		Check(!script.Run("ppu 32", output, error) && error.Contains("unsaved"), "a script must save");
		Check(!script.Execute("close", output, error), "close keeps unsaved changes");
		Check(script.Run("undo\nclose", output, error), "undo and close end it");
		Check(!script.Execute("undo", output, error) && !script.Execute("show nothing", output, error) && !script.Execute("list", output, error), "nothing open");
	}

	/// What the editor saved loads and cooks as the runtime reads it, and the motion editor opens it.
	static void Saved()
	{
		let error = scope String();
		for (let name in StringView[?]("first", "hero", "scripted"))
		{
			let relative = scope $"Assets/{name}.trig2d";
			let path = Assets.ResolvePath(relative, .. scope .());
			let rig = scope Rig2D();
			Succeeds(rig.Load(path, error), error, scope $"load {name}");
			let text = scope String();
			File.ReadAllText(path, text).IgnoreError();
			let document = scope Rig2DDocument();
			document.Read(text);
			Check(document.ToText(.. scope .()) == text, scope $"{name} is written deterministically");
			Succeeds(Rig2D.Cook(path, error), error, scope $"cook {name}");
			let motion = scope Motion2DEditorSession();
			Succeeds(motion.OpenRig(relative, "", error), error, scope $"pose {name}");
		}
	}

	public static int Run()
	{
		sChecks = sFailed = 0;
		let folder = scope String();
		Path.GetTempPath(folder);
		folder.AppendF("/tallow-d11a-rig-{}", Guid.Create());
		Directory.CreateDirectory(scope $"{folder}/Assets").IgnoreError();
		let oldProject = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();

		RoundTrip();
		let session = scope Rig2DEditorSession();
		Files(session);
		Building(session);
		if (sFailed == 0)
		{
			Bones(session);
			Slots(session);
			Meshes(session);
			Constraints(session);
			History(session);
			Jobs();
			Scripts();
			Saved();
		}

		Assets.ProjectPath.Set(oldProject);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D11a rig editor {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed == 0 ? 0 : 1;
	}
}
