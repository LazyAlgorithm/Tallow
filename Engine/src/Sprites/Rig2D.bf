using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11: a 2D affine transform. x' = a*x + c*y + tx, y' = b*x + d*y + ty.
struct Affine2
{
	public float a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0;

	public this() { }

	/// Scale, then rotate (degrees, counterclockwise), then move.
	public static Affine2 FromPose(Rig2DTransform pose)
	{
		let radians = pose.rotation * (Math.PI_f / 180);
		let cos = Math.Cos(radians);
		let sin = Math.Sin(radians);
		Affine2 m = .();
		m.a = cos * pose.scaleX; m.b = sin * pose.scaleX;
		m.c = -sin * pose.scaleY; m.d = cos * pose.scaleY;
		m.tx = pose.x; m.ty = pose.y;
		return m;
	}

	/// `child` applied first, then this.
	public Affine2 Multiply(Affine2 child)
	{
		Affine2 m = .();
		m.a = a * child.a + c * child.b; m.b = b * child.a + d * child.b;
		m.c = a * child.c + c * child.d; m.d = b * child.c + d * child.d;
		m.tx = a * child.tx + c * child.ty + tx; m.ty = b * child.tx + d * child.ty + ty;
		return m;
	}

	public Vector2 Point(Vector2 p) => .(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty);

	public float Determinant => a * d - b * c;

	/// False (and `inverse` unchanged) when the transform flattens an axis.
	public bool TryInvert(out Affine2 inverse)
	{
		inverse = .();
		let det = Determinant;
		if (!det.IsFinite || Math.Abs(det) < 1.0e-12f)
			return false;
		inverse.a = d / det; inverse.b = -b / det;
		inverse.c = -c / det; inverse.d = a / det;
		inverse.tx = -(inverse.a * tx + inverse.c * ty);
		inverse.ty = -(inverse.b * tx + inverse.d * ty);
		return true;
	}
}

/// A bone's transform relative to its parent: rig units and degrees.
struct Rig2DTransform
{
	public float x = 0, y = 0, rotation = 0;
	public float scaleX = 1, scaleY = 1;

	public this() { }
}

/// A bone. Its origin is its pivot and its +X axis runs along its length.
class Rig2DBone
{
	public String name = new .() ~ delete _;
	/// -1 for a root. Always smaller than the bone's own index.
	public int32 parent = -1;
	public Rig2DTransform setup;
	public float length;
}

/// A place in the draw order that shows one attachment at a time.
class Rig2DSlot
{
	public String name = new .() ~ delete _;
	public int32 bone;
	/// The attachment shown at setup; empty shows none.
	public String attachment = new .() ~ delete _;
	public Color color = .White;
}

struct Rig2DInfluence
{
	public int32 bone;
	public float weight;
	/// The vertex in this bone's space at setup.
	public Vector2 local;
}

struct Rig2DVertex
{
	/// Texture coordinates, v 0 at the picture's top.
	public Vector2 uv;
	public int32 start;
	public int32 count;
}

/// A skin's picture for a slot, cooked to a weighted triangle mesh (a region attachment is a four-vertex mesh).
class Rig2DAttachment
{
	public int32 slot;
	public String name = new .() ~ delete _;
	/// A picture relative to the project; empty draws plain white, tinted by the slot.
	public String picture = new .() ~ delete _;
	public List<Rig2DVertex> vertices = new .() ~ delete _;
	public List<Rig2DInfluence> influences = new .() ~ delete _;
	public List<int32> triangles = new .() ~ delete _;
}

class Rig2DSkin
{
	public String name = new .() ~ delete _;
	public List<Rig2DAttachment> attachments = new .() ~ DeleteContainerAndItems!(_);

	public Rig2DAttachment Find(int32 slot, StringView name)
	{
		for (let attachment in attachments)
			if (attachment.slot == slot && attachment.name == name)
				return attachment;
		return null;
	}
}

enum Rig2DConstraintKind : uint8 { IK, Transform, Limit }

/// A constraint; they apply in file order after the local pose.
class Rig2DConstraint
{
	public Rig2DConstraintKind kind;
	public String name = new .() ~ delete _;
	/// The constrained bone (an IK chain's first).
	public int32 bone;
	/// A two-bone IK chain's second bone, a child of the first; -1 otherwise.
	public int32 child = -1;
	/// The bone IK reaches for or a transform constraint copies; -1 for a limit.
	public int32 target = -1;
	/// IK: how much of the solution is used.
	public float mix = 1;
	/// IK: +1 bends the second bone counterclockwise from the first, -1 clockwise.
	public float bend = 1;
	/// Transform: how much of the target's rotation, position and scale is taken.
	public float mixRotate, mixTranslate, mixScale;
	/// Transform: added to the target's rotation (degrees) and position (rig axes).
	public float offsetRotation;
	public Vector2 offset;
	/// Limit: the local rotation's range in degrees.
	public float min, max;
}

