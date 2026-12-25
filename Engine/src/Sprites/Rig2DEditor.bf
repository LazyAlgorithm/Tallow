using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11a: the 2D rig editor's state and commands without UI: one `.trig2d` of the loaded project, its bones, slots,
/// skins, region and mesh attachments, weights and constraints, undo, and the rig-space picking and dragging a
/// viewport needs. Scripts (`Rig2DEditorScript.bf`) and `--rig2d-editor-test` drive it headless. See
/// docs/2d-suite/evidence/d11a/rig-editor.md.
///
/// File names are relative to the project (a full path inside it is also taken). Every change is one undo step, checked
/// by compiling it as the runtime does; a refused change changes nothing. Nothing is written until `Save`.
class Rig2DEditorSession
{
	public const int MaxUndo = 64;
	/// Undo snapshots are whole source texts; the oldest go when they pass this.
	public const int MaxUndoBytes = 64 * 1024 * 1024;
	public const int MaxGridCells = 63;

	/// The editable source. Replaced objects after any command: look records up by name again.
	public Rig2DDocument doc = new .() ~ delete _;
	/// The `.trig2d`, relative to the project; empty when no rig is open.
	public String path = new .() ~ delete _;
	/// The skin attachment commands edit and the pose shows; empty is the default skin.
	public String skin = new .() ~ delete _;
	/// Setup bone changes carry the mesh vertices weighted to them; off, vertices stay and are bound anew.
	public bool meshesFollow = true;
	/// The last command's message or problem.
	public String status = new .() ~ delete _;
	/// Changes with every rig change; a window refills its fields from it.
	public int Revision { get; private set; }

	/// The open document compiled; null without one. Replaced by every change.
	public Rig2D Rig => mRig;

	Rig2D mRig ~ delete _;
	List<String> mUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mRedo = new .() ~ DeleteContainerAndItems!(_);
	/// The text on disk; empty when it was never saved.
	String mSaved = new .() ~ delete _;
	bool mDirty;
	Rig2DPose mScratch = new .() ~ delete _;

	public int UndoCount => mUndo.Count;
	public int RedoCount => mRedo.Count;
	public bool IsOpen => !path.IsEmpty;
	public bool IsDirty => mDirty;
	public StringView SkinName => skin.IsEmpty ? "default" : StringView(skin);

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

	bool RequireOpen(String error) => IsOpen || Fail(error, "Open or create a 2D rig first.");

	bool RequireSaved(String error) => !mDirty || Fail(error, "The open rig has unsaved changes; save or close it first.");

	/// A name that can be written between quotes.
	bool Usable(StringView name, String error) => SpriteSheet.IsValidName(name) || Fail(error, scope $"'{name}' is not a usable name.");

	bool Picture(StringView picture, String error) =>
		picture.IsEmpty || SpriteSheet.IsValidSource(picture) || Fail(error, scope $"'{picture}' is not a picture inside the project.");

	bool Finite(String error, params Span<float> values)
	{
		for (let value in values)
			if (!value.IsFinite)
				return Fail(error, "A value is not a number.");
		return true;
	}

	Rig2DDocBone Bone(StringView name, String error)
	{
		let bone = doc.FindBone(name);
		if (bone == null) Fail(error, scope $"The rig has no bone '{name}'.");
		return bone;
	}

	Rig2DDocSlot Slot(StringView name, String error)
	{
		let slot = doc.FindSlot(name);
		if (slot == null) Fail(error, scope $"The rig has no slot '{name}'.");
		return slot;
	}

	Rig2DDocSkin Skin(StringView name, String error)
	{
		let found = doc.FindSkin(name);
		if (found == null) Fail(error, scope $"The rig has no skin '{name}'.");
		return found;
	}

	/// An attachment of the edited skin itself (no fallback to the default skin).
	Rig2DDocAttachment Own(StringView slot, StringView name, String error)
	{
		let current = Skin(SkinName, error);
		if (current == null) return null;
		let attachment = current.Find(slot, name);
		if (attachment == null) Fail(error, scope $"Skin '{SkinName}' has no attachment '{name}' on slot '{slot}'.");
		return attachment;
	}

	Rig2DDocAttachment Mesh(StringView slot, StringView name, String error)
	{
		let attachment = Own(slot, name, error);
		if (attachment != null && !attachment.isMesh)
		{
			Fail(error, scope $"'{name}' is a region; turn it into a mesh first.");
			return null;
		}
		return attachment;
	}

	Rig2DDocAttachment Region(StringView slot, StringView name, String error)
	{
		let attachment = Own(slot, name, error);
		if (attachment != null && attachment.isMesh)
		{
			Fail(error, scope $"'{name}' is a mesh, not a region.");
			return null;
		}
		return attachment;
	}

	bool Vertex(Rig2DDocAttachment mesh, int index, String error) =>
		(index >= 0 && index < mesh.vertices.Count) || Fail(error, scope $"The mesh has no vertex {index}.");

	static float Round(float value) => Math.Abs(value) < 1.0e6f ? (float)(Math.Round((double)value * 10000) / 10000) : value;

	void Take(Rig2D compiled)
	{
		delete mRig;
		mRig = compiled;
	}

