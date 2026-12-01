using System;
using System.Collections;

namespace Tallow;

class Rig2DDocBone
{
	public String name = new .() ~ delete _;
	/// Empty for a root.
	public String parent = new .() ~ delete _;
	public Rig2DTransform setup;
	public float length;
}

class Rig2DDocSlot
{
	public String name = new .() ~ delete _;
	public String bone = new .() ~ delete _;
	/// The attachment shown at setup; empty shows none.
	public String attachment = new .() ~ delete _;
	public Color color = .White;
}

/// A bone's share of a vertex, as written (compiling normalizes the shares).
class Rig2DDocWeight
{
	public String bone = new .() ~ delete _;
	public float weight;

	public this() { }
	public this(StringView bone, float weight) { this.bone.Set(bone); this.weight = weight; }
}

class Rig2DDocVertex
{
	/// In rig space at the setup pose.
	public Vector2 position;
	/// v 0 at the picture's top.
	public Vector2 uv;
	/// Empty: the vertex follows the slot's bone.
	public List<Rig2DDocWeight> weights = new .() ~ DeleteContainerAndItems!(_);
}

/// A `region` or a `mesh` attachment as written.
class Rig2DDocAttachment
{
	public bool isMesh;
	public String slot = new .() ~ delete _;
	public String name = new .() ~ delete _;
	public String picture = new .() ~ delete _;
	// Region: the picture rectangle, its place on the slot's bone, size and pivot.
	public float u0 = 0, v0 = 0, u1 = 1, v1 = 1;
	public Rig2DTransform at;
	public Vector2 size;
	public Vector2 pivot = .(0.5f, 0.5f);
	// Mesh.
	public List<Rig2DDocVertex> vertices = new .() ~ DeleteContainerAndItems!(_);
	public List<int32> triangles = new .() ~ delete _;

	public Rig2DDocAttachment Clone()
	{
		let copy = new Rig2DDocAttachment();
		copy.isMesh = isMesh;
		copy.slot.Set(slot);
		copy.name.Set(name);
		copy.picture.Set(picture);
		copy.u0 = u0; copy.v0 = v0; copy.u1 = u1; copy.v1 = v1;
		copy.at = at;
		copy.size = size;
		copy.pivot = pivot;
		for (let vertex in vertices)
		{
			let v = new Rig2DDocVertex();
			v.position = vertex.position;
			v.uv = vertex.uv;
			for (let weight in vertex.weights)
				v.weights.Add(new Rig2DDocWeight(weight.bone, weight.weight));
			copy.vertices.Add(v);
		}
		copy.triangles.AddRange(triangles);
		return copy;
	}
}

class Rig2DDocSkin
{
	public String name = new .() ~ delete _;
	public List<Rig2DDocAttachment> attachments = new .() ~ DeleteContainerAndItems!(_);

	public Rig2DDocAttachment Find(StringView slot, StringView name)
	{
		for (let attachment in attachments)
			if (attachment.slot == slot && attachment.name == name)
				return attachment;
		return null;
	}
}

class Rig2DDocConstraint
{
	public Rig2DConstraintKind kind;
	public String name = new .() ~ delete _;
	/// The constrained bone (an IK chain's first).
	public String bone = new .() ~ delete _;
	/// A two-bone IK chain's second bone; empty otherwise.
	public String child = new .() ~ delete _;
	/// IK and transform; empty for a limit.
	public String target = new .() ~ delete _;
	public float mix = 1, bend = 1;
	public float mixRotate, mixTranslate, mixScale;
	public float offsetRotation;
	public Vector2 offset;
	public float min, max;

	public bool Uses(StringView name) => bone == name || child == name || target == name;
}

/// D11a: a `.trig2d` source as editable records, keeping what compiling loses (regions, rig-space vertices, names).
/// Reading takes text `Rig2D.Compile` accepts; the format has no comments, so writing it back loses only the layout
/// of the lines and the spelling of numbers. See docs/2d-suite/evidence/d11a/rig-editor.md.
class Rig2DDocument
{
	public float pixelsPerUnit = 100;
	/// Parents come before their children.
	public List<Rig2DDocBone> bones = new .() ~ DeleteContainerAndItems!(_);
	/// In draw order.
	public List<Rig2DDocSlot> slots = new .() ~ DeleteContainerAndItems!(_);
	public List<Rig2DDocSkin> skins = new .() ~ DeleteContainerAndItems!(_);
	/// In the order they apply.
	public List<Rig2DDocConstraint> constraints = new .() ~ DeleteContainerAndItems!(_);

	public Rig2DDocBone FindBone(StringView name)
	{
		for (let bone in bones)
			if (bone.name == name) return bone;
		return null;
	}

	public Rig2DDocSlot FindSlot(StringView name)
	{
		for (let slot in slots)
			if (slot.name == name) return slot;
		return null;
	}

	public Rig2DDocSkin FindSkin(StringView name)
	{
		for (let skin in skins)
			if (skin.name == name) return skin;
		return null;
	}