/// D11: a cooked 2D skeletal rig, compiled from `.trig2d` text and stored as `.trig2dc`.
/// See docs/2d-suite/evidence/d11/runtime.md.
class Rig2D
{
	public const uint16 FormatMajor = 1, FormatMinor = 0;
	public const int MaxBones = 256, MaxSlots = 256, MaxSkins = 64, MaxAttachments = 1024, MaxVertices = 4096,
		MaxIndices = 24576, MaxConstraints = 128, MaxInfluences = 4;
	/// Vertices and indices of all attachments together.
	public const int MaxRigVertices = 65536, MaxRigIndices = 393216;

	/// Rig units per metre.
	public float pixelsPerUnit = 100;
	/// The checksum of the source text it was cooked from.
	public uint32 sourceCrc;
	public List<Rig2DBone> bones = new .() ~ DeleteContainerAndItems!(_);
	public List<Rig2DSlot> slots = new .() ~ DeleteContainerAndItems!(_);
	public List<Rig2DSkin> skins = new .() ~ DeleteContainerAndItems!(_);
	public List<Rig2DConstraint> constraints = new .() ~ DeleteContainerAndItems!(_);

	public int32 FindBone(StringView name)
	{
		for (int32 i < (int32)bones.Count)
			if (bones[i].name == name) return i;
		return -1;
	}

	public int32 FindSlot(StringView name)
	{
		for (int32 i < (int32)slots.Count)
			if (slots[i].name == name) return i;
		return -1;
	}

	public int32 FindConstraint(StringView name)
	{
		for (int32 i < (int32)constraints.Count)
			if (constraints[i].name == name) return i;
		return -1;
	}

	public Rig2DSkin FindSkin(StringView name)
	{
		for (let skin in skins)
			if (skin.name == name) return skin;
		return null;
	}

	/// A slot's attachment under a skin: the skin's own, else the default skin's, else null.
	public Rig2DAttachment FindAttachment(Rig2DSkin skin, int32 slot, StringView name)
	{
		if (name.IsEmpty) return null;
		if (skin != null)
		{
			let own = skin.Find(slot, name);
			if (own != null) return own;
		}
		let fallback = FindSkin("default");
		return fallback != null ? fallback.Find(slot, name) : null;
	}

	/// True when `bone` is `ancestor` or below it.
	public bool Descends(int32 bone, int32 ancestor)
	{
		for (var at = bone; at >= 0; at = bones[at].parent)
			if (at == ancestor) return true;
		return false;
	}