	void Touch()
	{
		Revision++;
		mDirty = IsOpen && doc.ToText(.. scope .()) != mSaved;
		if (!skin.IsEmpty && doc.FindSkin(skin) == null)
			skin.Clear();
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

	/// D11a4: every change until EndGesture is one undo step (a viewport drag). Each is applied to the rig as it was
	/// when the gesture began, so a drag ends exactly as one command to its last value would, and meshes carried with
	/// bones gather no rounding. Commands in a gesture must therefore give whole values, not increments. Undo, redo
	/// and file commands end it.
	public void BeginGesture()
	{
		mGesture = true;
		mGestureStep = false;
	}

	public void EndGesture() => mGesture = mGestureStep = false;

	/// Runs a rig command as one undo step. A command that changed nothing leaves no step; one that fails, or whose
	/// result the runtime would refuse, changes nothing.
	bool Edit(String error, delegate bool() command)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let current = doc.ToText(.. scope .());
		// Later in a gesture the command starts again from where the gesture did.
		let again = mGestureStep && !mUndo.IsEmpty;
		let before = scope String(again ? StringView(mUndo.Back) : StringView(current));
		if (again)
			doc.Read(before);
		let after = scope String();
		let compiled = new Rig2D();
		bool ok = command();
		if (ok)
		{
			doc.ToText(after);
			ok = compiled.Compile(after, error);
		}
		if (!ok || (after == before && !again))
		{
			delete compiled;
			doc.Read(current);
			if (!ok) return Report(false, error);
			status.Clear();
			return true;
		}
		Take(compiled);
		// Reading back keeps the document exactly what the text says.
		doc.Read(after);
		if (!again)
		{
			mUndo.Add(new String(before));
			mGestureStep = mGesture;
		}
		else if (after == before)
		{
			// The gesture came back to where it began: no step.
			delete mUndo.PopBack();
			mGestureStep = false;
		}
		ClearAndDeleteItems!(mRedo);
		Trim(mUndo);
		status.Clear();
		Touch();
		return true;
	}

	static bool Same(Affine2 a, Affine2 b) =>
		Math.Abs(a.a - b.a) < 1.0e-5f && Math.Abs(a.b - b.b) < 1.0e-5f && Math.Abs(a.c - b.c) < 1.0e-5f &&
		Math.Abs(a.d - b.d) < 1.0e-5f && Math.Abs(a.tx - b.tx) < 1.0e-3f && Math.Abs(a.ty - b.ty) < 1.0e-3f;

	/// A change to bone transforms: with `meshesFollow`, every vertex weighted to a bone that moved is carried to where
	/// those bones take it, and stays bound there.
	bool EditBones(String error, delegate bool() command) => Edit(error, scope [&] () =>
	{
		let before = scope Dictionary<StringView, Affine2>();
		let names = scope List<String>();
		defer { ClearAndDeleteItems!(names); }
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		// The command may replace the names the dictionary points at.
		for (let entry in worlds)
		{
			let name = new String(entry.key);
			names.Add(name);
			before[name] = entry.value;
		}
		if (!command()) return false;
		if (!meshesFollow) return true;
		let after = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(after);
		for (let current in doc.skins)
			for (let attachment in current.attachments)
			{
				if (!attachment.isMesh) continue;
				let slot = doc.FindSlot(attachment.slot);
				if (slot == null) continue;
				for (let vertex in attachment.vertices)
				{
					bool moved = false;
					double x = 0, y = 0, total = 0;
					bool Add(StringView bone, float share)
					{
						if (!before.TryGetValue(bone, let was))
							return false;
						if (!after.TryGetValue(bone, let now))
							return false;
						if (!was.TryInvert(let inverse))
							return false;
						moved |= !Same(was, now);
						let p = now.Point(inverse.Point(vertex.position));
						x += (double)p.x * share;
						y += (double)p.y * share;
						total += share;
						return true;
					}
					bool known = true;
					if (vertex.weights.IsEmpty)
						known = Add(slot.bone, 1);
					for (let weight in vertex.weights)
						known &= Add(weight.bone, weight.weight);
					if (known && moved && total > 0)
						vertex.position = .(Round((float)(x / total)), Round((float)(y / total)));
				}
			}
		return true;
	});

	bool Step(List<String> from, List<String> to, StringView what)
	{
		EndGesture();
		if (from.IsEmpty) { status.Set(scope $"Nothing to {what}."); return false; }
		let target = from.Back;
		let compiled = new Rig2D();
		let error = scope String();
		if (!compiled.Compile(target, error)) { delete compiled; status.Set(error); return false; }
		to.Add(doc.ToText(.. new .()));
		doc.Read(target);
		from.PopBack();
		delete target;
		Take(compiled);
		status.Clear();
		Touch();
		return true;
	}

	public bool Undo() => Step(mUndo, mRedo, "undo");
	public bool Redo() => Step(mRedo, mUndo, "redo");

	// ---- files ----

	bool AssetName(StringView file, String outName, String error)
	{
		let name = scope String();
		if (System.IO.Path.IsPathRooted(file))
			Assets.MakeRelative(file, name);
		else
			name.Set(file);
		name.Replace('\\', '/');
		if (!SpriteSheet.IsValidSource(name) || System.IO.Path.IsPathRooted(name))
			return Fail(error, scope $"'{file}' is not a file inside the project.");
		if (!name.EndsWith(".trig2d", .OrdinalIgnoreCase))
			return Fail(error, scope $"'{file}' is not a .trig2d file.");
		outName.Set(name);
		return true;
	}

	/// Closes the rig, dropping unsaved changes.
	public void Close()
	{
		EndGesture();
		doc.Clear();
		DeleteAndNullify!(mRig);
		path.Clear();
		skin.Clear();
		mSaved.Clear();
		ClearAndDeleteItems!(mUndo);
		ClearAndDeleteItems!(mRedo);
		status.Clear();
		Touch();
	}

	void Adopt(StringView name, StringView text, Rig2D compiled)
	{
		Close();
		doc.Read(text);
		Take(compiled);
		path.Set(name);
	}

