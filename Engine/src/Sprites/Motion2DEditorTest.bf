using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// `--motion2d-editor-test`: D11a's headless check of the 2D motion editor: files, pose and animation modes, picking and
/// dragging, key editing, copy and paste, undo, the loop preview, onion skin times and scripts. Uses a temporary project
/// folder and no window.
static class Motion2DEditorTest
{
	static int sChecks, sFailed;

	static void Check(bool condition, StringView what)
	{
		sChecks++;
		if (!condition)
		{
			sFailed++;
			Console.WriteLine(scope $"D11a motion editor FAIL: {what}");
		}
	}

	static void Succeeds(bool ok, String error, StringView what) => Check(ok, scope $"{what}: {error}");

	/// A command that must fail, say why, and change nothing.
	static void Refuses(Motion2DEditorSession s, bool ok, String error, StringView what, StringView before)
	{
		Check(!ok && !error.IsEmpty, scope $"refused: {what}");
		Check(s.motion.ToText(.. scope .()) == before, scope $"unchanged after: {what}");
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 0.001f;
	static bool Near(Vector2 a, float x, float y) => Near(a.x, x) && Near(a.y, y);

	static bool Logged(List<String> list, StringView expected)
	{
		let joined = scope String();
		for (let item in list)
		{
			if (!joined.IsEmpty) joined.Append('|');
			joined.Append(item);
		}
		return joined == expected;
	}

	static Motion2DKey Key(Motion2DEditorSession s, Motion2DTrackKind kind, StringView name, float time)
	{
		let track = s.motion.FindTrack(kind, name);
		if (track != null)
			for (let key in track.keys)
				if (Near(key.time, time))
					return key;
		return null;
	}

	static Vector2 At(Rig2DPose pose, Rig2D rig, StringView bone)
	{
		let world = pose.world[rig.FindBone(bone)];
		return .(world.tx, world.ty);
	}

	const String Hero =
		"""
		trig2d 1 0
		ppu 100
		bone "root" "" 0 0 0 1 1 0
		bone "upper" "root" 0 0 0 1 1 50
		bone "lower" "upper" 50 0 0 1 1 50
		bone "reach" "root" 50 50 0 1 1 0
		slot "back" "root" "plate" color 1 1 1 1
		slot "front" "lower" "plate" color 1 1 1 1
		skin "default"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 40 20 pivot 0.5 0.5
		region "back" "star" "" uv 0 0 1 1 at 0 0 0 size 10 10 pivot 0.5 0.5
		region "front" "plate" "" uv 0 0 1 1 at 0 0 0 size 10 10 pivot 0.5 0.5
		skin "gold"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 44 22 pivot 0.5 0.5
		ik "arm" target "reach" mix 1 bend 1 bones "upper" "lower"
		""";

	const String HeroFile = "Assets/hero.trig2d";
	const String WalkFile = "Assets/walk.tmotion2d";

	static void Files(Motion2DEditorSession s)
	{
		let error = scope String();
		Check(!s.SetLoop(.Once, error) && !s.Save(error) && !s.KeyPose(error), "commands need an open motion");
		Check(!s.SetBone("upper", .Rotation, .(10, 0), error), "posing needs a rig");
		Check(!s.OpenRig("Assets/none.trig2d", "", error) && s.Rig == null, "a missing rig is refused");
		Check(!s.OpenRig("../hero.trig2d", "", error) && !s.OpenRig(WalkFile, "", error), "a rig is a .trig2d inside the project");
		Check(!s.OpenRig(HeroFile, "silver", error), "an unknown skin is refused");
		Succeeds(s.OpenRig(HeroFile, "", error), error, "open the rig");
		Succeeds(s.SetSkin("gold", error), error, "choose a skin");
		Check(!s.SetSkin("silver", error) && s.skin == "gold", "an unknown skin is not chosen");
		Check(s.Attachment(0, 0) != null && s.Attachment(0, 0) != s.Rig.FindAttachment(s.Rig.FindSkin(""), 0, "plate"), "the skin's attachment shows");
		s.SetSkin("", error);

		Check(!s.New("Assets/walk.tanim2d", 1, .Loop, error), "a motion is a .tmotion2d");
		Check(!s.New("/elsewhere/walk.tmotion2d", 1, .Loop, error), "a motion is inside the project");
		Check(!s.New(WalkFile, 0, .Loop, error) && !s.New(WalkFile, 4000, .Loop, error) && !s.IsOpen, "a length out of range is refused");
		Succeeds(s.New(WalkFile, 2, .Loop, error), error, "new motion");
		Check(s.IsDirty && s.UndoCount == 0 && s.motion.length == 2 && s.motion.tracks.IsEmpty, "a new motion is empty and unsaved");
		Check(!File.Exists(Assets.ResolvePath(WalkFile, .. scope .())), "nothing is written before save");
		Check(!s.New("Assets/other.tmotion2d", 1, .Loop, error) && !s.Open(WalkFile, error) && s.path == WalkFile, "unsaved changes guard new and open");
		Succeeds(s.Save(error), error, "save");
		Check(!s.IsDirty, "saved");
		Check(!s.New(WalkFile, 1, .Loop, error), "new refuses an existing file");
		s.Close();
		Check(!s.IsOpen && !s.IsDirty && s.Rig != null, "close keeps the rig");
		Succeeds(s.Open(WalkFile, error), error, "open");
		Check(!s.Open("Assets/none.tmotion2d", error) && s.path == WalkFile, "a missing motion leaves the open one");
		File.WriteAllText(Assets.ResolvePath("Assets/bad.tmotion2d", .. scope .()), "tmotion2d 1 0\nloop loop\nlength 1\nkey 0 0\n").IgnoreError();
		Check(!s.Open("Assets/bad.tmotion2d", error) && s.path == WalkFile && error.Contains("line 4"), "a broken motion names its line");
		Succeeds(s.Open(Assets.ResolvePath(WalkFile, .. scope .()), error), error, "open by full path");
		Check(s.path == WalkFile, "the path is kept relative");
	}

	static void Posing(Motion2DEditorSession s)
	{
		let error = scope String();
		let pose = scope Rig2DPose();
		Check(s.Mode == .Pose, "starts in pose mode");
		s.Scrub(0);
		Succeeds(s.SetWeight("arm", 0, error), error, "pose a weight");
		Succeeds(s.SetBone("upper", .Rotation, .(90, 7), error), error, "pose a bone");
		Check(s.PendingCount == 2 && !s.IsDirty && s.UndoCount == 0 && s.motion.tracks.IsEmpty, "pose changes are held, not keyed");
		Check(s.Evaluate(0, pose) && Near(At(pose, s.Rig, "lower"), 0, 50), "the pose shows the change");
		Check(s.Evaluate(0, pose, false) && Near(pose.world[2].Point(.(50, 0)), 50, 50), "the motion alone is solved by the rig's IK");
		Check(Near(pose.weights[0], 1), "the motion alone has the setup weight");
		s.Scrub(0.5f);
		Check(s.PendingCount == 2 && s.Evaluate(s.Time, pose) && Near(At(pose, s.Rig, "lower"), 0, 50), "changes survive scrubbing");
		Check(!s.SetMode(.Animate, error) && s.Mode == .Pose, "animation mode waits for the changes");
		Check(!s.Play(error) && !s.IsPlaying, "playing waits for the changes");
		Succeeds(s.KeyPose(error), error, "key the pose");
		Check(s.PendingCount == 0 && s.UndoCount == 1 && s.IsDirty, "keying is one step");
		Check(Key(s, .Rotation, "upper", 0.5f)?.value.x == 90 && Key(s, .Rotation, "upper", 0.5f).value.y == 0, "the rotation is keyed at the playhead");
		Check(Key(s, .Weight, "arm", 0.5f) != null && !s.KeyPose(error), "nothing more to key");
		Check(s.Undo() && s.motion.tracks.IsEmpty && !s.IsDirty, "undo returns to the saved motion");
		Check(s.Redo() && s.motion.tracks.Count == 2 && s.IsDirty && !s.Redo(), "redo");

		Succeeds(s.SetBone("root", .Position, .(1, 2), error), error, "pose a position");
		Succeeds(s.SetBone("root", .Scale, .(2, 2), error), error, "pose a scale");
		Succeeds(s.ResetBone("root", error), error, "reset a bone");
		Check(s.PendingCount == 0, "the bone's changes are gone");
		s.SetBone("root", .Position, .(1, 2), error);
		s.ResetPose();
		Check(s.PendingCount == 0 && s.UndoCount == 1, "reset drops changes without a step");

		Succeeds(s.SetMode(.Animate, error), error, "animation mode");
		s.Scrub(0);
		Succeeds(s.SetWeight("arm", 0, error), error, "auto key a weight");
		Succeeds(s.SetBone("upper", .Rotation, .(0, 0), error), error, "auto key a bone");
		Check(s.PendingCount == 0 && s.UndoCount == 3 && Key(s, .Rotation, "upper", 0) != null && s.motion.FindTrack(.Rotation, "upper").keys[0].time == 0, "each change is a key and a step");
		s.SetBone("upper", .Rotation, .(0, 0), error);
		Check(s.UndoCount == 3, "an unchanged value leaves no step");
		s.Scrub(0.25f);
		s.Evaluate(s.Time, pose);
		Check(Near(pose.local[s.Rig.FindBone("upper")].rotation, 45), "keys interpolate");

		let before = s.motion.ToText(.. scope .());
		Refuses(s, s.SetBone("none", .Rotation, .(1, 0), error), error, "an unknown bone", before);
		Refuses(s, s.SetBone("upper", .Weight, .(1, 0), error), error, "a channel that is not a bone's", before);
		Refuses(s, s.SetBone("upper", .Rotation, .(float.NaN, 0), error), error, "a value that is not a number", before);
		Refuses(s, s.SetWeight("arm", 2, error), error, "a weight over 1", before);
		Refuses(s, s.SetWeight("none", 1, error), error, "an unknown constraint", before);
		Refuses(s, s.SetTarget("none", .(1, 1), error), error, "an unknown IK constraint", before);
		Refuses(s, s.SetAttachment("back", "none", error), error, "an unknown attachment", before);
		Refuses(s, s.SetAttachment("none", "plate", error), error, "an unknown slot", before);
		Refuses(s, s.MoveSlot("back", 2, error), error, "a place past the draw order", before);

		s.Scrub(1);
		Succeeds(s.SetTarget("arm", .(60, 10), error), error, "key an IK point");
		Succeeds(s.SetAttachment("back", "star", error), error, "key an attachment");
		Succeeds(s.MoveSlot("back", 1, error), error, "key the draw order");
		Check(s.Evaluate(1, pose) && pose.order[1] == 0 && s.Attachment(0, 1).name == "star", "attachment and order show");
		s.Scrub(1.5f);
		Succeeds(s.MoveSlot("front", 1, error), error, "move another slot later");
		let order = Key(s, .Order, "", 1.5f);
		Check(order != null && order.moves.Count == 2 && order.moves[0].slot == "back", "a new order key keeps the held moves");
		Succeeds(s.SetAttachment("back", "", error), error, "hide a slot");
		Check(s.Attachment(0, 1.5f) == null, "the slot is hidden");

		s.SetMode(.Pose, error);
		s.Scrub(1);
		let start = s.UndoCount;
		Succeeds(s.KeyChannel(.Position, "root", error), error, "key a shown position");
		Succeeds(s.KeyChannel(.Scale, "root", error), error, "key a shown scale");
		Succeeds(s.KeyChannel(.Target, "arm", error), error, "key a shown target");
		Succeeds(s.KeyChannel(.Weight, "arm", error), error, "key a shown weight");
		Succeeds(s.KeyChannel(.Attachment, "front", error), error, "key a shown attachment");
		Check(Near(Key(s, .Scale, "root", 1).value, 1, 1) && Key(s, .Attachment, "front", 1).attachment == "plate", "shown values are keyed");
		Check(Near(Key(s, .Target, "arm", 1).value, 60, 10) && s.UndoCount == start + 4, "a target already keyed makes no step");
		s.SetBone("root", .Position, .(5, 6), error);
		Succeeds(s.KeyChannel(.Position, "root", error), error, "key one posed channel");
		Check(s.PendingCount == 0 && Near(Key(s, .Position, "root", 1).value, 5, 6), "the posed value is keyed and no longer held");
		Succeeds(s.KeyChannel(.Order, "", error), error, "key the shown order");

		// Pose changes of attachments and draw order key like the others.
		s.Scrub(2);
		s.SetAttachment("back", "plate", error);
		s.MoveSlot("front", 0, error);
		Check(s.Attachment(0, 2).name == "plate" && s.Evaluate(2, pose) && pose.order[0] == 1, "held attachment and order show");
		Succeeds(s.KeyPose(error), error, "key attachment and order");
		Check(Key(s, .Attachment, "back", 2).attachment == "plate" && Key(s, .Order, "", 2).moves.Count == 2 && Key(s, .Order, "", 2).moves[1].index == 0, "both are keyed");
	}

	static void Handles(Motion2DEditorSession s)
	{
		let error = scope String();
		let pose = scope Rig2DPose();
		s.Close();
		Check(s.PendingCount == 0, "closing drops pose changes");
		Succeeds(s.New("Assets/handles.tmotion2d", 1, .Loop, error), error, "new motion for handles");
		s.SetWeight("arm", 0, error);

		Succeeds(s.AimBone("upper", .(0, 80), error), error, "aim a bone");
		s.Evaluate(0, pose);
		Check(Near(pose.local[1].rotation, 90) && Near(At(pose, s.Rig, "lower"), 0, 50), "the bone points at the target");
		Succeeds(s.AimBone("lower", .(80, 50), error), error, "aim a child");
		s.Evaluate(0, pose);
		Check(Near(pose.local[2].rotation, -90) && Near(pose.world[2].Point(.(50, 0)), 50, 50), "a child aims in its parent's space");
		s.SetBone("upper", .Rotation, .(350, 0), error);
		s.AimBone("upper", .(80, 0), error);
		s.Evaluate(0, pose);
		Check(Near(pose.local[1].rotation, 360), "aiming takes the nearest turn");
		s.SetBone("upper", .Scale, .(-1, 1), error);
		s.AimBone("upper", .(0, 80), error);
		s.Evaluate(0, pose);
		Check(Near(At(pose, s.Rig, "lower"), 0, 50), "a mirrored bone aims its axis");
		Check(!s.AimBone("upper", .(0, 0), error), "no aim at the bone's own origin");

		s.ResetPose();
		s.SetWeight("arm", 0, error);
		s.SetBone("upper", .Rotation, .(90, 0), error);
		Succeeds(s.MoveBone("lower", .(10, 60), error), error, "drag a child bone");
		s.Evaluate(0, pose);
		Check(Near(At(pose, s.Rig, "lower"), 10, 60) && Near(pose.local[2].x, 60) && Near(pose.local[2].y, -10), "the drag is stored relative to the parent");
		s.SetBone("upper", .Scale, .(0, 1), error);
		Check(!s.MoveBone("lower", .(1, 1), error) && !s.AimBone("lower", .(1, 1), error), "a flat parent is refused");

		s.ResetPose();
		s.SetWeight("arm", 0, error);
		Check(s.PickBone(.(75, 2), 5) == s.Rig.FindBone("lower"), "pick a segment");
		Check(s.PickBone(.(25, -3), 5) == s.Rig.FindBone("upper"), "pick the parent segment");
		Check(s.PickBone(.(50, 50), 5) == s.Rig.FindBone("reach"), "pick a bone of no length");
		Check(s.PickBone(.(50, 0), 5) == s.Rig.FindBone("lower"), "a joint picks the child");
		Check(s.PickBone(.(200, 200), 5) == -1, "nothing near");
		Check(s.UndoCount == 0 && s.motion.tracks.IsEmpty, "dragging in pose mode keys nothing");

		s.SetMode(.Animate, error);
		Check(s.Mode == .Pose, "still holding changes");
		s.ResetPose();
		s.SetMode(.Animate, error);
		Succeeds(s.AimBone("reach", .(50, 80), error), error, "aim in animation mode");
		Check(Near(Key(s, .Rotation, "reach", 0).value.x, 90) && s.UndoCount == 1, "the drag is keyed");
		s.SetMode(.Pose, error);
	}

	static void Keys(Motion2DEditorSession s)
	{
		let error = scope String();
		s.Undo();
		s.Redo();
		Succeeds(s.Save(error), error, "save before keys");
		s.Close();
		Succeeds(s.New("Assets/keys.tmotion2d", 4, .Once, error), error, "new motion for keys");
		s.SetMode(.Animate, error);
		for (int i < 3)
		{
			s.Scrub(i * 0.5f);
			s.SetBone("upper", .Rotation, .(i * 10, 0), error);
		}
		s.Scrub(0.5f);
		s.SetBone("root", .Position, .(3, 4), error);

		Check(!s.DeleteSelected(error) && !s.Copy(error) && !s.Paste(0, error), "keys must be selected or copied");
		Check(!s.SelectKey(.Rotation, "upper", 0.25f, false, error), "no key there");
		Succeeds(s.SelectKey(.Rotation, "upper", 0.5f, false, error), error, "select");
		Succeeds(s.SelectKey(.Position, "root", 0.5f, true, error), error, "select another");
		s.SelectKey(.Position, "root", 0.5f, true, error);
		Check(s.selection.Count == 2 && s.IsSelected(.Rotation, "upper", 0.5f), "two keys are selected once");
		s.SelectRange(0.5f, 1);
		Check(s.selection.Count == 3, "a range");
		s.SelectAll();
		Check(s.selection.Count == 4, "all");

		s.SelectRange(0.5f, 1);
		Succeeds(s.Copy(error), error, "copy");
		Check(s.ClipboardCount == 3, "copied");
		let steps = s.UndoCount;
		Succeeds(s.Paste(2, error), error, "paste");
		Check(s.UndoCount == steps + 1 && Key(s, .Rotation, "upper", 2).value.x == 10 && Key(s, .Rotation, "upper", 2.5f).value.x == 20 &&
			Key(s, .Position, "root", 2) != null, "keys land from the paste time, in one step");
		Check(s.selection.Count == 3 && s.IsSelected(.Rotation, "upper", 2.5f), "the pasted keys are selected");

		var before = s.motion.ToText(.. scope .());
		Refuses(s, s.Paste(3.8f, error), error, "pasting past the end", before);
		Refuses(s, s.Paste(-1, error), error, "pasting before the start", before);
		Check(s.selection.Count == 3 && s.IsSelected(.Rotation, "upper", 2.5f), "a refused paste keeps the selection");

		s.SelectKey(.Rotation, "upper", 0, false, error);
		s.Copy(error);
		Succeeds(s.Paste(2.5f, error), error, "paste over a key");
		Check(s.motion.FindTrack(.Rotation, "upper").keys.Count == 5 && Key(s, .Rotation, "upper", 2.5f).value.x == 0, "it replaces the key");

		s.SelectRange(2, 2.5f);
		before = s.motion.ToText(.. scope .());
		let order = steps + 2;
		Succeeds(s.ShiftSelected(0, error), error, "shift by nothing");
		Check(s.motion.ToText(.. scope .()) == before && s.UndoCount == order, "no step");
		Succeeds(s.ShiftSelected(0.5f, error), error, "shift later");
		Check(Key(s, .Rotation, "upper", 2) == null && Key(s, .Rotation, "upper", 2.5f).value.x == 10 && Key(s, .Rotation, "upper", 3).value.x == 0 &&
			Key(s, .Position, "root", 2.5f) != null, "keys move together");
		Check(s.IsSelected(.Rotation, "upper", 3), "the selection follows");
		before = s.motion.ToText(.. scope .());
		Refuses(s, s.ShiftSelected(2, error), error, "shifting past the end", before);
		Check(s.selection.Count == 3 && s.IsSelected(.Rotation, "upper", 3), "a refused shift keeps the selection");
		Check(s.Undo() && Key(s, .Rotation, "upper", 2) != null && s.selection.Count == 1, "undo drops selected keys that are gone");
		s.Redo();

		s.SelectKey(.Rotation, "upper", 0, false, error);
		Succeeds(s.SetCurve(.Bezier, 0.5f, 0, 0.5f, 1, error), error, "bezier");
		let track = s.motion.FindTrack(.Rotation, "upper");
		Check(Near(track.Sample(0.25f).x, 5) && track.Sample(0.1f).x < 2, "the curve eases");
		before = s.motion.ToText(.. scope .());
		Refuses(s, s.SetCurve(.Bezier, 2, 0, 0.5f, 1, error), error, "a curve with x outside 0 to 1", before);
		Succeeds(s.SetCurve(.Stepped, 1, 1, 1, 1, error), error, "stepped");
		Check(s.motion.FindTrack(.Rotation, "upper").Sample(0.4f).x == 0 && Key(s, .Rotation, "upper", 0).x1 == 0, "stepped holds");
		s.Scrub(0.25f);
		s.SetBone("upper", .Rotation, .(7, 0), error);
		Check(Key(s, .Rotation, "upper", 0.25f).curve == .Stepped, "a key inside a stepped span steps too");
		Succeeds(s.SetValue(.(33, 99), error), error, "set a value");
		Check(Key(s, .Rotation, "upper", 0).value.x == 33 && Key(s, .Rotation, "upper", 0).value.y == 0, "a rotation keeps one number");

		s.Scrub(1);
		s.SetAttachment("back", "star", error);
		s.SelectKey(.Attachment, "back", 1, false, error);
		before = s.motion.ToText(.. scope .());
		Refuses(s, s.SetCurve(.Stepped, 0, 0, 0, 0, error), error, "a curve on an attachment key", before);
		Refuses(s, s.SetValue(.(1, 1), error), error, "a number on an attachment key", before);
		s.SelectKey(.Rotation, "upper", 0, true, error);
		Refuses(s, s.SetCurve(.Bezier, 0, 0, 1, 1, error), error, "a mixed selection with an attachment key", before);

		s.SelectKey(.Attachment, "back", 1, false, error);
		Succeeds(s.Cut(error), error, "cut");
		Check(s.motion.FindTrack(.Attachment, "back") == null && s.ClipboardCount == 1 && s.selection.IsEmpty, "an empty track goes");
		Succeeds(s.Paste(4, error), error, "paste at the end");
		Check(Key(s, .Attachment, "back", 4).attachment == "star", "the attachment is pasted");
		Succeeds(s.RemoveTrack(.Position, "root", error), error, "remove a track");
		Check(!s.RemoveTrack(.Position, "root", error) && s.motion.FindTrack(.Position, "root") == null, "it is gone");

		// The clipboard crosses motions.
		s.SelectRange(0, 0.5f);
		let count = s.selection.Count;
		s.Copy(error);
		Succeeds(s.Save(error), error, "save keys");
		Succeeds(s.New("Assets/second.tmotion2d", 1, .Loop, error), error, "a second motion");
		Succeeds(s.Paste(0, error), error, "paste into it");
		Check(Motion2DEditorSession.KeyCount(s.motion) == count && Near(Key(s, .Rotation, "upper", 0).value.x, 33), "the keys came over");
		Succeeds(s.Save(error), error, "save the second");

		// Poses.
		s.Scrub(0);
		s.SetBone("root", .Position, .(8, 9), error);
		Succeeds(s.CopyPose(error), error, "copy a pose");
		s.Scrub(0.75f);
		s.SetBone("root", .Position, .(0, 0), error);
		s.SetBone("upper", .Rotation, .(0, 0), error);
		var undo = s.UndoCount;
		Succeeds(s.PastePose(StringView[1]("root"), error), error, "paste one bone");
		Check(s.UndoCount == undo + 1 && Near(Key(s, .Position, "root", 0.75f).value, 8, 9) && Key(s, .Rotation, "upper", 0.75f).value.x == 0, "only that bone");
		Succeeds(s.PastePose(default, error), error, "paste the pose");
		Check(Near(Key(s, .Rotation, "upper", 0.75f).value.x, 33) && Key(s, .Position, "lower", 0.75f) == null, "only what differs is keyed");
		Check(!s.PastePose(StringView[1]("none"), error), "an unknown bone");
		s.SetMode(.Pose, error);
		s.Scrub(0.5f);
		undo = s.UndoCount;
		s.SetBone("upper", .Rotation, .(1, 0), error);
		Succeeds(s.PastePose(default, error), error, "paste in pose mode");
		Check(s.UndoCount == undo && s.PendingCount > 0, "it is held");
		s.ResetPose();
	}

	static void Settings(Motion2DEditorSession s)
	{
		let error = scope String();
		var before = s.motion.ToText(.. scope .());
		Refuses(s, s.SetLength(0.5f, error), error, "a length that would cut keys off", before);
		Refuses(s, s.SetLength(float.NaN, error), error, "a length that is not a number", before);
		Succeeds(s.SetLength(3, error), error, "longer");
		Succeeds(s.SetLoop(.PingPong, error), error, "loop mode");
		Succeeds(s.AddEvent(0, "start", 1, error), error, "event at the start");
		Succeeds(s.AddEvent(1.5f, "step", 2, error), error, "event");
		before = s.motion.ToText(.. scope .());
		Refuses(s, s.AddEvent(5, "late", 0, error), error, "an event outside the motion", before);
		Refuses(s, s.AddEvent(1, "a\"b", 0, error), error, "an event name with a quote", before);
		Refuses(s, s.SetEvent(2, 1, "x", 0, error), error, "no such event", before);
		Refuses(s, s.RemoveEvent(-1, error), error, "removing no event", before);
		Succeeds(s.SetEvent(1, 2, "stride", 3, error), error, "change an event");
		Check(s.motion.events[1].time == 2 && s.motion.events[1].name == "stride" && s.motion.events[1].value == 3, "changed");
		Succeeds(s.RemoveEvent(1, error), error, "remove an event");
		Check(s.motion.events.Count == 1 && s.Undo() && s.motion.events.Count == 2, "and undo it");
		s.Scrub(3);
		for (int i < 5)
			s.Undo();
		Check(s.motion.length == 1 && s.Time == 1, "the playhead stays inside a shorter motion");
		while (s.Redo()) {}
		for (int i < Motion2DEditorSession.MaxUndo + 10)
			s.SetLength(3 + (i % 2), error);
		Check(s.UndoCount == Motion2DEditorSession.MaxUndo, "undo is bounded");
		s.SetLength(3, error);
		// A drag is one step, however many commands it makes.
		s.Undo();
		var length = s.motion.length;
		var steps = s.UndoCount;
		s.BeginGesture();
		s.SetLength(5, error);
		s.SetLength(6, error);
		s.SetLength(7, error);
		s.EndGesture();
		Check(s.UndoCount == Math.Min(steps + 1, Motion2DEditorSession.MaxUndo) && s.motion.length == 7, "a gesture is one step");
		Check(s.Undo() && s.motion.length == length, "undone whole");
		steps = s.UndoCount;
		s.BeginGesture();
		s.EndGesture();
		Check(s.UndoCount == steps, "an empty gesture leaves no step");
		s.SetLength(3, error);
		Succeeds(s.Save(error), error, "save settings");
	}

	/// Copy-dragging keys, stepping between them, and posing a rig that is not saved.
	static void Editing()
	{
		let s = scope Motion2DEditorSession();
		let error = scope String();
		Succeeds(s.UseRig("Assets/unsaved.trig2d", Hero, "", error), error, "pose an unsaved rig");
		Check(s.Rig != null && s.rigPath == "Assets/unsaved.trig2d", "it is open");
		let rig = s.Rig;
		Check(!s.UseRig("Assets/unsaved.trig2d", "nonsense", "", error) && s.Rig == rig, "a broken text leaves it");
		s.New("Assets/drag.tmotion2d", 2, .Loop, error);
		s.SetMode(.Animate, error);
		for (let time in float[?](0.5f, 1))
		{
			s.Scrub(time);
			s.SetBone("upper", .Rotation, .(time, 0), error);
		}
		s.SelectRange(0.5f, 1);
		Check(s.SelectionSpan(let from, let to) && Near(from, 0.5f) && Near(to, 1), "the selection's span");
		Succeeds(s.ShiftSelected(0.75f, error, true), error, "drag a copy");
		Check(Key(s, .Rotation, "upper", 0.5f) != null && Near(Key(s, .Rotation, "upper", 1.25f).value.x, 0.5f) && Key(s, .Rotation, "upper", 1.75f) != null,
			"the keys stay and copies land");
		s.Scrub(1);
		Check(Near(s.NextKeyTime(-1), 0.5f) && Near(s.NextKeyTime(1), 1.25f), "the keys beside the playhead");
		s.Scrub(0.5f);
		Check(Near(s.NextKeyTime(-1), 0), "then the start");
		s.Scrub(1.75f);
		Check(Near(s.NextKeyTime(1), 2), "and the end");
	}

	static void Preview(Motion2DEditorSession s)
	{
		let error = scope String();
		s.Close();
		Succeeds(s.New("Assets/preview.tmotion2d", 1, .Loop, error), error, "new motion for preview");
		s.SetMode(.Animate, error);
		s.SetBone("upper", .Rotation, .(0, 0), error);
		s.Scrub(1);
		s.SetBone("upper", .Rotation, .(100, 0), error);
		s.AddEvent(0, "start", 0, error);
		s.AddEvent(0.5f, "half", 0, error);
		s.SetMode(.Pose, error);
		s.Rewind();

		Succeeds(s.Play(error), error, "play");
		Check(s.IsPlaying && Logged(s.fired, "start 0"), "the start fires");
		s.Advance(0.6);
		Check(Near(s.Time, 0.6f) && Logged(s.fired, "start 0|half 0"), "events pass");
		s.Advance(0.6);
		Check(Near(s.Time, 0.2f) && s.FiredCount == 3 && s.IsPlaying, "the motion loops");
		s.Pause();
		s.Advance(1);
		Check(!s.IsPlaying && Near(s.Time, 0.2f), "paused");
		s.Scrub(0.9f);
		Check(s.FiredCount == 3, "scrubbing fires nothing");
		s.Rewind();
		Check(s.Time == 0 && s.FiredCount == 0 && s.fired.IsEmpty, "rewind");

		s.previewSpeed = 2;
		s.Play(error);
		s.Advance(0.25);
		Check(Near(s.Time, 0.5f), "speed");
		s.previewSpeed = 1;
		s.Rewind();
		s.Play(error);
		for (int i < 250)
			s.Advance(0.01);
		let stepped = s.FiredCount;
		let steppedTime = s.Time;
		s.Rewind();
		s.Play(error);
		s.Advance(2.5);
		Check(s.FiredCount == stepped && stepped == 6 && Near(s.Time, steppedTime), "update size does not matter");

		s.previewLoop = .Once;
		s.Rewind();
		s.Play(error);
		s.Advance(3);
		Check(s.IsFinished && !s.IsPlaying && s.Time == 1 && s.motion.loop == .Loop, "a once preview finishes without changing the motion");
		s.Play(error);
		Check(s.IsPlaying && s.Time == 0, "play again starts over");
		s.previewLoop = .PingPong;
		s.Rewind();
		s.Play(error);
		s.Advance(1.25);
		Check(Near(s.Time, 0.75f), "ping-pong comes back");
		s.previewLoop = null;
		for (int i < 200)
		{
			s.Advance(0.5);
		}
		Check(s.fired.Count == Motion2DEditorSession.MaxLog && s.FiredCount > Motion2DEditorSession.MaxLog, "the log is bounded");
		s.Scrub(0.25f);
		s.SetBone("upper", .Rotation, .(5, 0), error);
		s.Scrub(0.25f);
		Check(!s.Play(error), "no preview over held changes");
		s.ResetPose();
		s.Play(error);
		s.SetBone("upper", .Rotation, .(5, 0), error);
		Check(!s.IsPlaying, "posing stops the preview");
		s.ResetPose();
		Succeeds(s.Save(error), error, "save preview");
	}

	static bool Ghosts(Motion2DEditorSession s, params Span<float> expected)
	{
		let ghosts = scope List<Motion2DGhost>();
		s.Ghosts(ghosts);
		// Pairs of offset and time.
		if (ghosts.Count * 2 != expected.Length)
			return false;
		for (int i < ghosts.Count)
			if (ghosts[i].offset != (int32)expected[i * 2] || !Near(ghosts[i].time, expected[i * 2 + 1]))
				return false;
		return true;
	}

	static void Onion(Motion2DEditorSession s)
	{
		let error = scope String();
		s.Scrub(0.1f);
		Check(Ghosts(s), "onion skin starts off");
		Check(!s.SetOnion(-1, 0, 0.1f, error) && !s.SetOnion(0, 9, 0.1f, error) && !s.SetOnion(1, 1, 0, error) && s.OnionBefore == 0, "bad onion settings");
		Succeeds(s.SetOnion(2, 1, 0.25f, error), error, "onion skin");
		Check(Ghosts(s, -2, 0.6f, -1, 0.85f, 1, 0.35f), "a looping motion wraps, farthest first");
		s.previewLoop = .Once;
		Check(Ghosts(s, 1, 0.35f), "a once motion has no ghosts outside it");
		s.previewLoop = .PingPong;
		Check(Ghosts(s, -2, 0.4f, -1, 0.15f, 1, 0.35f), "ping-pong turns at the ends");
		s.Rewind();
		s.Play(error);
		s.Advance(1.8);
		Check(Near(s.Time, 0.2f) && Ghosts(s, -2, 0.7f, -1, 0.45f, 1, 0.05f), "on the way back the ghosts follow the playback");
		s.Pause();
		Check(Ghosts(s, -2, 0.7f, -1, 0.45f, 1, 0.05f), "and stay so when paused");
		s.previewLoop = null;
		let pose = scope Rig2DPose();
		s.SetWeight("arm", 0, error);
		s.SetBone("upper", .Rotation, .(-45, 0), error);
		Check(s.Evaluate(0.35f, pose, false, false) && Near(pose.local[1].rotation, 35), "ghosts show the motion without held changes");
		s.ResetPose();
		s.SetOnion(0, 0, 0.25f, error);
		Check(Ghosts(s), "off again");
	}

	static void Scripts()
	{
		let script = scope Motion2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ran = script.Run(
			"""
			# a wave
			rig "Assets/hero.trig2d" "gold"
			skin ""
			new "Assets/scripted.tmotion2d" 1 once
			weight "arm" 0
			key
			mode animate
			bone "upper" rotation 0
			scrub 1
			aim "upper" 0 90
			select 0 rotation "upper"
			curve bezier 0.5 0 0.5 1
			select-add 1 rotation "upper"
			copy
			sample rotation "upper" 0 1 3
			event 0.5 "mid" 4
			event-set 0 0.5 "middle" 4
			event 1 "end"
			event-remove 1
			mode pose
			move-bone "root" 3 4
			bone "root" scale 1 1
			reset "root"
			target "arm" 20 30
			reset
			pick 0 25 5
			slot "back" "star"
			order "back" 1
			key
			key rotation "upper"
			pose 1
			length 2
			paste 0.5
			shift 0.5
			cut
			select-range 0 2
			select-all
			select-none
			undo
			redo
			copy-pose
			paste-pose "upper"
			reset
			loop loop
			preview-loop pingpong
			preview-loop motion
			speed 1
			onion 1 1 0.5
			scrub 0
			play
			advance 0.6
			pause
			events
			ghosts
			show
			pose
			list
			rewind
			remove-track order
			select 0 weight "arm"
			delete
			save
			close
			open "Assets/scripted.tmotion2d"
			""", output, error);
		Succeeds(ran, error, "a script runs");
		let joined = scope String();
		for (let row in output) { joined.Append(row); joined.Append('\n'); }
		Check(joined.Contains("sample time 0.5 45\n") && joined.Contains("pick \"upper\"\n") && joined.Contains("fired middle 4\n"), "samples, picking and events print");
		Check(joined.Contains("ghost -1 time 0.1\n") && joined.Contains("ghost 1 time 1.1\n"), "ghosts print");
		Check(joined.Contains("motion \"Assets/scripted.tmotion2d\" loop Loop length 2") && joined.Contains("track rotation \"upper\"\n"), "the motion lists");
		Check(joined.Contains("bone \"lower\" local 50 0 rotation 0 scale 1 1 at 0 50\n") && joined.Contains("order \"front\"=\"plate\" \"back\"=\"star\"\n"), "poses print");

		for (let bad in StringView[?]("bone \"upper\" weight 1", "key nothing", "curve wavy", "mode edit", "scrub x", "sample order 0 1 3",
			"new \"Assets/x.tmotion2d\" 1 twice", "onion 1", "frobnicate", "open \"unterminated", "save now"))
			Check(!script.Execute(bad, output, error) && !error.IsEmpty, scope $"refused command: {bad}");
		Check(!script.Run("scrub 0\n\nlength 0\nloop once", output, error) && error.StartsWith("line 3:") && script.session.motion.loop == .Loop, "a failure stops at its line");
		Check(!script.Run("loop once", output, error) && error.Contains("unsaved"), "a script must save");
		Check(!script.Execute("close", output, error), "close keeps unsaved changes");
		Check(!script.Run("save\nbone \"upper\" rotation 3", output, error) && error.Contains("unkeyed"), "a script must key or reset");
		Check(script.Run("reset", output, error), "reset ends it");
	}

	/// What the editor saved loads and cooks as the runtime reads it.
	static void Saved()
	{
		let error = scope String();
		for (let name in StringView[?]("walk", "handles", "keys", "second", "preview", "scripted"))
		{
			let path = Assets.ResolvePath(scope $"Assets/{name}.tmotion2d", .. scope .());
			let motion = scope Motion2D();
			Succeeds(motion.Load(path, error), error, scope $"load {name}");
			let text = scope String();
			File.ReadAllText(path, text).IgnoreError();
			Check(motion.ToText(.. scope .()) == text, scope $"{name} is written deterministically");
			Succeeds(Motion2D.Cook(path, error), error, scope $"cook {name}");
		}
	}

	public static int Run()
	{
		sChecks = sFailed = 0;
		let folder = scope String();
		Path.GetTempPath(folder);
		folder.AppendF("/tallow-d11a-editor-{}", Guid.Create());
		Directory.CreateDirectory(scope $"{folder}/Assets").IgnoreError();
		let oldProject = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();

		let ready = AtomicFile.Write(Assets.ResolvePath(HeroFile, .. scope .()), Hero, "rig");
		Check(ready, "inputs");
		if (ready)
		{
			let session = scope Motion2DEditorSession();
			Files(session);
			Posing(session);
			Handles(session);
			Keys(session);
			Settings(session);
			Preview(session);
			Onion(session);
			session.Save(scope .());
			Editing();
			Scripts();
			Saved();
		}

		Assets.ProjectPath.Set(oldProject);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D11a motion editor {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed == 0 ? 0 : 1;
	}
}