	/// What must hold for a rig from either form.
	bool Validate(String error)
	{
		bool Fail(StringView message) { error.Append(message); return false; }
		if (!pixelsPerUnit.IsFinite || pixelsPerUnit <= 0) return Fail("Pixels per unit must be positive.");
		if (bones.IsEmpty || bones.Count > MaxBones) return Fail("A rig needs 1 to 256 bones.");
		if (slots.Count > MaxSlots || skins.Count > MaxSkins || constraints.Count > MaxConstraints) return Fail("The rig has too many slots, skins or constraints.");
		for (int32 i < (int32)bones.Count)
		{
			let bone = bones[i];
			if (!SpriteSheet.IsValidName(bone.name) || FindBone(bone.name) != i) { error.AppendF("Bone name '{}' is unusable or repeated.", bone.name); return false; }
			if (bone.parent < -1 || bone.parent >= i) { error.AppendF("Bone '{}' must follow its parent.", bone.name); return false; }
			if (bone.length < 0) { error.AppendF("Bone '{}' has a negative length.", bone.name); return false; }
		}
		for (int32 i < (int32)slots.Count)
		{
			let slot = slots[i];
			if (!SpriteSheet.IsValidName(slot.name) || FindSlot(slot.name) != i) { error.AppendF("Slot name '{}' is unusable or repeated.", slot.name); return false; }
			if (slot.bone < 0 || slot.bone >= bones.Count) { error.AppendF("Slot '{}' has no bone.", slot.name); return false; }
		}
		if (FindSkin("default") == null) return Fail("A rig needs a skin named \"default\".");
		int vertices = 0, indices = 0;
		for (let skin in skins)
		{
			if (!SpriteSheet.IsValidName(skin.name) || FindSkin(skin.name) != skin) { error.AppendF("Skin name '{}' is unusable or repeated.", skin.name); return false; }
			if (skin.attachments.Count > MaxAttachments) { error.AppendF("Skin '{}' has too many attachments.", skin.name); return false; }
			for (let a in skin.attachments)
			{
				bool Bad(StringView message) { error.AppendF("Attachment '{}' of skin '{}' {}.", a.name, skin.name, message); return false; }
				if (a.slot < 0 || a.slot >= slots.Count) return Bad("has no slot");
				if (!SpriteSheet.IsValidName(a.name) || skin.Find(a.slot, a.name) != a) return Bad("has an unusable or repeated name");
				if (!a.picture.IsEmpty && !SpriteSheet.IsValidSource(a.picture)) return Bad("has a picture path that leaves the project");
				if (a.vertices.Count < 3 || a.vertices.Count > MaxVertices) return Bad("needs 3 to 4096 vertices");
				if (a.triangles.IsEmpty || a.triangles.Count > MaxIndices || a.triangles.Count % 3 != 0) return Bad("needs 1 to 8192 triangles");
				for (let index in a.triangles)
					if (index < 0 || index >= a.vertices.Count) return Bad("has a triangle that names a missing vertex");
				for (let v in a.vertices)
				{
					if (v.count < 1 || v.count > MaxInfluences || v.start < 0 || v.start > a.influences.Count - v.count) return Bad("has a vertex without 1 to 4 bone weights");
					float total = 0;
					for (int32 i < v.count)
					{
						let influence = a.influences[v.start + i];
						if (influence.bone < 0 || influence.bone >= bones.Count || !(influence.weight > 0 && influence.weight <= 1.0001f)) return Bad("has a bad bone weight");
						for (int32 j < i)
							if (a.influences[v.start + j].bone == influence.bone) return Bad("weights a vertex to one bone twice");
						total += influence.weight;
					}
					if (Math.Abs(total - 1) > 0.001f) return Bad("has weights that do not add up to 1");
				}
				vertices += a.vertices.Count;
				indices += a.triangles.Count;
			}
		}
		if (vertices > MaxRigVertices || indices > MaxRigIndices) return Fail("The rig's meshes are too large.");
		for (int32 i < (int32)slots.Count)
		{
			let slot = slots[i];
			if (slot.attachment.IsEmpty) continue;
			bool found = false;
			for (let skin in skins)
				found |= skin.Find(i, slot.attachment) != null;
			if (!found) { error.AppendF("Slot '{}' shows '{}', which no skin has.", slot.name, slot.attachment); return false; }
		}
		for (int32 i < (int32)constraints.Count)
		{
			let c = constraints[i];
			bool Bad(StringView message) { error.AppendF("Constraint '{}' {}.", c.name, message); return false; }
			if (!SpriteSheet.IsValidName(c.name) || FindConstraint(c.name) != i) return Bad("has an unusable or repeated name");
			if (c.bone < 0 || c.bone >= bones.Count) return Bad("has no bone");
			if (c.kind == .Limit)
			{
				if (c.target != -1 || c.child != -1 || !(c.max >= c.min && c.max - c.min <= 360)) return Bad("needs a range of at most 360 degrees, smallest first");
				continue;
			}
			if (c.target < 0 || c.target >= bones.Count) return Bad("has no target bone");
			// A target moved by the constrained bone would chase itself.
			if (Descends(c.target, c.bone)) return Bad("targets a bone it moves");
			if (c.kind == .Transform)
			{
				if (c.child != -1 || !Unit(c.mixRotate) || !Unit(c.mixTranslate) || !Unit(c.mixScale)) return Bad("has a mix outside 0 to 1");
				continue;
			}
			if (!Unit(c.mix) || (c.bend != 1 && c.bend != -1)) return Bad("needs a mix of 0 to 1 and a bend of 1 or -1");
			let first = bones[c.bone];
			if (c.child == -1)
				continue;
			if (c.child < 0 || c.child >= bones.Count || bones[c.child].parent != c.bone) return Bad("needs its second bone to be a child of its first");
			let second = bones[c.child];
			if (Math.Abs(Math.Abs(first.setup.scaleX) - Math.Abs(first.setup.scaleY)) > 1.0e-5f || first.setup.scaleX == 0)
				return Bad("needs the first bone of a two-bone chain scaled evenly");
			if ((second.setup.x == 0 && second.setup.y == 0) || second.length <= 0 || second.setup.scaleX == 0)
				return Bad("needs two bones with length");
		}
		return true;
	}

	static bool Unit(float v) => v >= 0 && v <= 1;

	// ---- source text ----

	/// The checksum of a source text, ignoring a byte order mark and carriage returns (loose and packed reads agree).
	public static uint32 SourceChecksum(StringView text)
	{
		let clean = scope String();
		Normalize(text, clean);
		return PackFile.Crc32(.((uint8*)clean.Ptr, clean.Length));
	}