	/// Starts a rig with a root bone and an empty default skin at a path where there is no file yet; Save writes it.
	public bool New(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, name, error)) return false;
		if (AssetPack.Exists(Assets.ResolvePath(name, .. scope .()))) return Fail(error, scope $"{name} exists already; open it.");
		let text = scope $"trig2d {Rig2D.FormatMajor} {Rig2D.FormatMinor}\nppu 100\nbone \"root\" \"\" 0 0 0 1 1 0\nskin \"default\"\n";
		let compiled = new Rig2D();
		if (!compiled.Compile(text, error)) { delete compiled; return Report(false, error); }
		Adopt(name, text, compiled);
		Touch();
		status.Set(scope $"New rig {name}.");
		return true;
	}

	/// Opens a `.trig2d` source. On failure the open rig is unchanged.
	public bool Open(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, name, error)) return false;
		let source = scope String();
		if (!(AssetPack.ReadAllText(Assets.ResolvePath(name, .. scope .()), source) case .Ok))
			return Fail(error, scope $"Could not read {name}.");
		let compiled = new Rig2D();
		if (!compiled.Compile(source, error)) { delete compiled; return Report(false, error); }
		Adopt(name, source, compiled);
		doc.ToText(mSaved);
		Touch();
		status.Set(scope $"Opened {name}.");
		return true;
	}

	public bool Save(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let text = doc.ToText(.. scope .());
		if (!AtomicFile.Write(Assets.ResolvePath(path, .. scope .()), text, "2D rig"))
			return Fail(error, scope $"Could not write {path}.");
		mSaved.Set(text);
		SpriteAssets.Invalidate();
		Touch();
		status.Set(scope $"Saved {path}.");
		return true;
	}

	public bool SetSkin(StringView name, String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (!name.IsEmpty && Skin(name, error) == null) return false;
		skin.Set(name == "default" ? StringView() : name);
		return true;
	}

	public bool SetPixelsPerUnit(float value, String error) => Edit(error, scope [&] () =>
	{
		if (!(value > 0 && value.IsFinite)) return Fail(error, "Pixels per unit must be positive.");
		doc.pixelsPerUnit = value;
		return true;
	});

	// ---- bones ----

	bool NewBone(StringView name, StringView parent, Rig2DTransform setup, float length, String error)
	{
		if (!Usable(name, error) || !Finite(error, setup.x, setup.y, setup.rotation, setup.scaleX, setup.scaleY, length)) return false;
		if (doc.FindBone(name) != null) return Fail(error, scope $"The rig has a bone '{name}' already.");
		if (!parent.IsEmpty && Bone(parent, error) == null) return false;
		let bone = new Rig2DDocBone();
		bone.name.Set(name);
		bone.parent.Set(parent);
		bone.setup = setup;
		bone.length = length;
		doc.bones.Add(bone);
		return true;
	}

	/// Adds a bone placed in its parent's space (rig space for a root).
	public bool AddBone(StringView name, StringView parent, Rig2DTransform setup, float length, String error) =>
		Edit(error, scope [&] () => NewBone(name, parent, setup, length, error));

	/// A rig-space point in the space of a bone (`parent` empty: rig space itself).
	bool ToSpace(StringView parent, Vector2 point, out Vector2 local, String error)
	{
		local = point;
		if (parent.IsEmpty)
			return true;
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		if (!worlds.TryGetValue(parent, let world))
			return Fail(error, scope $"The rig has no bone '{parent}'.");
		if (!world.TryInvert(let inverse))
			return Fail(error, "The parent bone is scaled flat.");
		local = inverse.Point(point);
		return true;
	}

	/// Points the bone from its origin at a point in its parent's space and gives it the length that reaches it.
	bool PointAt(Rig2DDocBone bone, Vector2 local, bool length, String error)
	{
		let dx = local.x - bone.setup.x, dy = local.y - bone.setup.y;
		if (dx * dx + dy * dy < 1.0e-8f) return Fail(error, "The point is on the bone's origin.");
		var angle = Math.Atan2(dy, dx) * (180 / Math.PI_f);
		if (bone.setup.scaleX < 0)
			angle += 180;
		bone.setup.rotation = Round(bone.setup.rotation + Rig2DPose.Wrap(angle - bone.setup.rotation));
		if (length)
		{
			if (bone.setup.scaleX == 0) return Fail(error, "The bone is scaled flat.");
			bone.length = Round(Math.Sqrt(dx * dx + dy * dy) / Math.Abs(bone.setup.scaleX));
		}
		return true;
	}

	/// Adds a bone drawn from one rig-space point to another.
	public bool DrawBone(StringView name, StringView parent, Vector2 from, Vector2 to, String error) => Edit(error, scope [&] () =>
	{
		if (!Finite(error, from.x, from.y, to.x, to.y) || (!parent.IsEmpty && Bone(parent, error) == null)) return false;
		if (!ToSpace(parent, from, let origin, error)) return false;
		if (!ToSpace(parent, to, let tip, error)) return false;
		Rig2DTransform setup = .();
		setup.x = Round(origin.x);
		setup.y = Round(origin.y);
		if (!NewBone(name, parent, setup, 0, error)) return false;
		return PointAt(doc.FindBone(name), tip, true, error);
	});

	bool ChangeBone(StringView name, String error, delegate bool(Rig2DDocBone) change) => EditBones(error, scope [&] () =>
	{
		let bone = Bone(name, error);
		return bone != null && change(bone);
	});

	public bool SetBonePosition(StringView name, Vector2 position, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!Finite(error, position.x, position.y)) return false;
		bone.setup.x = position.x;
		bone.setup.y = position.y;
		return true;
	});

	public bool SetBoneRotation(StringView name, float degrees, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!Finite(error, degrees)) return false;
		bone.setup.rotation = degrees;
		return true;
	});

	public bool SetBoneScale(StringView name, Vector2 scale, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!Finite(error, scale.x, scale.y)) return false;
		bone.setup.scaleX = scale.x;
		bone.setup.scaleY = scale.y;
		return true;
	});

	/// The length moves no bone or vertex.
	public bool SetBoneLength(StringView name, float length, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!(length >= 0 && length.IsFinite)) return Fail(error, "A bone's length cannot be negative.");
		bone.length = length;
		return true;
	});

	/// Drags a bone's origin to a rig-space point.
	public bool MoveBone(StringView name, Vector2 point, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!Finite(error, point.x, point.y)) return false;
		if (!ToSpace(bone.parent, point, let local, error)) return false;
		bone.setup.x = Round(local.x);
		bone.setup.y = Round(local.y);
		return true;
	});

	/// Turns a bone's +X axis to a rig-space point, and with `length` reaches it.
	bool Reach(StringView name, Vector2 point, bool length, String error) => ChangeBone(name, error, scope [&] (bone) =>
	{
		if (!Finite(error, point.x, point.y)) return false;
		if (!ToSpace(bone.parent, point, let local, error)) return false;
		return PointAt(bone, local, length, error);
	});

	/// Turns a bone's +X axis to a rig-space point, by the nearest turn.
	public bool AimBone(StringView name, Vector2 point, String error) => Reach(name, point, false, error);

	/// Drags a bone's tip to a rig-space point: its rotation and length.
	public bool SetBoneTip(StringView name, Vector2 point, String error) => Reach(name, point, true, error);

	/// Moves a bone (and what hangs from it) under another parent, empty for none. With `keepPlace` it stays where it
	/// is in the rig, which fails when that needs shear; otherwise its local numbers stay.
	public bool SetParent(StringView name, StringView parent, bool keepPlace, String error) => EditBones(error, scope [&] () =>
	{
		let bone = Bone(name, error);
		if (bone == null || (!parent.IsEmpty && Bone(parent, error) == null)) return false;
		if (bone.parent == parent) return true;
		for (var at = parent.IsEmpty ? null : doc.FindBone(parent); at != null; at = at.parent.IsEmpty ? null : doc.FindBone(at.parent))
			if (at == bone)
				return Fail(error, "A bone cannot hang from itself or from a bone below it.");
		if (keepPlace)
		{
			let worlds = scope Dictionary<StringView, Affine2>();
			doc.SetupWorlds(worlds);
			var local = worlds[bone.name];
			if (!parent.IsEmpty)
			{
				if (!worlds[parent].TryInvert(let inverse)) return Fail(error, "The new parent is scaled flat.");
				local = inverse.Multiply(local);
			}
			var scaleX = Math.Sqrt(local.a * local.a + local.b * local.b);
			let other = Math.Sqrt(local.c * local.c + local.d * local.d);
			if (scaleX < 1.0e-6f || other < 1.0e-6f) return Fail(error, "The bone would be scaled flat.");
			if (Math.Abs(local.a * local.c + local.b * local.d) > 1.0e-4f * scaleX * other)
				return Fail(error, "Keeping the bone in place needs shear; reparent it keeping its local numbers.");
			var angle = Math.Atan2(local.b, local.a) * (180 / Math.PI_f);
			if (bone.setup.scaleX < 0)
			{
				scaleX = -scaleX;
				angle += 180;
			}
			bone.setup.x = Round(local.tx);
			bone.setup.y = Round(local.ty);
			bone.setup.rotation = Round(Rig2DPose.Wrap(angle));
			bone.setup.scaleX = Round(scaleX);
			bone.setup.scaleY = Round(local.Determinant / scaleX);
		}
		bone.parent.Set(parent);
		doc.SortBones();
		return true;
	});

	public bool RenameBone(StringView from, StringView to, String error) => Edit(error, scope [&] () =>
	{
		let bone = Bone(from, error);
		if (bone == null || !Usable(to, error)) return false;
		if (from == to) return true;
		if (doc.FindBone(to) != null) return Fail(error, scope $"The rig has a bone '{to}' already.");
		// `from` may be the bone's own name.
		let old = scope String(from);
		void Rename(String reference) { if (reference == old) reference.Set(to); }
		for (let other in doc.bones) Rename(other.parent);
		for (let slot in doc.slots) Rename(slot.bone);
		for (let current in doc.skins)
			for (let attachment in current.attachments)
				for (let vertex in attachment.vertices)
					for (let weight in vertex.weights)
						Rename(weight.bone);
		for (let c in doc.constraints)
		{
			Rename(c.bone);
			Rename(c.child);
			Rename(c.target);
		}
		bone.name.Set(to);
		return true;
	});

	/// Removes a bone nothing hangs from. Its vertex weights go, the others sharing what it had; a vertex left with
	/// none follows its slot's bone.
	public bool RemoveBone(StringView name, String error) => Edit(error, scope [&] () =>
	{
		let bone = Bone(name, error);
		if (bone == null) return false;
		if (doc.bones.Count == 1) return Fail(error, "A rig needs a bone.");
		for (let other in doc.bones)
			if (other.parent == name) return Fail(error, scope $"Bone '{other.name}' hangs from '{name}'; remove or reparent it first.");
		for (let slot in doc.slots)
			if (slot.bone == name) return Fail(error, scope $"Slot '{slot.name}' is on '{name}'; remove or move it first.");
		for (let c in doc.constraints)
			if (c.Uses(name)) return Fail(error, scope $"Constraint '{c.name}' uses '{name}'; remove it first.");
		let old = scope String(name);
		for (let current in doc.skins)
			for (let attachment in current.attachments)
				for (let vertex in attachment.vertices)
					for (int i = vertex.weights.Count - 1; i >= 0; i--)
						if (vertex.weights[i].bone == old)
						{
							delete vertex.weights[i];
							vertex.weights.RemoveAt(i);
							Normalize(vertex.weights);
						}
		doc.bones.Remove(bone);
		delete bone;
		return true;
	});

	/// The bone nearest a rig-space point within `radius` rig units in the setup pose without constraints, where the
	/// setup commands act; -1 for none.
	public int32 PickBone(Vector2 point, float radius)
	{
		if (!Evaluate(mScratch, false))
			return -1;
		return mScratch.NearestBone(Rig, point, radius);
	}

	// ---- slots ----

	public bool AddSlot(StringView name, StringView bone, StringView attachment, String error) => Edit(error, scope [&] () =>
	{
		if (!Usable(name, error) || Bone(bone, error) == null) return false;
		if (!attachment.IsEmpty && !Usable(attachment, error)) return false;
		if (doc.FindSlot(name) != null) return Fail(error, scope $"The rig has a slot '{name}' already.");
		let slot = new Rig2DDocSlot();
		slot.name.Set(name);
		slot.bone.Set(bone);
		slot.attachment.Set(attachment);
		doc.slots.Add(slot);
		return true;
	});

	bool ChangeSlot(StringView name, String error, delegate bool(Rig2DDocSlot) change) => Edit(error, scope [&] () =>
	{
		let slot = Slot(name, error);
		return slot != null && change(slot);
	});

	/// Region attachments move with the new bone; mesh vertices stay and those without weights are bound to it.
	public bool SetSlotBone(StringView name, StringView bone, String error) => ChangeSlot(name, error, scope [&] (slot) =>
	{
		if (Bone(bone, error) == null) return false;
		slot.bone.Set(bone);
		return true;
	});

	/// The attachment shown at setup; empty shows none.
	public bool SetSlotAttachment(StringView name, StringView attachment, String error) => ChangeSlot(name, error, scope [&] (slot) =>
	{
		if (!attachment.IsEmpty && !Usable(attachment, error)) return false;
		slot.attachment.Set(attachment);
		return true;
	});

	public bool SetSlotColor(StringView name, Color color, String error) => ChangeSlot(name, error, scope [&] (slot) =>
	{
		if (!Finite(error, color.r, color.g, color.b, color.a)) return false;
		slot.color = color;
		return true;
	});

	/// Moves a slot in the setup draw order (0 draws first; clamped).
	public bool MoveSlot(StringView name, int index, String error) => ChangeSlot(name, error, scope [&] (slot) =>
	{
		doc.slots.Remove(slot);
		doc.slots.Insert(Math.Clamp(index, 0, doc.slots.Count), slot);
		return true;
	});

	public bool RenameSlot(StringView from, StringView to, String error) => ChangeSlot(from, error, scope [&] (slot) =>
	{
		if (!Usable(to, error)) return false;
		if (from == to) return true;
		if (doc.FindSlot(to) != null) return Fail(error, scope $"The rig has a slot '{to}' already.");
		let old = scope String(from);
		for (let current in doc.skins)
			for (let attachment in current.attachments)
				if (attachment.slot == old)
					attachment.slot.Set(to);
		slot.name.Set(to);
		return true;
	});

	/// Removes a slot and its attachments in every skin.
	public bool RemoveSlot(StringView name, String error) => ChangeSlot(name, error, scope [&] (slot) =>
	{
		for (let current in doc.skins)
			for (int i = current.attachments.Count - 1; i >= 0; i--)
				if (current.attachments[i].slot == slot.name)
				{
					delete current.attachments[i];
					current.attachments.RemoveAt(i);
				}
		doc.slots.Remove(slot);
		delete slot;
		return true;
	});

	// ---- skins ----

	/// Adds a skin, empty or a copy of another's attachments.
	public bool AddSkin(StringView name, StringView copyFrom, String error) => Edit(error, scope [&] () =>
	{
		if (!Usable(name, error)) return false;
		if (doc.FindSkin(name) != null) return Fail(error, scope $"The rig has a skin '{name}' already.");
		Rig2DDocSkin source = null;
		if (!copyFrom.IsEmpty && (source = Skin(copyFrom, error)) == null) return false;
		let added = new Rig2DDocSkin();
		added.name.Set(name);
		if (source != null)
			for (let attachment in source.attachments)
				added.attachments.Add(attachment.Clone());
		doc.skins.Add(added);
		return true;
	});

	public bool RenameSkin(StringView from, StringView to, String error)
	{
		let wasCurrent = skin == from;
		let ok = Edit(error, scope [&] () =>
		{
			let found = Skin(from, error);
			if (found == null || !Usable(to, error)) return false;
			if (from == to) return true;
			if (from == "default") return Fail(error, "The default skin keeps its name.");
			if (doc.FindSkin(to) != null) return Fail(error, scope $"The rig has a skin '{to}' already.");
			found.name.Set(to);
			return true;
		});
		if (ok && wasCurrent)
			skin.Set(to);
		return ok;
	}

	/// A slot whose setup attachment no skin has any more shows none.
	void DropMissingAttachments()
	{
		for (let slot in doc.slots)
		{
			bool found = false;
			for (let current in doc.skins)
				found |= current.Find(slot.name, slot.attachment) != null;
			if (!found)
				slot.attachment.Clear();
		}
	}

	public bool RemoveSkin(StringView name, String error) => Edit(error, scope [&] () =>
	{
		let found = Skin(name, error);
		if (found == null) return false;
		if (name == "default") return Fail(error, "A rig needs its default skin.");
		doc.skins.Remove(found);
		delete found;
		DropMissingAttachments();
		return true;
	});

	// ---- attachments of the edited skin ----

	/// Adds the attachment to the edited skin, or replaces the one of its slot and name. Takes ownership.
	public bool PutAttachment(Rig2DDocAttachment attachment, String error)
	{
		bool taken = false;
		let ok = Edit(error, scope [&] () =>
		{
			if (Slot(attachment.slot, error) == null || !Usable(attachment.name, error) || !Picture(attachment.picture, error)) return false;
			let current = Skin(SkinName, error);
			if (current == null) return false;
			let old = current.Find(attachment.slot, attachment.name);
			if (old != null)
			{
				current.attachments[current.attachments.IndexOf(old)] = attachment;
				delete old;
			}
			else
				current.attachments.Add(attachment);
			taken = true;
			return true;
		});
		// The document owns a taken attachment (and has replaced its records since).
		if (!taken)
			delete attachment;
		return ok;
	}

	bool ChangeRegion(StringView slot, StringView name, String error, delegate bool(Rig2DDocAttachment) change) => Edit(error, scope [&] () =>
	{
		let region = Region(slot, name, error);
		return region != null && change(region);
	});

	public bool SetRegionPlace(StringView slot, StringView name, Rig2DTransform at, String error) => ChangeRegion(slot, name, error, scope [&] (a) =>
	{
		if (!Finite(error, at.x, at.y, at.rotation)) return false;
		a.at = at;
		return true;
	});

	public bool SetRegionSize(StringView slot, StringView name, Vector2 size, String error) => ChangeRegion(slot, name, error, scope [&] (a) =>
	{
		if (!(size.x > 0 && size.y > 0 && size.x.IsFinite && size.y.IsFinite)) return Fail(error, "A region's size must be positive.");
		a.size = size;
		return true;
	});

	public bool SetRegionPivot(StringView slot, StringView name, Vector2 pivot, String error) => ChangeRegion(slot, name, error, scope [&] (a) =>
	{
		if (!Finite(error, pivot.x, pivot.y)) return false;
		a.pivot = pivot;
		return true;
	});

	/// The picture rectangle a region shows, v 0 at the top.
	public bool SetRegionUv(StringView slot, StringView name, float u0, float v0, float u1, float v1, String error) => ChangeRegion(slot, name, error, scope [&] (a) =>
	{
		if (!Finite(error, u0, v0, u1, v1)) return false;
		a.u0 = u0; a.v0 = v0; a.u1 = u1; a.v1 = v1;
		return true;
	});

	public bool SetPicture(StringView slot, StringView name, StringView picture, String error) => Edit(error, scope [&] () =>
	{
		let attachment = Own(slot, name, error);
		if (attachment == null || !Picture(picture, error)) return false;
		attachment.picture.Set(picture);
		return true;
	});

	/// Fills `mesh` with a grid of `columns` by `rows` cells covering the rectangle a region record places on the
	/// slot's bone, unweighted, vertices from the bottom left row by row.
	bool Grid(Rig2DDocAttachment mesh, Rig2DDocAttachment region, int columns, int rows, String error)
	{
		if (columns < 1 || rows < 1 || columns > MaxGridCells || rows > MaxGridCells || (columns + 1) * (rows + 1) > Rig2D.MaxVertices ||
			columns * rows * 6 > Rig2D.MaxIndices)
			return Fail(error, "A grid takes 1 to 63 columns and rows.");
		if (!(region.size.x > 0 && region.size.y > 0)) return Fail(error, "A grid's size must be positive.");
		let slot = Slot(region.slot, error);
		if (slot == null) return false;
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		let place = worlds[slot.bone].Multiply(Affine2.FromPose(region.at));
		let left = -region.pivot.x * region.size.x, bottom = -region.pivot.y * region.size.y;
		for (int y <= rows)
			for (int x <= columns)
			{
				let across = (float)x / columns, up = (float)y / rows;
				let position = place.Point(.(left + region.size.x * across, bottom + region.size.y * up));
				let vertex = new Rig2DDocVertex();
				mesh.vertices.Add(vertex);
				vertex.position = .(Round(position.x), Round(position.y));
				vertex.uv = .(Round(region.u0 + (region.u1 - region.u0) * across), Round(region.v1 + (region.v0 - region.v1) * up));
			}
		for (int32 y < (int32)rows)
			for (int32 x < (int32)columns)
			{
				let a = y * ((int32)columns + 1) + x;
				let c = a + (int32)columns + 1;
				for (let index in int32[6](a, a + 1, c + 1, a, c + 1, c))
					mesh.triangles.Add(index);
			}
		return true;
	}

	/// Adds a grid mesh to the edited skin, placed as `region` says (its slot, name, picture, rectangle, place, size
	/// and pivot), or replaces the attachment of that slot and name.
	public bool PutGrid(Rig2DDocAttachment region, int columns, int rows, String error)
	{
		let mesh = new Rig2DDocAttachment();
		mesh.isMesh = true;
		mesh.slot.Set(region.slot);
		mesh.name.Set(region.name);
		mesh.picture.Set(region.picture);
		if (!RequireOpen(error) || !Grid(mesh, region, columns, rows, error))
		{
			delete mesh;
			return false;
		}
		return PutAttachment(mesh, error);
	}

	/// Turns a region into a grid mesh covering the same rectangle.
	public bool ToMesh(StringView slot, StringView name, int columns, int rows, String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let region = Region(slot, name, error);
		if (region == null) return false;
		// The record is replaced, so work from a copy.
		let source = region.Clone();
		defer delete source;
		return PutGrid(source, columns, rows, error);
	}

	public bool RenameAttachment(StringView slot, StringView from, StringView to, String error) => Edit(error, scope [&] () =>
	{
		let attachment = Own(slot, from, error);
		if (attachment == null || !Usable(to, error)) return false;
		if (from == to) return true;
		let current = Skin(SkinName, error);
		if (current.Find(slot, to) != null) return Fail(error, scope $"The skin has an attachment '{to}' on that slot already.");
		let old = scope String(from);
		attachment.name.Set(to);
		// The slot follows the new name when no skin has the old one any more.
		let owner = doc.FindSlot(attachment.slot);
		if (owner != null && owner.attachment == old)
		{
			bool found = false;
			for (let other in doc.skins)
				found |= other.Find(owner.name, old) != null;
			if (!found)
				owner.attachment.Set(to);
		}
		return true;
	});

	public bool RemoveAttachment(StringView slot, StringView name, String error) => Edit(error, scope [&] () =>
	{
		let attachment = Own(slot, name, error);
		if (attachment == null) return false;
		let current = Skin(SkinName, error);
		current.attachments.Remove(attachment);
		delete attachment;
		DropMissingAttachments();
		return true;
	});

	// ---- mesh vertices, triangles and weights ----

	bool ChangeMesh(StringView slot, StringView name, String error, delegate bool(Rig2DDocAttachment) change) => Edit(error, scope [&] () =>
	{
		let mesh = Mesh(slot, name, error);
		return mesh != null && change(mesh);
	});

	/// Rescales shares to add up to 1.
	static void Normalize(List<Rig2DDocWeight> weights)
	{
		float total = 0;
		for (let weight in weights)
			total += weight.weight;
		if (total > 0 && total.IsFinite)
			for (let weight in weights)
				weight.weight = weight.weight / total;
	}

	/// Replaces a vertex's weights with a normalized copy; none leaves it following the slot's bone.
	bool Assign(Rig2DDocVertex vertex, List<Rig2DDocWeight> weights, String error)
	{
		if (weights.Count > Rig2D.MaxInfluences) return Fail(error, "A vertex takes up to 4 bones.");
		float total = 0;
		for (int i < weights.Count)
		{
			let weight = weights[i];
			if (Bone(weight.bone, error) == null) return false;
			if (!(weight.weight > 0 && weight.weight.IsFinite)) return Fail(error, "A weight must be positive.");
			for (int j < i)
				if (weights[j].bone == weight.bone) return Fail(error, scope $"Bone '{weight.bone}' is weighted twice.");
			total += weight.weight;
		}
		if (!total.IsFinite) return Fail(error, "The weights are too large.");
		ClearAndDeleteItems!(vertex.weights);
		for (let weight in weights)
			vertex.weights.Add(new Rig2DDocWeight(weight.bone, weight.weight));
		Normalize(vertex.weights);
		return true;
	}

	/// Adds a vertex at a rig-space point; no triangle uses it yet.
	public bool AddVertex(StringView slot, StringView name, Vector2 position, Vector2 uv, List<Rig2DDocWeight> weights, String error) =>
		ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Finite(error, position.x, position.y, uv.x, uv.y)) return false;
		let vertex = new Rig2DDocVertex();
		mesh.vertices.Add(vertex);
		vertex.position = position;
		vertex.uv = uv;
		return Assign(vertex, weights, error);
	});

	/// Moves a vertex in rig space at setup; its weights stay.
	public bool MoveVertex(StringView slot, StringView name, int index, Vector2 position, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Vertex(mesh, index, error) || !Finite(error, position.x, position.y)) return false;
		mesh.vertices[index].position = position;
		return true;
	});

	public bool SetVertexUv(StringView slot, StringView name, int index, Vector2 uv, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Vertex(mesh, index, error) || !Finite(error, uv.x, uv.y)) return false;
		mesh.vertices[index].uv = uv;
		return true;
	});

	/// Removes a vertex and the triangles using it; later vertices move down one number.
	public bool RemoveVertex(StringView slot, StringView name, int index, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Vertex(mesh, index, error)) return false;
		DropVertex(mesh, index);
		return StillMesh(mesh, error);
	});

	/// Removes several vertices as one step.
	public bool RemoveVertices(StringView slot, StringView name, List<int32> indices, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		let last = scope List<int32>(indices.GetEnumerator());
		last.Sort(scope (a, b) => b <=> a);
		for (let index in last)
		{
			if (!Vertex(mesh, index, error)) return false;
			DropVertex(mesh, index);
		}
		return StillMesh(mesh, error);
	});

	bool StillMesh(Rig2DDocAttachment mesh, String error) =>
		(mesh.vertices.Count >= 3 && !mesh.triangles.IsEmpty) || Fail(error, "A mesh needs 3 vertices and a triangle.");

	static void DropVertex(Rig2DDocAttachment mesh, int index)
	{
		delete mesh.vertices[index];
		mesh.vertices.RemoveAt(index);
		let kept = scope List<int32>();
		for (int i = 0; i + 2 < mesh.triangles.Count; i += 3)
		{
			if (mesh.triangles[i] == index || mesh.triangles[i + 1] == index || mesh.triangles[i + 2] == index)
				continue;
			for (int n < 3)
			{
				let at = mesh.triangles[i + n];
				kept.Add(at > index ? at - 1 : at);
			}
		}
		mesh.triangles.Clear();
		mesh.triangles.AddRange(kept);
	}

	/// The first triangle using these three vertices, in any order, or -1.
	static int FindTriangle(Rig2DDocAttachment mesh, int32[3] wanted)
	{
		for (int i = 0; i + 2 < mesh.triangles.Count; i += 3)
		{
			bool all = true;
			for (let index in wanted)
				all &= mesh.triangles[i] == index || mesh.triangles[i + 1] == index || mesh.triangles[i + 2] == index;
			if (all)
				return i;
		}
		return -1;
	}

	public bool AddTriangle(StringView slot, StringView name, int32 a, int32 b, int32 c, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Vertex(mesh, a, error) || !Vertex(mesh, b, error) || !Vertex(mesh, c, error)) return false;
		if (a == b || b == c || a == c) return Fail(error, "A triangle needs three different vertices.");
		if (FindTriangle(mesh, .(a, b, c)) >= 0) return Fail(error, "The mesh has that triangle already.");
		for (let index in int32[3](a, b, c))
			mesh.triangles.Add(index);
		return true;
	});

	public bool RemoveTriangle(StringView slot, StringView name, int32 a, int32 b, int32 c, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		let at = FindTriangle(mesh, .(a, b, c));
		if (at < 0 || a == b || b == c || a == c) return Fail(error, "The mesh has no such triangle.");
		mesh.triangles.RemoveRange(at, 3);
		if (mesh.triangles.IsEmpty) return Fail(error, "A mesh needs a triangle.");
		return true;
	});

	/// The mesh vertex nearest a rig-space point within `radius` rig units, at setup; -1 for none.
	public int PickVertex(StringView slot, StringView name, Vector2 point, float radius)
	{
		let current = doc.FindSkin(SkinName);
		let mesh = current?.Find(slot, name);
		if (mesh == null)
			return -1;
		int picked = -1;
		float best = radius * radius;
		for (int i < mesh.vertices.Count)
		{
			let p = mesh.vertices[i].position;
			let distance = (p.x - point.x) * (p.x - point.x) + (p.y - point.y) * (p.y - point.y);
			if (distance <= best)
			{
				best = distance;
				picked = i;
			}
		}
		return picked;
	}

	/// Sets the weights of one vertex, or with `index` -1 of all of them. Shares are normalized.
	public bool SetWeights(StringView slot, StringView name, int index, List<Rig2DDocWeight> weights, String error) =>
		ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (index != -1 && !Vertex(mesh, index, error)) return false;
		for (int i < mesh.vertices.Count)
			if (index == -1 || i == index)
				if (!Assign(mesh.vertices[i], weights, error))
					return false;
		return true;
	});

	/// Gives one bone a share (0 to 1) of a vertex; the others keep their proportions in what is left. A vertex without
	/// weights counts as all on the slot's bone. Share 0 takes the bone off.
	public bool SetWeight(StringView slot, StringView name, int index, StringView bone, float share, String error) =>
		ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Vertex(mesh, index, error) || Bone(bone, error) == null) return false;
		if (!(share >= 0 && share <= 1)) return Fail(error, "A share is 0 to 1.");
		let vertex = mesh.vertices[index];
		let weights = scope List<Rig2DDocWeight>();
		defer { ClearAndDeleteItems!(weights); }
		for (let weight in vertex.weights)
			weights.Add(new Rig2DDocWeight(weight.bone, weight.weight));
		if (weights.IsEmpty)
			weights.Add(new Rig2DDocWeight(doc.FindSlot(mesh.slot).bone, 1));
		Normalize(weights);
		float others = 0;
		for (int i = weights.Count - 1; i >= 0; i--)
			if (weights[i].bone == bone)
			{
				delete weights[i];
				weights.RemoveAt(i);
			}
			else
				others += weights[i].weight;
		if (share < 1)
		{
			if (others <= 0) return Fail(error, "No other bone takes the rest; add one first.");
			for (let weight in weights)
				weight.weight = weight.weight / others * (1 - share);
		}
		else
			ClearAndDeleteItems!(weights);
		if (share > 0)
			weights.Add(new Rig2DDocWeight(bone, share));
		return Assign(vertex, weights, error);
	});

	/// Weights every vertex to the named bones by its distance to each bone's segment at setup (inverse fourth power),
	/// keeping the 4 largest shares of at least 1%.
	public bool AutoWeights(StringView slot, StringView name, Span<StringView> bones, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (bones.IsEmpty) return Fail(error, "Name the bones to weight.");
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		for (int i < bones.Length)
		{
			if (Bone(bones[i], error) == null) return false;
			if (!worlds[bones[i]].TryInvert(?)) return Fail(error, scope $"Bone '{bones[i]}' is scaled flat.");
			for (int j < i)
				if (bones[j] == bones[i]) return Fail(error, scope $"Bone '{bones[i]}' is named twice.");
		}
		let shares = scope List<double>();
		for (let vertex in mesh.vertices)
		{
			shares.Clear();
			for (let bone in bones)
			{
				let world = worlds[bone];
				let to = world.Point(.(doc.FindBone(bone).length, 0));
				let p = vertex.position;
				double ax = to.x - world.tx, ay = to.y - world.ty;
				let length = ax * ax + ay * ay;
				let along = length > 0 ? Math.Clamp(((p.x - world.tx) * ax + (p.y - world.ty) * ay) / length, 0.0, 1.0) : 0.0;
				let dx = p.x - world.tx - ax * along, dy = p.y - world.ty - ay * along;
				let near = dx * dx + dy * dy + 1;
				shares.Add(1 / (near * near));
			}
			// The largest first; equal shares keep the order named.
			let weights = scope List<Rig2DDocWeight>();
			defer { ClearAndDeleteItems!(weights); }
			let taken = scope List<int>();
			double total = 0;
			while (taken.Count < Math.Min(bones.Length, Rig2D.MaxInfluences))
			{
				int best = -1;
				for (int i < shares.Count)
					if (!taken.Contains(i) && (best < 0 || shares[i] > shares[best]))
						best = i;
				if (!taken.IsEmpty && shares[best] < (total + shares[best]) * 0.01)
					break;
				taken.Add(best);
				total += shares[best];
			}
			for (let i in taken)
				weights.Add(new Rig2DDocWeight(bones[i], Math.Max(Round((float)(shares[i] / total)), 0.0001f)));
			if (!Assign(vertex, weights, error))
				return false;
		}
		return true;
	});

	// ---- constraints ----

	/// Adds a constraint after the others, or replaces the one of its name in its place. Takes ownership.
	public bool PutConstraint(Rig2DDocConstraint constraint, String error)
	{
		bool taken = false;
		let ok = Edit(error, scope [&] () =>
		{
			if (!Usable(constraint.name, error) || Bone(constraint.bone, error) == null) return false;
			if (!constraint.child.IsEmpty && Bone(constraint.child, error) == null) return false;
			if (constraint.kind != .Limit && Bone(constraint.target, error) == null) return false;
			if (!Finite(error, constraint.mix, constraint.bend, constraint.mixRotate, constraint.mixTranslate, constraint.mixScale,
				constraint.offsetRotation, constraint.offset.x, constraint.offset.y, constraint.min, constraint.max))
				return false;
			let old = doc.FindConstraint(constraint.name);
			if (old != null)
			{
				doc.constraints[doc.constraints.IndexOf(old)] = constraint;
				delete old;
			}
			else
				doc.constraints.Add(constraint);
			taken = true;
			return true;
		});
		if (!taken)
			delete constraint;
		return ok;
	}

	bool ChangeConstraint(StringView name, String error, delegate bool(Rig2DDocConstraint) change) => Edit(error, scope [&] () =>
	{
		let constraint = doc.FindConstraint(name);
		if (constraint == null) return Fail(error, scope $"The rig has no constraint '{name}'.");
		return change(constraint);
	});

	/// Moves a constraint in the order they apply (0 first; clamped).
	public bool MoveConstraint(StringView name, int index, String error) => ChangeConstraint(name, error, scope [&] (c) =>
	{
		doc.constraints.Remove(c);
		doc.constraints.Insert(Math.Clamp(index, 0, doc.constraints.Count), c);
		return true;
	});

	public bool RenameConstraint(StringView from, StringView to, String error) => ChangeConstraint(from, error, scope [&] (c) =>
	{
		if (!Usable(to, error)) return false;
		if (from == to) return true;
		if (doc.FindConstraint(to) != null) return Fail(error, scope $"The rig has a constraint '{to}' already.");
		c.name.Set(to);
		return true;
	});

	public bool RemoveConstraint(StringView name, String error) => ChangeConstraint(name, error, scope [&] (c) =>
	{
		doc.constraints.Remove(c);
		delete c;
		return true;
	});

	// ---- the pose ----

	/// The setup pose, with `solve` after the constraints. False without a rig.
	public bool Evaluate(Rig2DPose into, bool solve = true)
	{
		if (Rig == null)
			return false;
		into.Reset(Rig);
		if (solve)
			into.Solve(Rig);
		else
			into.UpdateWorld(Rig);
		return true;
	}

	/// What a slot shows at setup under the edited skin, else the default skin's; null for nothing.
	public Rig2DAttachment Attachment(int32 slot, StringView name = default)
	{
		if (Rig == null || slot < 0 || slot >= Rig.slots.Count)
			return null;
		return Rig.FindAttachment(Rig.FindSkin(SkinName), slot, name.IsEmpty ? StringView(Rig.slots[slot].attachment) : name);
	}
}
