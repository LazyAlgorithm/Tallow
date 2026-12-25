using System;
using System.IO;
using System.Collections;

namespace Tallow;

enum Rig2DPaint { Add, Subtract, Smooth }

/// The 2D rig editor's one-step versions of common jobs: a picture placed on a bone, an IK chain with its target,
/// painted weights, and picking and moving several mesh vertices.
extension Rig2DEditorSession
{
	static void FreeName(StringView wanted, delegate bool(StringView) taken, String outName)
	{
		outName.Set(wanted);
		for (int i = 2; taken(outName); i++)
			outName..Clear().AppendF("{}{}", wanted, i);
	}

	/// Adds a slot on `bone`, in front, showing `picture` upright with its middle at a rig-space point.
	public bool AddPicture(StringView picture, StringView bone, Vector2 at, Vector2 size, String outSlot, String error) => Edit(error, scope [&] () =>
	{
		if (Bone(bone, error) == null || !Picture(picture, error) || !Finite(error, at.x, at.y)) return false;
		if (!(size.x > 0 && size.y > 0 && size.x.IsFinite && size.y.IsFinite)) return Fail(error, "A region's size must be positive.");
		if (!ToSpace(bone, at, let local, error)) return false;
		let current = Skin(SkinName, error);
		if (current == null) return false;
		let stem = Path.GetFileNameWithoutExtension(picture, .. scope .());
		if (!Usable(stem, error)) return false;
		FreeName(stem, scope (name) => doc.FindSlot(name) != null, outSlot);
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		let world = worlds[bone];

		let slot = doc.slots.Add(.. new Rig2DDocSlot());
		slot.name.Set(outSlot);
		slot.bone.Set(bone);
		slot.attachment.Set(outSlot);
		let region = current.attachments.Add(.. new Rig2DDocAttachment());
		region.slot.Set(outSlot);
		region.name.Set(outSlot);
		region.picture.Set(picture);
		region.at = .();
		region.at.x = Round(local.x);
		region.at.y = Round(local.y);
		region.at.rotation = Round(-Math.Atan2(world.b, world.a) * (180 / Math.PI_f));
		region.size = size;
		return true;
	});

	/// Makes `bone` and its parent (or the bone alone, without a parent that has a length) reach for a new target bone
	/// put at its tip, bent the way it is now.
	public bool AddIK(StringView bone, String outConstraint, String error) => Edit(error, scope [&] () =>
	{
		let end = Bone(bone, error);
		if (end == null) return false;
		if (end.length <= 0) return Fail(error, scope $"Give the bone '{bone}' a length first.");
		for (let c in doc.constraints)
			if (c.kind == .IK && (c.child.IsEmpty ? c.bone : c.child) == bone)
				return Fail(error, scope $"'{c.name}' moves the bone '{bone}' already.");
		let parent = end.parent.IsEmpty ? null : doc.FindBone(end.parent);
		let two = parent != null && parent.length > 0;
		let first = two ? parent : end;
		let worlds = scope Dictionary<StringView, Affine2>();
		doc.SetupWorlds(worlds);
		let tip = worlds[bone].Point(.(end.length, 0));
		// The target hangs from the top of the rig, unless that is part of the chain.
		var top = first;
		while (!top.parent.IsEmpty) top = doc.FindBone(top.parent);
		let above = scope String();
		if (top != first) above.Set(top.name);
		if (!ToSpace(above, tip, let local, error)) return false;

		let c = new Rig2DDocConstraint();
		c.kind = .IK;
		FreeName(scope $"{bone} ik", scope (name) => doc.FindConstraint(name) != null || doc.FindBone(name) != null, c.name);
		c.bone.Set(first.name);
		if (two) c.child.Set(bone);
		c.target.Set(c.name);
		c.bend = Rig2DPose.Wrap(end.setup.rotation) < 0 ? -1 : 1;
		doc.constraints.Add(c);
		outConstraint.Set(c.name);
		Rig2DTransform setup = .();
		setup.x = Round(local.x);
		setup.y = Round(local.y);
		return NewBone(outConstraint, above, setup, 0, error);
	});

