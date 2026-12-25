using System;
using System.Collections;

namespace Tallow;

/// Pose: changes are held over the motion until keyed. Animate: every change is keyed at the playhead.
enum Motion2DEditorMode { Pose, Animate }

/// A key by its track and time, so a selection holds across undo and track changes.
class Motion2DKeyRef
{
	public Motion2DTrackKind kind;
	public String name = new .() ~ delete _;
	public float time;

	public this(Motion2DTrackKind kind, StringView name, float time) { this.kind = kind; this.name.Set(name); this.time = time; }
}

/// A pose to draw faintly around the playhead: `offset` steps from it, at `time` in the motion.
struct Motion2DGhost
{
	public int32 offset;
	public float time;
}

/// D11a: the 2D skeletal animation editor's state and commands without UI: one rig, one `.tmotion2d` of the loaded
/// project, pose and animation modes, key editing, copy and paste, onion skin times, a loop preview and the rig-space
/// picking and dragging a viewport needs. Scripts (`Motion2DEditorScript.bf`) and `--motion2d-editor-test` drive it
/// headless. See docs/2d-suite/evidence/d11a/editor.md.
///
/// File names are relative to the project (a full path inside it is also taken). Every motion change is one undo step;
/// pose changes not yet keyed are not part of undo. Nothing is written until `Save`.
class Motion2DEditorSession
{
	public const int MaxUndo = 64;
	/// Undo snapshots are whole motion texts; the oldest go when they pass this.
	public const int MaxUndoBytes = 32 * 1024 * 1024;
	/// Keys closer than this in seconds are the same key to the editor.
	public const float KeyTolerance = 0.0005f;
	public const int MaxGhosts = 8;
	public const int MaxLog = 64;

	public Motion2D motion = new .() ~ delete _;
	/// The `.tmotion2d`, relative to the project; empty when no motion is open.
	public String path = new .() ~ delete _;
	/// The session's own copy of the rig posed; null without one.
	public Rig2D Rig => mRig;
	public String rigPath = new .() ~ delete _;
	/// The skin shown; empty shows the default skin.
	public String skin = new .() ~ delete _;
	public List<Motion2DKeyRef> selection = new .() ~ DeleteContainerAndItems!(_);
	/// The last command's message or problem.
	public String status = new .() ~ delete _;
	/// Events the preview passed, newest last, as `name value`.
	public List<String> fired = new .() ~ DeleteContainerAndItems!(_);
	public int FiredCount { get; private set; }

	public Motion2DEditorMode Mode { get; private set; }
	/// The playhead: seconds into the motion.
	public float Time { get; private set; }
	public bool IsPlaying { get; private set; }
	public float previewSpeed = 1;
	/// How the preview repeats in place of the motion's own loop mode.
	public Animation2DLoop? previewLoop;
	/// Onion skin: how many ghosts before and after the playhead, and the seconds between them.
	public int32 OnionBefore { get; private set; }
	public int32 OnionAfter { get; private set; }
	public float OnionStep { get; private set; } = 0.1f;

	/// Changes with every motion change; a window refills its fields from it.
	public int Revision { get; private set; }

	Rig2D mRig ~ delete _;
	/// The pose changes not keyed: a motion holding one key per changed channel.
	Motion2D mPending = new .() ~ delete _;
	/// Copied keys, with times from the earliest of them.
	Motion2D mClipboard = new .() ~ delete _;
	/// Copied bone transforms, by bone name.
	Motion2D mPoseClipboard = new .() ~ delete _;
	double mElapsed;
	bool mEntered;
	List<String> mUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mRedo = new .() ~ DeleteContainerAndItems!(_);
	/// The text of the motion on disk; empty when it was never saved.
	String mSaved = new .() ~ delete _;
	bool mDirty;
	Rig2DPose mScratch = new .() ~ delete _;

	public int UndoCount => mUndo.Count;
	public int RedoCount => mRedo.Count;
	public bool IsOpen => !path.IsEmpty;
	public bool IsDirty => mDirty;
	/// Channels posed but not keyed.
	public int PendingCount => mPending.tracks.Count;
	public int ClipboardCount => KeyCount(mClipboard);
	public Animation2DLoop PreviewMode => previewLoop ?? motion.loop;
	public bool IsFinished => mEntered && PreviewMode == .Once && mElapsed >= motion.length - Animation2DCursor.Epsilon;

	public static int KeyCount(Motion2D of)
	{
		int count = 0;
		for (let track in of.tracks)
			count += track.keys.Count;
		return count;
	}

	// ---- helpers ----

	bool Fail(String error, StringView message)
	{
		error.Set(message);
		status.Set(message);
		return false;
	}

	bool Report(bool ok, String error)
	{
		if (!ok) status.Set(error);
		return ok;
	}

	bool RequireOpen(String error) => IsOpen || Fail(error, "Open or create a 2D motion first.");

	bool RequireSaved(String error) => !mDirty || Fail(error, "The open motion has unsaved changes; save or close it first.");

	bool RequireRig(String error) => Rig != null || Fail(error, "Open a 2D rig first.");