	static void Normalize(StringView text, String outText)
	{
		var text;
		if (text.StartsWith("\u{FEFF}"))
			text = text.Substring(3);
		for (let c in text.RawChars)
			if (c != '\r') outText.Append(c);
	}

	/// Replaces this rig with the compiled source; on failure nothing changes. The same text always compiles to the
	/// same rig.
	public bool Compile(StringView text, String error)
	{
		let built = scope Rig2D();
		let clean = scope String();
		Normalize(text, clean);
		if (!built.CompileInto(clean, error)) return false;
		built.sourceCrc = PackFile.Crc32(.((uint8*)clean.Ptr, clean.Length));
		Take(built);
		return true;
	}

	void Take(Rig2D other)
	{
		pixelsPerUnit = other.pixelsPerUnit;
		sourceCrc = other.sourceCrc;
		Swap!(bones, other.bones);
		Swap!(slots, other.slots);
		Swap!(skins, other.skins);
		Swap!(constraints, other.constraints);
	}

	bool CompileInto(StringView text, String error)
	{
		let line = scope SpriteSheet.Line();
		int number = 0, header = 0;
		// Sections come in order, so every name used is already declared.
		int section = 0;
		Rig2DSkin skin = null;
		Rig2DAttachment mesh = null;
		let setupWorld = scope List<Affine2>();

		bool Fail(StringView message) { error.AppendF("Rig line {}: {}", number, message); return false; }

		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) return Fail("unterminated text.");
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			if (header == 0)
			{
				let major = line.Int(), minor = line.Int();
				if (key != "trig2d" || !line.Done) { error.Append("Not a 2D rig: the 'trig2d' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("2D rig format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header == 1)
			{
				pixelsPerUnit = line.Float();
				if (key != "ppu" || !line.Done || pixelsPerUnit <= 0) return Fail("expected 'ppu' and a positive number.");
				header++;
				continue;
			}
			if (key == "bone")
			{
				if (section > 0) return Fail("bones come before slots, skins and constraints.");
				if (bones.Count >= MaxBones) return Fail("too many bones.");
				let bone = new Rig2DBone();
				bones.Add(bone);
				let name = line.Quoted();
				bone.name.Set(name);
				let parent = line.Quoted();
				bone.setup.x = line.Float(); bone.setup.y = line.Float(); bone.setup.rotation = line.Float();
				bone.setup.scaleX = line.Float(); bone.setup.scaleY = line.Float();
				bone.length = line.Float();
				if (!line.Done || name.IsEmpty) return Fail("a bone is: name, parent, x y rotation scaleX scaleY length.");
				if (!parent.IsEmpty)
				{
					bone.parent = FindBone(parent);
					if (bone.parent < 0 || bone.parent == bones.Count - 1) return Fail("the parent bone must be declared first.");
				}
				let local = Affine2.FromPose(bone.setup);
				setupWorld.Add(bone.parent < 0 ? local : setupWorld[bone.parent].Multiply(local));
			}
			else if (key == "slot")
			{
				if (section > 1) return Fail("slots come before skins and constraints.");
				section = 1;
				if (slots.Count >= MaxSlots) return Fail("too many slots.");
				let slot = new Rig2DSlot();
				slots.Add(slot);
				let name = line.Quoted();
				slot.name.Set(name);
				slot.bone = FindBone(line.Quoted());
				let attachment = line.Quoted();
				slot.attachment.Set(attachment);
				if (line.More)
				{
					line.Expect("color");
					slot.color.r = line.Float(); slot.color.g = line.Float(); slot.color.b = line.Float(); slot.color.a = line.Float();
				}
				if (!line.Done || slot.bone < 0) return Fail("a slot is: name, a declared bone, attachment, optional color r g b a.");
			}
			else if (key == "skin")
			{
				if (section > 2) return Fail("skins come before constraints.");
				section = 2;
				if (skins.Count >= MaxSkins) return Fail("too many skins.");
				if (mesh != null && !FinishMesh(mesh, error)) return false;
				mesh = null;
				skin = new Rig2DSkin();
				skins.Add(skin);
				let name = line.Quoted();
				skin.name.Set(name);
				if (!line.Done) return Fail("a skin is a name.");
			}
			else if (key == "region" || key == "mesh")
			{
				if (section != 2) return Fail("attachments belong under a skin.");
				if (skin.attachments.Count >= MaxAttachments) return Fail("too many attachments.");
				if (mesh != null && !FinishMesh(mesh, error)) return false;
				mesh = null;
				let a = new Rig2DAttachment();
				skin.attachments.Add(a);
				a.slot = FindSlot(line.Quoted());
				let name = line.Quoted();
				a.name.Set(name);
				let picture = line.Quoted();
				a.picture.Set(picture);
				if (a.slot < 0) return Fail("the slot is not declared.");
				if (key == "mesh")
				{
					if (!line.Done) return Fail("a mesh is: slot, name, picture.");
					mesh = a;
					continue;
				}
				line.Expect("uv");
				let u0 = line.Float(), v0 = line.Float(), u1 = line.Float(), v1 = line.Float();
				line.Expect("at");
				Rig2DTransform at = .();
				at.x = line.Float(); at.y = line.Float(); at.rotation = line.Float();
				line.Expect("size");
				let width = line.Float(), height = line.Float();
				line.Expect("pivot");
				let pivotX = line.Float(), pivotY = line.Float();
				if (!line.Done || !(width > 0 && height > 0)) return Fail("a region is: slot, name, picture, uv u0 v0 u1 v1, at x y rotation, size w h, pivot x y.");
				// Bottom-left, bottom-right, top-right, top-left, rigid on the slot's bone.
				let local = Affine2.FromPose(at);
				let left = -pivotX * width, bottom = -pivotY * height;
				Vector2[4] corners = .(.(left, bottom), .(left + width, bottom), .(left + width, bottom + height), .(left, bottom + height));
				Vector2[4] uvs = .(.(u0, v1), .(u1, v1), .(u1, v0), .(u0, v0));
				for (int32 i < 4)
				{
					a.vertices.Add(.() { uv = uvs[i], start = i, count = 1 });
					a.influences.Add(.() { bone = slots[a.slot].bone, weight = 1, local = local.Point(corners[i]) });
				}
				for (let index in int32[6](0, 1, 2, 0, 2, 3))
					a.triangles.Add(index);
			}
			else if (key == "v")
			{
				if (mesh == null || !mesh.triangles.IsEmpty) return Fail("vertices follow their mesh, before its triangles.");
				if (mesh.vertices.Count >= MaxVertices) return Fail("too many vertices.");
				let position = Vector2(line.Float(), line.Float());
				Rig2DVertex vertex = default;
				vertex.uv.x = line.Float(); vertex.uv.y = line.Float();
				vertex.start = (int32)mesh.influences.Count;
				float total = 0;
				while (line.More)
				{
					Rig2DInfluence influence = default;
					influence.bone = FindBone(line.Quoted());
					influence.weight = line.Float();
					if (influence.bone < 0 || !(influence.weight > 0) || vertex.count >= MaxInfluences) return Fail("a vertex takes up to 4 declared bones, each with a positive weight.");
					mesh.influences.Add(influence);
					vertex.count++;
					total += influence.weight;
				}
				if (!line.Done) return Fail("a vertex is: x y u v, then bone and weight pairs.");
				// No weights: rigid on the slot's bone.
				if (vertex.count == 0)
				{
					mesh.influences.Add(.() { bone = slots[mesh.slot].bone, weight = 1 });
					vertex.count = 1;
					total = 1;
				}
				if (!total.IsFinite) return Fail("the weights are too large.");
				// Weights are normalized; the position (rig space at setup) is kept in each bone's space.
				for (int32 i < vertex.count)
				{
					var influence = ref mesh.influences[vertex.start + i];
					influence.weight /= total;
					if (!setupWorld[influence.bone].TryInvert(let inverse)) return Fail("a weighted bone has no area at setup (zero scale).");
					influence.local = inverse.Point(position);
					if (!influence.local.x.IsFinite || !influence.local.y.IsFinite) return Fail("the vertex is out of range.");
				}
				mesh.vertices.Add(vertex);
			}
			else if (key == "tri")
			{
				if (mesh == null) return Fail("triangles follow their mesh.");
				if (mesh.triangles.Count + 3 > MaxIndices) return Fail("too many triangles.");
				for (int i < 3)
					mesh.triangles.Add(line.Int());
				if (!line.Done) return Fail("a triangle is three vertex numbers.");
			}
			else if (key == "ik" || key == "transform" || key == "limit")
			{
				section = 3;
				if (constraints.Count >= MaxConstraints) return Fail("too many constraints.");
				if (mesh != null && !FinishMesh(mesh, error)) return false;
				mesh = null;
				let c = new Rig2DConstraint();
				constraints.Add(c);
				let name = line.Quoted();
				c.name.Set(name);
				if (key == "ik")
				{
					c.kind = .IK;
					line.Expect("target"); c.target = FindBone(line.Quoted());
					line.Expect("mix"); c.mix = line.Float();
					line.Expect("bend"); c.bend = line.Float();
					line.Expect("bones"); c.bone = FindBone(line.Quoted());
					bool known = true;
					if (line.More)
					{
						c.child = FindBone(line.Quoted());
						known = c.child >= 0;
					}
					if (!line.Done || !known || c.bone < 0 || c.target < 0) return Fail("ik is: name, target bone, mix m, bend 1 or -1, bones first [second].");
				}
				else if (key == "transform")
				{
					c.kind = .Transform;
					line.Expect("bone"); c.bone = FindBone(line.Quoted());
					line.Expect("target"); c.target = FindBone(line.Quoted());
					line.Expect("mix"); c.mixRotate = line.Float(); c.mixTranslate = line.Float(); c.mixScale = line.Float();
					line.Expect("offset"); c.offsetRotation = line.Float(); c.offset.x = line.Float(); c.offset.y = line.Float();
					if (!line.Done || c.bone < 0 || c.target < 0) return Fail("transform is: name, bone b, target t, mix rotate translate scale, offset rotation x y.");
				}
				else
				{
					c.kind = .Limit;
					line.Expect("bone"); c.bone = FindBone(line.Quoted());
					line.Expect("range"); c.min = line.Float(); c.max = line.Float();
					if (!line.Done || c.bone < 0) return Fail("limit is: name, bone b, range min max.");
				}
			}
			else
				return Fail("unknown line.");
		}
		if (header < 2) { error.Append("The 2D rig is incomplete."); return false; }
		if (mesh != null && !FinishMesh(mesh, error)) return false;
		return Validate(error);
	}