	/// The slot drawn topmost at a rig-space point at setup, without constraints; -1 for none.
	public int32 PickSlot(Vector2 point)
	{
		if (!Evaluate(mScratch, false)) return -1;
		let positions = scope List<Vector2>();
		for (int32 slot = (int32)Rig.slots.Count - 1; slot >= 0; slot--)
		{
			let attachment = Attachment(slot);
			if (attachment == null) continue;
			positions.Clear();
			mScratch.Skin(attachment, positions);
			for (int i = 0; i + 2 < attachment.triangles.Count; i += 3)
			{
				bool below = false, above = false;
				for (int n < 3)
				{
					let a = positions[(int)attachment.triangles[i + n]], b = positions[(int)attachment.triangles[i + (n + 1) % 3]];
					let side = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x);
					below |= side < 0;
					above |= side > 0;
				}
				if (!below || !above) return slot;
			}
		}
		return -1;
	}

	/// Moves mesh vertices by the same step in rig space.
	public bool MoveVertices(StringView slot, StringView name, List<int32> indices, Vector2 by, String error) => ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (!Finite(error, by.x, by.y)) return false;
		for (let index in indices)
		{
			if (!Vertex(mesh, index, error)) return false;
			let vertex = mesh.vertices[index];
			vertex.position = .(Round(vertex.position.x + by.x), Round(vertex.position.y + by.y));
		}
		return true;
	});

	/// Brushes one bone's weights: each vertex goes `amounts` (0 to 1) of the way to being all (Add) or none
	/// (Subtract) of the bone's, or to the mean of the vertices it is joined to (Smooth, every bone). A stroke is one
	/// gesture giving its amounts so far each time.
	public bool PaintWeights(StringView slot, StringView name, StringView bone, List<float> amounts, Rig2DPaint paint, String error) =>
		ChangeMesh(slot, name, error, scope [&] (mesh) =>
	{
		if (Bone(bone, error) == null) return false;
		if (amounts.Count != mesh.vertices.Count) return Fail(error, "Painting needs an amount for each vertex.");
		let own = doc.FindSlot(mesh.slot).bone;
		// Bones as columns, so vertices blend by number.
		let names = scope List<StringView>();
		for (let each in doc.bones) names.Add(each.name);
		let wide = names.Count;
		let target = names.IndexOf(bone);
		let from = scope List<float>();
		from.Resize(wide * mesh.vertices.Count);
		for (int v < mesh.vertices.Count)
		{
			float total = 0;
			for (let weight in mesh.vertices[v].weights) total += weight.weight;
			if (total <= 0) from[v * wide + names.IndexOf(own)] = 1;
			else for (let weight in mesh.vertices[v].weights) from[v * wide + names.IndexOf(weight.bone)] = weight.weight / total;
		}
		let near = scope List<float>();
		let joined = scope List<int32>();
		if (paint == .Smooth)
		{
			near.Resize(from.Count);
			joined.Resize(mesh.vertices.Count);
			for (int i = 0; i + 2 < mesh.triangles.Count; i += 3)
				for (int n < 3)
					for (int m = 1; m < 3; m++)
					{
						let v = mesh.triangles[i + n], other = mesh.triangles[i + (n + m) % 3];
						joined[v]++;
						for (int b < wide) near[v * wide + b] += from[other * wide + b];
					}
		}
		let to = scope List<float>();
		to.Resize(wide);
		for (int v < mesh.vertices.Count)
		{
			let amount = Math.Clamp(amounts[v], 0, 1);
			if (!(amount > 0)) continue;
			let has = from[v * wide + target];
			// Nothing else to take what is brushed off, or nothing to blend with.
			if ((paint == .Subtract && has >= 0.9999f) || (paint == .Smooth && joined[v] == 0)) continue;
			for (int b < wide)
			{
				let now = from[v * wide + b];
				float goal = b == target ? 1 : 0;
				if (paint == .Subtract) goal = b == target ? 0 : now / (1 - has);
				else if (paint == .Smooth) goal = near[v * wide + b] / joined[v];
				to[b] = now + (goal - now) * amount;
			}
			let weights = scope List<Rig2DDocWeight>();
			defer { ClearAndDeleteItems!(weights); }
			while (weights.Count < Rig2D.MaxInfluences)
			{
				int best = 0;
				for (int b < wide)
					if (to[b] > to[best]) best = b;
				let share = Round(to[best]);
				if (share < 0.001f) break;
				weights.Add(new .(names[best], share));
				to[best] = 0;
			}
			if (!Assign(mesh.vertices[v], weights, error)) return false;
		}
		return true;
	});
}