	public Rig2DDocConstraint FindConstraint(StringView name)
	{
		for (let constraint in constraints)
			if (constraint.name == name) return constraint;
		return null;
	}

	/// Each bone's rig-space transform at setup (no constraints), by bone name. Keys are the bones' own names.
	public void SetupWorlds(Dictionary<StringView, Affine2> into)
	{
		for (let bone in bones)
		{
			let local = Affine2.FromPose(bone.setup);
			if (!bone.parent.IsEmpty && into.TryGetValue(bone.parent, let parent))
				into[bone.name] = parent.Multiply(local);
			else
				into[bone.name] = local;
		}
	}

	/// Moves parents before their children, otherwise keeping the order.
	public void SortBones()
	{
		let sorted = scope List<Rig2DDocBone>();
		let placed = scope HashSet<Rig2DDocBone>();
		void Place(Rig2DDocBone bone, int depth)
		{
			if (placed.Contains(bone) || depth > bones.Count)
				return;
			let parent = bone.parent.IsEmpty ? null : FindBone(bone.parent);
			if (parent != null)
				Place(parent, depth + 1);
			if (placed.Add(bone))
				sorted.Add(bone);
		}
		for (let bone in bones)
			Place(bone, 0);
		bones.Clear();
		bones.AddRange(sorted);
	}

	public void Clear()
	{
		pixelsPerUnit = 100;
		ClearAndDeleteItems!(bones);
		ClearAndDeleteItems!(slots);
		ClearAndDeleteItems!(skins);
		ClearAndDeleteItems!(constraints);
	}

	// ---- reading ----

	/// A line's part after `region "slot" "name" "picture"`.
	public static void ReadRegion(SpriteSheet.Line line, Rig2DDocAttachment into)
	{
		line.Expect("uv");
		into.u0 = line.Float(); into.v0 = line.Float(); into.u1 = line.Float(); into.v1 = line.Float();
		line.Expect("at");
		into.at = .();
		into.at.x = line.Float(); into.at.y = line.Float(); into.at.rotation = line.Float();
		line.Expect("size");
		into.size.x = line.Float(); into.size.y = line.Float();
		line.Expect("pivot");
		into.pivot.x = line.Float(); into.pivot.y = line.Float();
	}

	/// A vertex's `["bone" weight]...`.
	public static void ReadWeights(SpriteSheet.Line line, List<Rig2DDocWeight> into)
	{
		while (line.More)
		{
			let weight = new Rig2DDocWeight();
			weight.bone.Set(line.Quoted());
			weight.weight = line.Float();
			into.Add(weight);
		}
	}

	/// A line's part after `ik`, `transform` or `limit`.
	public static void ReadConstraint(StringView key, SpriteSheet.Line line, Rig2DDocConstraint c)
	{
		c.name.Set(line.Quoted());
		if (key == "ik")
		{
			c.kind = .IK;
			line.Expect("target"); c.target.Set(line.Quoted());
			line.Expect("mix"); c.mix = line.Float();
			line.Expect("bend"); c.bend = line.Float();
			line.Expect("bones"); c.bone.Set(line.Quoted());
			if (line.More)
				c.child.Set(line.Quoted());
		}
		else if (key == "transform")
		{
			c.kind = .Transform;
			line.Expect("bone"); c.bone.Set(line.Quoted());
			line.Expect("target"); c.target.Set(line.Quoted());
			line.Expect("mix"); c.mixRotate = line.Float(); c.mixTranslate = line.Float(); c.mixScale = line.Float();
			line.Expect("offset"); c.offsetRotation = line.Float(); c.offset.x = line.Float(); c.offset.y = line.Float();
		}
		else
		{
			c.kind = .Limit;
			line.Expect("bone"); c.bone.Set(line.Quoted());
			line.Expect("range"); c.min = line.Float(); c.max = line.Float();
		}
	}