	bool AssetName(StringView file, StringView type, String outName, String error)
	{
		let name = scope String();
		if (System.IO.Path.IsPathRooted(file))
			Assets.MakeRelative(file, name);
		else
			name.Set(file);
		name.Replace('\\', '/');
		if (!SpriteSheet.IsValidSource(name) || System.IO.Path.IsPathRooted(name))
			return Fail(error, scope $"'{file}' is not a file inside the project.");
		if (!name.EndsWith(type, .OrdinalIgnoreCase))
			return Fail(error, scope $"'{file}' is not a {type} file.");
		outName.Set(name);
		return true;
	}

	static bool SameTime(float a, float b) => Math.Abs(a - b) <= KeyTolerance;

	static Motion2DKey FindKey(Motion2DTrack track, float time)
	{
		if (track != null)
			for (let key in track.keys)
				if (SameTime(key.time, time))
					return key;
		return null;
	}

	static Motion2DTrack Ensure(Motion2D into, Motion2DTrackKind kind, StringView name)
	{
		var track = into.FindTrack(kind, name);
		if (track == null)
		{
			track = new Motion2DTrack();
			track.kind = kind;
			track.name.Set(name);
			into.tracks.Add(track);
		}
		return track;
	}

	static void CopyKey(Motion2DKey from, Motion2DKey to)
	{
		to.time = from.time;
		to.value = from.value;
		to.curve = from.curve;
		to.x1 = from.x1; to.y1 = from.y1; to.x2 = from.x2; to.y2 = from.y2;
		to.attachment.Set(from.attachment);
		ClearAndDeleteItems!(to.moves);
		CopyMoves(from, to);
	}

	static void AddMove(Motion2DKey key, StringView slot, int32 index)
	{
		// A second move of the slot moved last replaces it.
		if (!key.moves.IsEmpty && key.moves.Back.slot == slot)
		{
			key.moves.Back.index = index;
			return;
		}
		let move = new Motion2DMove();
		move.slot.Set(slot);
		move.index = index;
		key.moves.Add(move);
	}

	/// The track's key at `time`, made in its place when there is none. A new key after a stepped one steps too.
	static Motion2DKey KeyFor(Motion2DTrack track, float time)
	{
		let found = FindKey(track, time);
		if (found != null)
			return found;
		int at = 0;
		while (at < track.keys.Count && track.keys[at].time < time)
			at++;
		let key = new Motion2DKey();
		key.time = time;
		if (at > 0 && track.keys[at - 1].curve == .Stepped)
			key.curve = .Stepped;
		track.keys.Insert(at, key);
		return key;
	}

	/// The key in effect at `time`, or null for a track without keys.
	static Motion2DKey HeldKey(Motion2DTrack track, float time)
	{
		if (track.keys.IsEmpty)
			return null;
		return track.keys[track.KeyAt(time)];
	}

	/// Adds the slot moves of `from` (may be null) to a draw order key.
	static void CopyMoves(Motion2DKey from, Motion2DKey to)
	{
		if (from != null)
			for (let move in from.moves)
				AddMove(to, move.slot, move.index);
	}

	static void DropEmptyTracks(Motion2D from)
	{
		for (int i = from.tracks.Count - 1; i >= 0; i--)
			if (from.tracks[i].keys.IsEmpty)
			{
				delete from.tracks[i];
				from.tracks.RemoveAt(i);
			}
	}

	static void Empty(Motion2D what)
	{
		ClearAndDeleteItems!(what.tracks);
		ClearAndDeleteItems!(what.events);
	}

	/// Drops selected keys that no longer exist.
	void PruneSelection()
	{
		for (int i = selection.Count - 1; i >= 0; i--)
		{
			let item = selection[i];
			if (FindKey(motion.FindTrack(item.kind, item.name), item.time) == null)
			{
				delete item;
				selection.RemoveAt(i);
			}
		}
	}

	void Touch()
	{
		Revision++;
		mDirty = IsOpen && motion.ToText(.. scope .()) != mSaved;
		if (Time > motion.length)
			Scrub(motion.length);
		else if (motion.SampleTime(PreviewMode, mElapsed) != Time)
			mElapsed = Time;
		PruneSelection();
	}

	static void Trim(List<String> steps)
	{
		int bytes = 0;
		for (let step in steps) bytes += step.Length;
		while (steps.Count > 1 && (steps.Count > MaxUndo || bytes > MaxUndoBytes))
		{
			bytes -= steps[0].Length;
			delete steps[0];
			steps.RemoveAt(0);
		}
	}

	bool mGesture, mGestureStep;

	/// D11a4: every change until EndGesture is one undo step (a viewport drag). Undo, redo and file commands end it.
	public void BeginGesture()
	{
		mGesture = true;
		mGestureStep = false;
	}

	public void EndGesture() => mGesture = mGestureStep = false;