	static bool FinishMesh(Rig2DAttachment mesh, String error)
	{
		if (mesh.vertices.Count >= 3 && !mesh.triangles.IsEmpty)
			return true;
		error.AppendF("Rig mesh '{}' needs at least 3 vertices and a triangle.", mesh.name);
		return false;
	}

	// ---- cooked form ----

	/// Appends the cooked bytes. Deterministic: the same rig always gives the same bytes.
	public void Serialize(List<uint8> data)
	{
		let start = data.Count;
		data.AddRange(Span<uint8>((uint8*)"TRG2", 4));
		SpriteAtlas.Put16(data, FormatMajor);
		SpriteAtlas.Put16(data, FormatMinor);
		SpriteAtlas.Put32(data, sourceCrc);
		SpriteAtlas.PutF(data, pixelsPerUnit);
		SpriteAtlas.Put32(data, (uint32)bones.Count);
		for (let bone in bones)
		{
			SpriteAtlas.PutStr(data, bone.name);
			SpriteAtlas.PutI(data, bone.parent);
			let s = bone.setup;
			for (let v in float[6](s.x, s.y, s.rotation, s.scaleX, s.scaleY, bone.length))
				SpriteAtlas.PutF(data, v);
		}
		SpriteAtlas.Put32(data, (uint32)slots.Count);
		for (let slot in slots)
		{
			SpriteAtlas.PutStr(data, slot.name);
			SpriteAtlas.PutI(data, slot.bone);
			SpriteAtlas.PutStr(data, slot.attachment);
			let c = slot.color;
			for (let v in float[4](c.r, c.g, c.b, c.a))
				SpriteAtlas.PutF(data, v);
		}
		SpriteAtlas.Put32(data, (uint32)skins.Count);
		for (let skin in skins)
		{
			SpriteAtlas.PutStr(data, skin.name);
			SpriteAtlas.Put32(data, (uint32)skin.attachments.Count);
			for (let a in skin.attachments)
			{
				SpriteAtlas.PutI(data, a.slot);
				SpriteAtlas.PutStr(data, a.name);
				SpriteAtlas.PutStr(data, a.picture);
				SpriteAtlas.Put32(data, (uint32)a.vertices.Count);
				for (let v in a.vertices)
				{
					SpriteAtlas.PutF(data, v.uv.x); SpriteAtlas.PutF(data, v.uv.y);
					SpriteAtlas.PutI(data, v.count);
					for (int32 i < v.count)
					{
						let influence = a.influences[v.start + i];
						SpriteAtlas.PutI(data, influence.bone);
						SpriteAtlas.PutF(data, influence.weight);
						SpriteAtlas.PutF(data, influence.local.x); SpriteAtlas.PutF(data, influence.local.y);
					}
				}
				SpriteAtlas.Put32(data, (uint32)a.triangles.Count);
				for (let index in a.triangles)
					SpriteAtlas.PutI(data, index);
			}
		}
		SpriteAtlas.Put32(data, (uint32)constraints.Count);
		for (let c in constraints)
		{
			SpriteAtlas.Put8(data, (uint8)c.kind);
			SpriteAtlas.PutStr(data, c.name);
			SpriteAtlas.PutI(data, c.bone); SpriteAtlas.PutI(data, c.child); SpriteAtlas.PutI(data, c.target);
			for (let v in float[10](c.mix, c.bend, c.mixRotate, c.mixTranslate, c.mixScale, c.offsetRotation, c.offset.x, c.offset.y, c.min, c.max))
				SpriteAtlas.PutF(data, v);
		}
		SpriteAtlas.Put32(data, PackFile.Crc32(.(data.Ptr + start, data.Count - start)));
	}