	/// Replaces the document with a text `Rig2D.Compile` accepts (the caller checks that first).
	public void Read(StringView text)
	{
		Clear();
		var source = text;
		if (source.StartsWith("\u{FEFF}"))
			source = source.Substring(3);
		let line = scope SpriteSheet.Line();
		Rig2DDocSkin skin = null;
		Rig2DDocAttachment mesh = null;
		for (let raw in source.Split('\n'))
		{
			if (!line.Split(raw) || line.tokens.IsEmpty) continue;
			let key = line.Word();
			switch (key)
			{
			case "ppu":
				pixelsPerUnit = line.Float();
			case "bone":
				let bone = new Rig2DDocBone();
				bones.Add(bone);
				bone.name.Set(line.Quoted());
				bone.parent.Set(line.Quoted());
				bone.setup.x = line.Float(); bone.setup.y = line.Float(); bone.setup.rotation = line.Float();
				bone.setup.scaleX = line.Float(); bone.setup.scaleY = line.Float();
				bone.length = line.Float();
			case "slot":
				let slot = new Rig2DDocSlot();
				slots.Add(slot);
				slot.name.Set(line.Quoted());
				slot.bone.Set(line.Quoted());
				slot.attachment.Set(line.Quoted());
				if (line.More)
				{
					line.Expect("color");
					slot.color.r = line.Float(); slot.color.g = line.Float(); slot.color.b = line.Float(); slot.color.a = line.Float();
				}
			case "skin":
				skin = new Rig2DDocSkin();
				skins.Add(skin);
				skin.name.Set(line.Quoted());
				mesh = null;
			case "region", "mesh":
				if (skin == null) break;
				let attachment = new Rig2DDocAttachment();
				skin.attachments.Add(attachment);
				attachment.slot.Set(line.Quoted());
				attachment.name.Set(line.Quoted());
				attachment.picture.Set(line.Quoted());
				attachment.isMesh = key == "mesh";
				mesh = attachment.isMesh ? attachment : null;
				if (!attachment.isMesh)
					ReadRegion(line, attachment);
			case "v":
				if (mesh == null) break;
				let vertex = new Rig2DDocVertex();
				mesh.vertices.Add(vertex);
				vertex.position.x = line.Float(); vertex.position.y = line.Float();
				vertex.uv.x = line.Float(); vertex.uv.y = line.Float();
				ReadWeights(line, vertex.weights);
			case "tri":
				if (mesh == null) break;
				for (int i < 3)
					mesh.triangles.Add(line.Int());
			case "ik", "transform", "limit":
				mesh = null;
				let constraint = new Rig2DDocConstraint();
				constraints.Add(constraint);
				ReadConstraint(key, line, constraint);
			default:
			}
		}
	}

	// ---- writing ----

	static void Numbers(String outText, params Span<float> values)
	{
		for (let value in values)
		{
			outText.Append(' ');
			value.ToString(outText, "R", null);
		}
	}

	public static void WriteAttachment(String outText, Rig2DDocAttachment a)
	{
		outText.AppendF("{} \"{}\" \"{}\" \"{}\"", a.isMesh ? "mesh" : "region", a.slot, a.name, a.picture);
		if (!a.isMesh)
		{
			outText.Append(" uv"); Numbers(outText, a.u0, a.v0, a.u1, a.v1);
			outText.Append(" at"); Numbers(outText, a.at.x, a.at.y, a.at.rotation);
			outText.Append(" size"); Numbers(outText, a.size.x, a.size.y);
			outText.Append(" pivot"); Numbers(outText, a.pivot.x, a.pivot.y);
			outText.Append('\n');
			return;
		}
		outText.Append('\n');
		for (let vertex in a.vertices)
		{
			outText.Append('v');
			Numbers(outText, vertex.position.x, vertex.position.y, vertex.uv.x, vertex.uv.y);
			for (let weight in vertex.weights)
			{
				outText.AppendF(" \"{}\"", weight.bone);
				Numbers(outText, weight.weight);
			}
			outText.Append('\n');
		}
		for (int i = 0; i + 2 < a.triangles.Count; i += 3)
			outText.AppendF("tri {} {} {}\n", a.triangles[i], a.triangles[i + 1], a.triangles[i + 2]);
	}

	/// The source text. Deterministic: the same document always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("trig2d {} {}\nppu", Rig2D.FormatMajor, Rig2D.FormatMinor);
		Numbers(outText, pixelsPerUnit);
		outText.Append('\n');
		for (let bone in bones)
		{
			outText.AppendF("bone \"{}\" \"{}\"", bone.name, bone.parent);
			let s = bone.setup;
			Numbers(outText, s.x, s.y, s.rotation, s.scaleX, s.scaleY, bone.length);
			outText.Append('\n');
		}
		for (let slot in slots)
		{
			outText.AppendF("slot \"{}\" \"{}\" \"{}\"", slot.name, slot.bone, slot.attachment);
			if (slot.color != Color.White)
			{
				outText.Append(" color");
				Numbers(outText, slot.color.r, slot.color.g, slot.color.b, slot.color.a);
			}
			outText.Append('\n');
		}
		for (let skin in skins)
		{
			outText.AppendF("skin \"{}\"\n", skin.name);
			for (let attachment in skin.attachments)
				WriteAttachment(outText, attachment);
		}
		for (let c in constraints)
		{
			switch (c.kind)
			{
			case .IK:
				outText.AppendF("ik \"{}\" target \"{}\" mix", c.name, c.target);
				Numbers(outText, c.mix);
				outText.Append(" bend");
				Numbers(outText, c.bend);
				outText.AppendF(" bones \"{}\"", c.bone);
				if (!c.child.IsEmpty)
					outText.AppendF(" \"{}\"", c.child);
			case .Transform:
				outText.AppendF("transform \"{}\" bone \"{}\" target \"{}\" mix", c.name, c.bone, c.target);
				Numbers(outText, c.mixRotate, c.mixTranslate, c.mixScale);
				outText.Append(" offset");
				Numbers(outText, c.offsetRotation, c.offset.x, c.offset.y);
			case .Limit:
				outText.AppendF("limit \"{}\" bone \"{}\" range", c.name, c.bone);
				Numbers(outText, c.min, c.max);
			}
			outText.Append('\n');
		}
	}
}