	/// Runs a motion command as one undo step. A command that changed nothing leaves no step; one whose result is not a
	/// valid motion is undone and fails.
	bool Edit(String error, delegate bool() command)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let before = motion.ToText(.. scope .());
		if (!command() || !motion.Validate(error))
		{
			motion.Compile(before, scope .());
			return Report(false, error);
		}
		let after = motion.ToText(.. scope .());
		status.Clear();
		// Compiling again rebuilds the event order playback uses.
		if (!motion.Compile(after, error))
		{
			motion.Compile(before, scope .());
			return Report(false, error);
		}
		if (after == before) return true;
		if (!mGestureStep)
		{
			mUndo.Add(new String(before));
			mGestureStep = mGesture;
		}
		ClearAndDeleteItems!(mRedo);
		Trim(mUndo);
		Touch();
		return true;
	}

	bool Step(List<String> from, List<String> to, StringView what)
	{
		EndGesture();
		if (from.IsEmpty) { status.Set(scope $"Nothing to {what}."); return false; }
		let now = motion.ToText(.. new .());
		let target = from.Back;
		let error = scope String();
		if (!motion.Compile(target, error)) { delete now; status.Set(error); return false; }
		from.PopBack();
		delete target;
		to.Add(now);
		status.Clear();
		Touch();
		return true;
	}

	public bool Undo() => Step(mUndo, mRedo, "undo");
	public bool Redo() => Step(mRedo, mUndo, "redo");

	// ---- files ----

	/// Loads the rig to pose. On failure the open rig is unchanged. Unkeyed pose changes are dropped.
	public bool OpenRig(StringView file, StringView skinName, String error)
	{
		error.Clear();
		let name = scope String();
		if (!AssetName(file, ".trig2d", name, error)) return false;
		let loaded = new Rig2D();
		if (!loaded.Load(Assets.ResolvePath(name, .. scope .()), error))
		{
			delete loaded;
			return Report(false, error);
		}
		return Pose(loaded, name, skinName, error);
	}

	/// Poses a rig as it is being edited, saved or not, from its source text. On failure the open rig is unchanged.
	public bool UseRig(StringView file, StringView text, StringView skinName, String error)
	{
		error.Clear();
		let name = scope String();
		if (!AssetName(file, ".trig2d", name, error)) return false;
		let compiled = new Rig2D();
		if (!compiled.Compile(text, error))
		{
			delete compiled;
			return Report(false, error);
		}
		return Pose(compiled, name, skinName, error);
	}

	/// Takes ownership of `loaded`.
	bool Pose(Rig2D loaded, StringView name, StringView skinName, String error)
	{
		if (!skinName.IsEmpty && loaded.FindSkin(skinName) == null)
		{
			delete loaded;
			return Fail(error, scope $"{name} has no skin '{skinName}'.");
		}
		delete mRig;
		mRig = loaded;
		rigPath.Set(name);
		skin.Set(skinName);
		ResetPose();
		status.Set(scope $"Opened {name}.");
		return true;
	}

	public bool SetSkin(StringView name, String error)
	{
		error.Clear();
		if (!RequireRig(error)) return false;
		if (!name.IsEmpty && Rig.FindSkin(name) == null) return Fail(error, scope $"The rig has no skin '{name}'.");
		skin.Set(name);
		return true;
	}

	void Reset(StringView file)
	{
		EndGesture();
		ClearAndDeleteItems!(mUndo);
		ClearAndDeleteItems!(mRedo);
		ClearAndDeleteItems!(selection);
		path.Set(file);
		ResetPose();
		previewLoop = null;
		Rewind();
	}

	/// Closes the motion, dropping unsaved changes. The rig and the clipboard are kept.
	public void Close()
	{
		motion.Compile(scope Motion2D().ToText(.. scope .()), scope .());
		mSaved.Clear();
		Reset("");
		Touch();
		status.Clear();
	}

	/// Starts a motion at a path where there is no file yet; Save writes it.
	public bool New(StringView file, float length, Animation2DLoop loop, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, ".tmotion2d", name, error)) return false;
		if (AssetPack.Exists(Assets.ResolvePath(name, .. scope .()))) return Fail(error, scope $"{name} exists already; open it.");
		if (!(length >= Motion2D.MinLength && length <= Motion2D.MaxLength)) return Fail(error, "A motion's length must be 0.001 to 3600 seconds.");
		Close();
		let text = scope Motion2D();
		text.length = length;
		text.loop = loop;
		if (!motion.Compile(text.ToText(.. scope .()), error)) return Report(false, error);
		path.Set(name);
		Touch();
		status.Set(scope $"New motion {name}.");
		return true;
	}

	/// Opens a `.tmotion2d` source. On failure the open motion is unchanged.
	public bool Open(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, ".tmotion2d", name, error)) return false;
		let source = scope String();
		if (!(AssetPack.ReadAllText(Assets.ResolvePath(name, .. scope .()), source) case .Ok))
			return Fail(error, scope $"Could not read {name}.");
		let loaded = scope Motion2D();
		if (!loaded.Compile(source, error)) return Report(false, error);
		let text = loaded.ToText(.. scope .());
		Close();
		motion.Compile(text, error);
		Reset(name);
		mSaved.Set(text);
		Touch();
		status.Set(scope $"Opened {name}.");
		return true;
	}

	/// Writes the motion's source (comments of a hand-written file are not kept). Unkeyed pose changes are not saved.
	public bool Save(String error)
	{
		error.Clear();
		if (!RequireOpen(error) || !Report(motion.Validate(error), error)) return false;
		let text = motion.ToText(.. scope .());
		if (!AtomicFile.Write(Assets.ResolvePath(path, .. scope .()), text, "2D motion"))
			return Fail(error, scope $"Could not write {path}.");
		mSaved.Set(text);
		SpriteAssets.Invalidate();
		Touch();
		status.Set(scope $"Saved {path}.");
		return true;
	}

	// ---- posing ----

	/// The pose at `time`, as Skeleton2D resolves it: setup, motion, then (with `changes`) the unkeyed changes, then,
	/// with `solve`, the constraints. False without a rig.
	public bool Evaluate(float time, Rig2DPose into, bool changes = true, bool solve = true)
	{
		if (Rig == null)
			return false;
		into.Reset(Rig);
		motion.ApplyPose(Rig, into, time);
		if (changes)
			mPending.ApplyPose(Rig, into, 0);
		motion.ApplyOrder(Rig, into, time);
		if (changes)
			mPending.ApplyOrder(Rig, into, 0);
		if (solve)
			into.Solve(Rig);
		return true;
	}

	/// The attachment a slot shows at `time`, or null.
	public Rig2DAttachment Attachment(int32 slot, float time, bool changes = true)
	{
		if (Rig == null || slot < 0 || slot >= Rig.slots.Count)
			return null;
		let data = Rig.slots[slot];
		StringView name = data.attachment;
		if (motion.AttachmentAt(data.name, time, let keyed))
			name = keyed;
		if (changes && mPending.AttachmentAt(data.name, 0, let posed))
			name = posed;
		return Rig.FindAttachment(Rig.FindSkin(skin), slot, name);
	}

	public bool SetMode(Motion2DEditorMode mode, String error)
	{
		error.Clear();
		if (mode == .Animate && PendingCount > 0)
			return Fail(error, "Key or reset the pose changes before entering animation mode.");
		Mode = mode;
		return true;
	}

	/// Puts a channel's value where the mode says: a key at the playhead, or a change held over the motion.
	bool Change(Motion2DTrackKind kind, StringView name, delegate void(Motion2DKey) write, String error)
	{
		IsPlaying = false;
		if (Mode == .Animate)
			return Edit(error, scope [&] () =>
			{
				let track = Ensure(motion, kind, name);
				let fresh = FindKey(track, Time) == null;
				// A new draw order key starts from the order held there.
				let held = (kind == .Order && fresh) ? HeldKey(track, Time) : null;
				let key = KeyFor(track, Time);
				CopyMoves(held, key);
				write(key);
				return true;
			});
		write(KeyFor(Ensure(mPending, kind, name), 0));
		status.Clear();
		return true;
	}

	int32 Bone(StringView name, String error)
	{
		if (!RequireRig(error)) return -1;
		let bone = Rig.FindBone(name);
		if (bone < 0) Fail(error, scope $"The rig has no bone '{name}'.");
		return bone;
	}

	/// Position, rotation (x only) or scale of a bone, relative to its parent.
	public bool SetBone(StringView name, Motion2DTrackKind channel, Vector2 value, String error)
	{
		error.Clear();
		if (Bone(name, error) < 0) return false;
		if (channel != .Position && channel != .Rotation && channel != .Scale) return Fail(error, "A bone has a position, a rotation and a scale.");
		if (!value.x.IsFinite || !value.y.IsFinite) return Fail(error, "The value is not a number.");
		let set = channel == .Rotation ? Vector2(value.x, 0) : value;
		return Change(channel, name, scope [&] (key) => { key.value = set; }, error);
	}

	/// A point in rig units, in the space of a bone's parent as posed at the playhead.
	bool ToParent(int32 bone, Vector2 point, out Vector2 local, String error)
	{
		local = point;
		if (!Evaluate(Time, mScratch)) return false;
		let parent = Rig.bones[bone].parent;
		if (parent < 0) return true;
		if (!mScratch.world[parent].TryInvert(let inverse))
			return Fail(error, "The bone's parent is scaled flat.");
		local = inverse.Point(point);
		return true;
	}

	/// Moves a bone's origin to a rig-space point (dragging it in a viewport).
	public bool MoveBone(StringView name, Vector2 point, String error)
	{
		error.Clear();
		let bone = Bone(name, error);
		if (bone < 0) return false;
		Vector2 local;
		if (!ToParent(bone, point, out local, error)) return false;
		return SetBone(name, .Position, local, error);
	}

	/// Turns a bone so its +X axis points at a rig-space point, taking the turn nearest its present angle.
	public bool AimBone(StringView name, Vector2 point, String error)
	{
		error.Clear();
		let bone = Bone(name, error);
		if (bone < 0) return false;
		Vector2 target;
		if (!ToParent(bone, point, out target, error)) return false;
		Evaluate(Time, mScratch, true, false);
		let pose = mScratch.local[bone];
		let dx = target.x - pose.x, dy = target.y - pose.y;
		if (!(dx * dx + dy * dy >= 1.0e-12f)) return Fail(error, "Aim at a point away from the bone's origin.");
		var angle = Math.Atan2(dy, dx) * (180 / Math.PI_f);
		if (pose.scaleX < 0)
			angle += 180;
		return SetBone(name, .Rotation, .(pose.rotation + Rig2DPose.Wrap(angle - pose.rotation), 0), error);
	}

	/// The bone nearest a rig-space point within `radius` rig units, as posed at the playhead; -1 for none. A later
	/// bone (a child) wins a tie.
	public int32 PickBone(Vector2 point, float radius)
	{
		if (!Evaluate(Time, mScratch))
			return -1;
		return mScratch.NearestBone(Rig, point, radius);
	}

	bool Constraint(StringView name, bool ikOnly, String error)
	{
		if (!RequireRig(error)) return false;
		let index = Rig.FindConstraint(name);
		if (index < 0 || (ikOnly && Rig.constraints[index].kind != .IK))
			return Fail(error, scope $"The rig has no {(ikOnly ? "IK " : "")}constraint '{name}'.");
		return true;
	}

	public bool SetTarget(StringView constraint, Vector2 point, String error)
	{
		error.Clear();
		if (!Constraint(constraint, true, error)) return false;
		if (!point.x.IsFinite || !point.y.IsFinite) return Fail(error, "The point is not a number.");
		return Change(.Target, constraint, scope [&] (key) => { key.value = point; }, error);
	}

	public bool SetWeight(StringView constraint, float weight, String error)
	{
		error.Clear();
		if (!Constraint(constraint, false, error)) return false;
		if (!(weight >= 0 && weight <= 1)) return Fail(error, "A weight is 0 to 1.");
		return Change(.Weight, constraint, scope [&] (key) => { key.value = .(weight, 0); }, error);
	}

	int32 Slot(StringView name, String error)
	{
		if (!RequireRig(error)) return -1;
		let slot = Rig.FindSlot(name);
		if (slot < 0) Fail(error, scope $"The rig has no slot '{name}'.");
		return slot;
	}

	/// The attachment a slot shows; empty hides it.
	public bool SetAttachment(StringView slotName, StringView attachment, String error)
	{
		error.Clear();
		let slot = Slot(slotName, error);
		if (slot < 0) return false;
		if (!attachment.IsEmpty)
		{
			bool known = false;
			for (let each in Rig.skins)
				known |= each.Find(slot, attachment) != null;
			if (!known) return Fail(error, scope $"No skin has '{attachment}' for slot '{slotName}'.");
		}
		return Change(.Attachment, slotName, scope [&] (key) => { key.attachment.Set(attachment); }, error);
	}

	/// Puts a slot at a place in the draw order (0 draws first).
	public bool MoveSlot(StringView slot, int32 index, String error)
	{
		error.Clear();
		if (Slot(slot, error) < 0) return false;
		if (index < 0 || index >= Rig.slots.Count) return Fail(error, scope $"The draw order has no place {index}.");
		return Change(.Order, "", scope [&] (key) => { AddMove(key, slot, index); }, error);
	}

	/// Drops every unkeyed pose change.
	public void ResetPose() => Empty(mPending);

	/// Drops a bone's unkeyed changes.
	public bool ResetBone(StringView name, String error)
	{
		error.Clear();
		if (Bone(name, error) < 0) return false;
		for (let kind in Motion2DTrackKind[3](.Position, .Rotation, .Scale))
		{
			let track = mPending.FindTrack(kind, name);
			if (track != null)
			{
				mPending.tracks.Remove(track);
				delete track;
			}
		}
		return true;
	}

	// ---- keys ----

	/// Keys every unkeyed pose change at the playhead, as one step.
	public bool KeyPose(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (PendingCount == 0) return Fail(error, "There are no pose changes to key.");
		let ok = Edit(error, scope [&] () =>
		{
			for (let change in mPending.tracks)
			{
				let from = change.keys[0];
				let track = Ensure(motion, change.kind, change.name);
				if (change.kind == .Order)
				{
					let held = FindKey(track, Time) == null ? HeldKey(track, Time) : null;
					let key = KeyFor(track, Time);
					CopyMoves(held, key);
					CopyMoves(from, key);
					continue;
				}
				let key = KeyFor(track, Time);
				if (change.kind == .Attachment)
					key.attachment.Set(from.attachment);
				else
					key.value = from.value;
			}
			return true;
		});
		if (ok)
			ResetPose();
		return ok;
	}

	/// Keys what one channel shows at the playhead, dropping its unkeyed change.
	public bool KeyChannel(Motion2DTrackKind kind, StringView name, String error)
	{
		error.Clear();
		if (!RequireOpen(error) || !RequireRig(error)) return false;
		Vector2 value = default;
		let attachment = scope String();
		Motion2DKey order = scope .();
		switch (kind)
		{
		case .Position, .Rotation, .Scale:
			let bone = Bone(name, error);
			if (bone < 0) return false;
			Evaluate(Time, mScratch, true, false);
			let pose = mScratch.local[bone];
			value = kind == .Position ? .(pose.x, pose.y) : (kind == .Rotation ? .(pose.rotation, 0) : .(pose.scaleX, pose.scaleY));
		case .Weight, .Target:
			if (!Constraint(name, kind == .Target, error)) return false;
			Evaluate(Time, mScratch);
			let index = Rig.FindConstraint(name);
			if (kind == .Weight)
				value = .(mScratch.weights[index], 0);
			else
			{
				// Without a keyed point the constraint reaches for its target bone.
				let target = mScratch.world[Rig.constraints[index].target];
				value = mScratch.targets[index] ?? Vector2(target.tx, target.ty);
			}
		case .Attachment:
			let slot = Slot(name, error);
			if (slot < 0) return false;
			attachment.Set(Rig.slots[slot].attachment);
			if (motion.AttachmentAt(name, Time, let keyed))
				attachment.Set(keyed);
			if (mPending.AttachmentAt(name, 0, let posed))
				attachment.Set(posed);
		case .Order:
			for (let source in Motion2D[2](motion, mPending))
			{
				let track = source.FindTrack(.Order, "");
				if (track != null)
					CopyMoves(HeldKey(track, source == motion ? Time : 0), order);
			}
		}
		let channel = kind == .Order ? "" : name;
		let ok = Edit(error, scope [&] () =>
		{
			let key = KeyFor(Ensure(motion, kind, channel), Time);
			key.value = value;
			key.attachment.Set(attachment);
			ClearAndDeleteItems!(key.moves);
			CopyMoves(order, key);
			return true;
		});
		let pending = ok ? mPending.FindTrack(kind, channel) : null;
		if (pending != null)
		{
			mPending.tracks.Remove(pending);
			delete pending;
		}
		return ok;
	}

	public bool IsSelected(Motion2DTrackKind kind, StringView name, float time)
	{
		for (let item in selection)
			if (item.kind == kind && item.name == name && SameTime(item.time, time))
				return true;
		return false;
	}

	public void ClearSelection() => ClearAndDeleteItems!(selection);

	void AddSelected(Motion2DTrack track, Motion2DKey key)
	{
		if (!IsSelected(track.kind, track.name, key.time))
			selection.Add(new .(track.kind, track.name, key.time));
	}

	/// Picks a key; with `add`, beside those picked.
	public bool SelectKey(Motion2DTrackKind kind, StringView name, float time, bool add, String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let track = motion.FindTrack(kind, name);
		let key = FindKey(track, time);
		if (key == null) return Fail(error, scope $"The track has no key at {time}.");
		if (!add) ClearSelection();
		AddSelected(track, key);
		return true;
	}

	/// Picks every key from `from` to `to` seconds, in all tracks.
	public void SelectRange(float from, float to)
	{
		ClearSelection();
		for (let track in motion.tracks)
			for (let key in track.keys)
				if (key.time >= from - KeyTolerance && key.time <= to + KeyTolerance)
					AddSelected(track, key);
	}

	public void SelectAll() => SelectRange(0, motion.length);

	bool RequireSelection(String error) => RequireOpen(error) && (!selection.IsEmpty || Fail(error, "Select keys first."));

	/// With `dropEmpty` off, tracks left without keys stay (for a caller that puts keys back).
	void RemoveSelected(bool dropEmpty)
	{
		for (let item in selection)
		{
			let track = motion.FindTrack(item.kind, item.name);
			let key = FindKey(track, item.time);
			if (key != null)
			{
				track.keys.Remove(key);
				delete key;
			}
		}
		if (dropEmpty)
			DropEmptyTracks(motion);
	}

	public bool DeleteSelected(String error)
	{
		error.Clear();
		if (!RequireSelection(error)) return false;
		return Edit(error, scope [&] () => { RemoveSelected(true); return true; });
	}

	/// Removes a whole track.
	public bool RemoveTrack(Motion2DTrackKind kind, StringView name, String error) => Edit(error, scope [&] () =>
	{
		let track = motion.FindTrack(kind, name);
		if (track == null) return Fail(error, "The motion has no such track.");
		motion.tracks.Remove(track);
		delete track;
		return true;
	});

	/// The earliest selected time.
	float SelectionStart()
	{
		float start = float.MaxValue;
		for (let item in selection)
			start = Math.Min(start, item.time);
		return start;
	}

	/// The first and last selected times; false without a selection.
	public bool SelectionSpan(out float from, out float to)
	{
		from = selection.IsEmpty ? 0 : SelectionStart();
		to = from;
		for (let item in selection) to = Math.Max(to, item.time);
		return !selection.IsEmpty;
	}

	/// The nearest key time before (-1) or after (1) the playhead, in any track; the motion's end when there is none.
	public float NextKeyTime(int direction)
	{
		float best = direction < 0 ? 0 : motion.length;
		for (let track in motion.tracks)
			for (let key in track.keys)
				if (direction < 0 ? key.time < Time - KeyTolerance : key.time > Time + KeyTolerance)
					best = direction < 0 ? Math.Max(best, key.time) : Math.Min(best, key.time);
		return best;
	}

	void CopyKeys(Motion2D into, float start)
	{
		Empty(into);
		for (let track in motion.tracks)
			for (let key in track.keys)
				if (IsSelected(track.kind, track.name, key.time))
				{
					let copy = new Motion2DKey();
					CopyKey(key, copy);
					copy.time = key.time - start;
					Ensure(into, track.kind, track.name).keys.Add(copy);
				}
	}

	public bool Copy(String error)
	{
		error.Clear();
		if (!RequireSelection(error)) return false;
		CopyKeys(mClipboard, SelectionStart());
		status.Set(scope $"Copied {ClipboardCount} keys.");
		return true;
	}

	public bool Cut(String error) => Copy(error) && DeleteSelected(error);

	/// Puts `from`'s keys at `at` seconds, replacing keys already there, and selects them.
	bool Place(Motion2D from, float at, String error)
	{
		for (let source in from.tracks)
			for (let key in source.keys)
				if (!(at + key.time >= -KeyTolerance && at + key.time <= motion.length + KeyTolerance))
					return Fail(error, scope $"A key would fall outside the motion at {at + key.time}.");
		ClearSelection();
		for (let source in from.tracks)
		{
			let track = Ensure(motion, source.kind, source.name);
			for (let key in source.keys)
			{
				let time = Math.Clamp(at + key.time, 0, motion.length);
				let target = KeyFor(track, time);
				// The pasted key keeps the time of the one it replaces.
				let kept = target.time;
				CopyKey(key, target);
				target.time = kept;
				AddSelected(track, target);
			}
		}
		return true;
	}

	/// Runs an edit that moves the selection, leaving the selection as it was if it fails.
	bool Reselecting(String error, delegate bool() command)
	{
		let before = scope List<Motion2DKeyRef>();
		defer { ClearAndDeleteItems!(before); }
		for (let item in selection)
			before.Add(new .(item.kind, item.name, item.time));
		if (Edit(error, command))
			return true;
		ClearSelection();
		for (let item in before)
			selection.Add(item);
		before.Clear();
		return false;
	}

	/// Pastes the copied keys so the earliest falls at `at` seconds. They may come from another motion.
	public bool Paste(float at, String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (mClipboard.tracks.IsEmpty) return Fail(error, "Copy keys first.");
		return Reselecting(error, scope [&] () => Place(mClipboard, at, error));
	}

	/// Moves the selected keys in time, replacing unselected keys they land on; with `copy`, leaves them and moves copies.
	public bool ShiftSelected(float seconds, String error, bool copy = false)
	{
		error.Clear();
		if (!RequireSelection(error)) return false;
		if (!seconds.IsFinite) return Fail(error, "The shift is not a number.");
		let start = SelectionStart();
		let moved = scope Motion2D();
		CopyKeys(moved, start);
		return Reselecting(error, scope [&] () =>
		{
			if (!copy) RemoveSelected(false);
			return Place(moved, start + seconds, error);
		});
	}

	/// Runs a change over every selected key.
	bool EachSelected(String error, delegate bool(Motion2DTrack, Motion2DKey) change)
	{
		error.Clear();
		if (!RequireSelection(error)) return false;
		return Edit(error, scope [&] () =>
		{
			for (let item in selection)
			{
				let track = motion.FindTrack(item.kind, item.name);
				let key = FindKey(track, item.time);
				if (key != null && !change(track, key))
					return false;
			}
			return true;
		});
	}

	/// How the selected keys reach the next ones. Bezier takes the easing curve's two control points.
	public bool SetCurve(Motion2DCurve curve, float x1, float y1, float x2, float y2, String error) =>
		EachSelected(error, scope [&] (track, key) =>
		{
			if (curve != .Linear && (track.kind == .Attachment || track.kind == .Order))
				return Fail(error, "Attachment and draw order keys take no curves.");
			key.curve = curve;
			let bezier = curve == .Bezier;
			key.x1 = bezier ? x1 : 0; key.y1 = bezier ? y1 : 0; key.x2 = bezier ? x2 : 0; key.y2 = bezier ? y2 : 0;
			return true;
		});

	/// The selected keys' value: x for a rotation or weight.
	public bool SetValue(Vector2 value, String error) =>
		EachSelected(error, scope [&] (track, key) =>
		{
			if (track.kind == .Attachment || track.kind == .Order)
				return Fail(error, "Attachment and draw order keys have no number.");
			if (!value.x.IsFinite || !value.y.IsFinite)
				return Fail(error, "The value is not a number.");
			key.value = (track.kind == .Rotation || track.kind == .Weight) ? Vector2(value.x, 0) : value;
			return true;
		});

	// ---- pose copy ----

	/// Copies the bone transforms shown at the playhead (before constraints).
	public bool CopyPose(String error)
	{
		error.Clear();
		if (!RequireRig(error)) return false;
		Evaluate(Time, mScratch, true, false);
		Empty(mPoseClipboard);
		for (int i < Rig.bones.Count)
		{
			let pose = mScratch.local[i];
			let name = Rig.bones[i].name;
			KeyFor(Ensure(mPoseClipboard, .Position, name), 0).value = .(pose.x, pose.y);
			KeyFor(Ensure(mPoseClipboard, .Rotation, name), 0).value = .(pose.rotation, 0);
			KeyFor(Ensure(mPoseClipboard, .Scale, name), 0).value = .(pose.scaleX, pose.scaleY);
		}
		status.Set("Copied the pose.");
		return true;
	}

	/// Applies the copied transforms that differ from the shown ones, to the named bones (all when none are named): as
	/// keys at the playhead in animation mode, as pose changes in pose mode. One undo step.
	public bool PastePose(Span<StringView> bones, String error)
	{
		error.Clear();
		if (!RequireRig(error) || (Mode == .Animate && !RequireOpen(error))) return false;
		if (mPoseClipboard.tracks.IsEmpty) return Fail(error, "Copy a pose first.");
		for (let name in bones)
			if (Bone(name, error) < 0) return false;
		IsPlaying = false;
		Evaluate(Time, mScratch, true, false);
		let changes = scope List<Motion2DTrack>();
		for (let track in mPoseClipboard.tracks)
		{
			let bone = Rig.FindBone(track.name);
			if (bone < 0 || (bones.Length > 0 && !Named(bones, track.name)))
				continue;
			let pose = mScratch.local[bone];
			let shown = track.kind == .Position ? Vector2(pose.x, pose.y) : (track.kind == .Rotation ? Vector2(pose.rotation, 0) : Vector2(pose.scaleX, pose.scaleY));
			let value = track.keys[0].value;
			if (shown.x != value.x || shown.y != value.y)
				changes.Add(track);
		}
		if (Mode == .Pose)
		{
			for (let track in changes)
				KeyFor(Ensure(mPending, track.kind, track.name), 0).value = track.keys[0].value;
			return true;
		}
		return Edit(error, scope [&] () =>
		{
			for (let track in changes)
				KeyFor(Ensure(motion, track.kind, track.name), Time).value = track.keys[0].value;
			return true;
		});
	}

	static bool Named(Span<StringView> names, StringView name)
	{
		for (let each in names)
			if (each == name)
				return true;
		return false;
	}

	// ---- motion settings and events ----

	public bool SetLoop(Animation2DLoop loop, String error) => Edit(error, scope [&] () => { motion.loop = loop; return true; });

	/// Fails when a key or event would be left outside.
	public bool SetLength(float seconds, String error) => Edit(error, scope [&] () => { motion.length = seconds; return true; });

	public bool AddEvent(float time, StringView name, float value, String error) => Edit(error, scope [&] () =>
	{
		motion.events.Add(new .(time, name, value));
		return true;
	});

	bool RequireEvent(int32 index, String error) =>
		(index >= 0 && index < motion.events.Count) || Fail(error, scope $"The motion has no event {index}.");

	public bool SetEvent(int32 index, float time, StringView name, float value, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireEvent(index, error)) return false;
		let event = motion.events[index];
		event.time = time;
		event.name.Set(name);
		event.value = value;
		return true;
	});

	public bool RemoveEvent(int32 index, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireEvent(index, error)) return false;
		delete motion.events[index];
		motion.events.RemoveAt(index);
		return true;
	});

	// ---- preview ----

	/// Moves the playhead without firing events. Pose changes are kept, so a pose can be keyed at another time.
	public void Scrub(float time)
	{
		if (!time.IsFinite)
			return;
		Time = Math.Clamp(time, 0, motion.length);
		mElapsed = Time;
		mEntered = Time > 0;
		IsPlaying = false;
	}

	void Take(List<Animation2DFired> passed)
	{
		for (let item in passed)
		{
			let event = motion.events[item.event];
			fired.Add(new $"{event.name} {event.value}");
			FiredCount++;
		}
		while (fired.Count > MaxLog)
		{
			delete fired[0];
			fired.RemoveAt(0);
		}
	}

	/// Plays from the playhead, repeating as `previewLoop` or the motion says; a finished motion starts again. Starting
	/// at time 0 fires its events. Refused while pose changes would hide the motion.
	public bool Play(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (PendingCount > 0) return Fail(error, "Key or reset the pose changes before playing.");
		if (IsFinished)
			Scrub(0);
		if (!mEntered)
		{
			let passed = scope List<Animation2DFired>();
			motion.CollectStart(passed);
			mEntered = true;
			Take(passed);
		}
		IsPlaying = true;
		return true;
	}

	public void Pause() => IsPlaying = false;

	/// Back to the start, stopped, with an empty event log.
	public void Rewind()
	{
		Time = 0;
		mElapsed = 0;
		mEntered = false;
		IsPlaying = false;
		ClearAndDeleteItems!(fired);
		FiredCount = 0;
	}

	/// Moves a playing preview on by `seconds` at the preview speed, firing events as the runtime would.
	public void Advance(double seconds)
	{
		if (!IsPlaying)
			return;
		let mode = PreviewMode;
		let from = mElapsed;
		mElapsed += Math.Max(seconds, 0) * Math.Max(previewSpeed, 0);
		if (mode == .Once)
			mElapsed = Math.Min(mElapsed, motion.length);
		let passed = scope List<Animation2DFired>();
		motion.Collect(mode, from, mElapsed, false, false, passed);
		Take(passed);
		Time = motion.SampleTime(mode, mElapsed);
		if (IsFinished)
			IsPlaying = false;
	}

	// ---- onion skin ----

	public bool SetOnion(int32 before, int32 after, float step, String error)
	{
		error.Clear();
		if (before < 0 || after < 0 || before > MaxGhosts || after > MaxGhosts) return Fail(error, scope $"Onion skin shows 0 to {MaxGhosts} poses on a side.");
		if (!(step > KeyTolerance && step <= Motion2D.MaxLength)) return Fail(error, "The onion skin step is a positive number of seconds.");
		OnionBefore = before;
		OnionAfter = after;
		OnionStep = step;
		return true;
	}

	/// The poses to draw around the playhead, farthest first so nearer ones draw over them. A repeating motion wraps;
	/// a one-shot motion has none beyond its ends. Evaluate them with `changes` off.
	public void Ghosts(List<Motion2DGhost> ghosts)
	{
		ghosts.Clear();
		if (!IsOpen)
			return;
		let mode = PreviewMode;
		// Playback keeps which way a ping-pong is going; a scrubbed playhead is on the way there.
		let now = (IsPlaying || motion.SampleTime(mode, mElapsed) == Time) ? mElapsed : (double)Time;
		for (int32 distance = Math.Max(OnionBefore, OnionAfter); distance > 0; distance--)
		{
			for (let side in int32[2](-1, 1))
			{
				if (distance > (side < 0 ? OnionBefore : OnionAfter))
					continue;
				var at = now + (double)side * distance * OnionStep;
				if (mode == .Once)
				{
					if (at < -KeyTolerance || at > motion.length + KeyTolerance)
						continue;
				}
				else if (at < 0)
				{
					let cycle = motion.Cycle(mode);
					at -= Math.Floor(at / cycle) * cycle;
				}
				ghosts.Add(.() { offset = side * distance, time = motion.SampleTime(mode, at) });
			}
		}
	}
}