	bool ParseInto(Span<uint8> data, String error)
	{
		if (data.Length < 12 || StringView((char8*)data.Ptr, 4) != "TRG2") { error.Append("Not a cooked 2D rig."); return false; }
		SpriteAtlas.Reader r = .() { data = .(data.Ptr, data.Length - 4), at = 4 };
		let major = r.U16(), minor = r.U16();
		if (major != FormatMajor || minor != FormatMinor)
		{
			error.AppendF("Cooked 2D rig format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
			return false;
		}
		SpriteAtlas.Reader tail = .() { data = data, at = data.Length - 4 };
		if (tail.U32() != PackFile.Crc32(.(data.Ptr, data.Length - 4))) { error.Append("The cooked 2D rig is damaged (checksum)."); return false; }

		bool Damaged() { error.Append("The cooked 2D rig is malformed."); return false; }
		sourceCrc = r.U32();
		pixelsPerUnit = r.F();
		let boneCount = r.U32();
		if (r.bad || boneCount > MaxBones) return Damaged();
		for (uint32 i < boneCount)
		{
			let bone = new Rig2DBone();
			bones.Add(bone);
			bone.name.Set(r.Str(1024));
			bone.parent = r.I32();
			bone.setup.x = r.F(); bone.setup.y = r.F(); bone.setup.rotation = r.F();
			bone.setup.scaleX = r.F(); bone.setup.scaleY = r.F();
			bone.length = r.F();
		}
		let slotCount = r.U32();
		if (r.bad || slotCount > MaxSlots) return Damaged();
		for (uint32 i < slotCount)
		{
			let slot = new Rig2DSlot();
			slots.Add(slot);
			slot.name.Set(r.Str(1024));
			slot.bone = r.I32();
			slot.attachment.Set(r.Str(1024));
			slot.color.r = r.F(); slot.color.g = r.F(); slot.color.b = r.F(); slot.color.a = r.F();
		}
		let skinCount = r.U32();
		if (r.bad || skinCount > MaxSkins) return Damaged();
		int totalVertices = 0, totalIndices = 0;
		for (uint32 i < skinCount)
		{
			let skin = new Rig2DSkin();
			skins.Add(skin);
			skin.name.Set(r.Str(1024));
			let attachmentCount = r.U32();
			if (r.bad || attachmentCount > MaxAttachments) return Damaged();
			for (uint32 j < attachmentCount)
			{
				let a = new Rig2DAttachment();
				skin.attachments.Add(a);
				a.slot = r.I32();
				a.name.Set(r.Str(1024));
				a.picture.Set(r.Str(1024));
				let vertexCount = r.U32();
				if (r.bad || vertexCount > MaxVertices) return Damaged();
				totalVertices += (int)vertexCount;
				if (totalVertices > MaxRigVertices) return Damaged();
				for (uint32 k < vertexCount)
				{
					Rig2DVertex v = default;
					v.uv.x = r.F(); v.uv.y = r.F();
					v.count = r.I32();
					v.start = (int32)a.influences.Count;
					if (r.bad || v.count < 1 || v.count > MaxInfluences) return Damaged();
					for (int32 n < v.count)
					{
						Rig2DInfluence influence = default;
						influence.bone = r.I32();
						influence.weight = r.F();
						influence.local.x = r.F(); influence.local.y = r.F();
						a.influences.Add(influence);
					}
					a.vertices.Add(v);
				}
				let indexCount = r.U32();
				if (r.bad || indexCount > MaxIndices) return Damaged();
				totalIndices += (int)indexCount;
				if (totalIndices > MaxRigIndices) return Damaged();
				for (uint32 k < indexCount)
					a.triangles.Add(r.I32());
			}
		}
		let constraintCount = r.U32();
		if (r.bad || constraintCount > MaxConstraints) return Damaged();
		for (uint32 i < constraintCount)
		{
			let c = new Rig2DConstraint();
			constraints.Add(c);
			let kind = r.U8();
			if (kind > (uint8)Rig2DConstraintKind.Limit) return Damaged();
			c.kind = (.)kind;
			c.name.Set(r.Str(1024));
			c.bone = r.I32(); c.child = r.I32(); c.target = r.I32();
			c.mix = r.F(); c.bend = r.F(); c.mixRotate = r.F(); c.mixTranslate = r.F(); c.mixScale = r.F();
			c.offsetRotation = r.F(); c.offset.x = r.F(); c.offset.y = r.F(); c.min = r.F(); c.max = r.F();
		}
		if (r.bad || r.at != r.data.Length) return Damaged();
		return Validate(error);
	}

	/// Replaces this rig with the parsed cooked bytes; on failure nothing changes.
	public bool Parse(Span<uint8> data, String error)
	{
		let parsed = scope Rig2D();
		if (!parsed.ParseInto(data, error)) return false;
		Take(parsed);
		return true;
	}

	// ---- files ----

	/// Compiles `Rigs/hero.trig2d` and writes `Rigs/hero.trig2dc` beside it (left alone when already current).
	public static bool Cook(StringView path, String error)
	{
		let text = scope String();
		if (!(AssetPack.ReadAllText(path, text) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		let rig = scope Rig2D();
		if (!rig.Compile(text, error)) return false;
		let data = scope List<uint8>();
		rig.Serialize(data);
		let cooked = scope $"{path}c";
		let old = scope List<uint8>();
		if (File.ReadAll(cooked, old) case .Ok && old.Count == data.Count && Internal.MemCmp(old.Ptr, data.Ptr, data.Count) == 0)
			return true;
		if (!AtomicFile.Write(cooked, .((char8*)data.Ptr, data.Count), "cooked 2D rig")) { error.AppendF("Could not write {}.", cooked); return false; }
		SpriteAssets.Invalidate();
		return true;
	}

	/// The export's rig step (`--cook-rigs2d`): cooks every `.trig2d` under the staging folder's Assets.
	public static int CookFolder(StringView staging)
	{
		let found = scope List<String>();
		defer { ClearAndDeleteItems!(found); }
		let folders = scope List<String>();
		defer { ClearAndDeleteItems!(folders); }
		folders.Add(new $"{staging}/Assets");
		for (int at = 0; at < folders.Count; at++)
		{
			for (let entry in Directory.EnumerateFiles(folders[at]))
			{
				let file = entry.GetFilePath(.. new .());
				if (file.EndsWith(".trig2d")) found.Add(file); else delete file;
			}
			for (let entry in Directory.EnumerateDirectories(folders[at]))
				folders.Add(entry.GetFilePath(.. new .()));
		}
		found.Sort(scope (a, b) => StringView.Compare(a, b));
		int failed = 0;
		for (let path in found)
		{
			let error = scope String();
			if (!Cook(path, error))
			{
				failed++;
				Console.Error.WriteLine(scope $"cook-rigs2d: {path}: {error}");
			}
		}
		Console.WriteLine(scope $"cook-rigs2d: {found.Count - failed} of {found.Count} rigs cooked");
		return failed == 0 ? 0 : 1;
	}

	/// Loads a rig, loose or packed, from its source path: the cooked file when it matches the source (or there is no
	/// source), else the source compiled now. `error` receives why, also for a cooked file that had to be passed over.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		let hasSource = AssetPack.Exists(path) && AssetPack.ReadAllText(path, text) case .Ok;
		let cooked = scope $"{path}c";
		if (AssetPack.Exists(cooked))
		{
			let data = scope List<uint8>();
			let parsed = scope Rig2D();
			if (!(AssetPack.ReadAll(cooked, data) case .Ok))
				error.AppendF("Could not read {}.", cooked);
			else if (parsed.Parse(data, error) && (!hasSource || parsed.sourceCrc == SourceChecksum(text)))
			{
				Take(parsed);
				return true;
			}
		}
		if (!hasSource) { if (error.IsEmpty) error.AppendF("Could not read {}.", path); return false; }
		// Why the cooked file was passed over, then anything wrong with the source.
		if (!error.IsEmpty) error.Append(' ');
		return Compile(text, error);
	}

	// ---- cache ----

	static Dictionary<String, Rig2D> sCache = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	/// Drops every cached rig (SpriteAssets.Invalidate).
	public static void Invalidate()
	{
		for (let entry in sCache) { delete entry.key; delete entry.value; }
		sCache.Clear();
	}

	/// Loads (and caches) a rig relative to the project. Null, with one warning, when it cannot be loaded. The rig is
	/// only valid until the cache is next dropped.
	public static Rig2D Get(StringView reference)
	{
		if (reference.IsEmpty)
			return null;
		if (sCache.TryGetValueAlt(reference, let cached))
			return cached;
		var rig = new Rig2D();
		let error = scope String();
		if (!rig.Load(Assets.ResolvePath(reference, .. scope .()), error))
			DeleteAndNullify!(rig);
		if (!error.IsEmpty)
			SpriteAssets.Warn(scope $"{reference}: {error}");
		sCache[new String(reference)] = rig;
		return rig;
	}
}
