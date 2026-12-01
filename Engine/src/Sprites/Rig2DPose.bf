using System;
using System.Collections;

namespace Tallow;

/// D11: one rig's pose: each bone's local transform and the rig-space transform it resolves to, the draw order, and
/// each constraint's weight and target. Reset, change the local pose, then Solve.
class Rig2DPose
{
	/// Bone transforms relative to their parents. Solve's constraints edit these.
	public List<Rig2DTransform> local = new .() ~ delete _;
	/// Bone transforms in rig space, current after Solve.
	public List<Affine2> world = new .() ~ delete _;
	/// Slot indices, drawn first to last.
	public List<int32> order = new .() ~ delete _;
	/// Per constraint, 0 to 1: scales its mixes. 0 switches it off.
	public List<float> weights = new .() ~ delete _;
	/// Per constraint: a rig-space point an IK constraint reaches for instead of its target bone.
	public List<Vector2?> targets = new .() ~ delete _;

	/// The setup pose and draw order, with every constraint fully on.
	public void Reset(Rig2D rig)
	{
		local.Clear();
		world.Clear();
		order.Clear();
		weights.Clear();
		targets.Clear();
		for (let bone in rig.bones)
		{
			local.Add(bone.setup);
			world.Add(.());
		}
		for (int32 i < (int32)rig.slots.Count)
			order.Add(i);
		for (int i < rig.constraints.Count)
		{
			weights.Add(1);
			targets.Add(null);
		}
	}

	/// Moves local transforms and constraint weights the share `t` of the way to another pose of the same rig, turning
	/// the short way round. An IK point both have is moved too; otherwise the pose with the larger share decides.
	public void Blend(Rig2DPose other, float t)
	{
		for (int i < local.Count)
		{
			var mine = ref local[i];
			let to = other.local[i];
			mine.x += (to.x - mine.x) * t;
			mine.y += (to.y - mine.y) * t;
			mine.rotation = LerpAngle(mine.rotation, to.rotation, t);
			mine.scaleX += (to.scaleX - mine.scaleX) * t;
			mine.scaleY += (to.scaleY - mine.scaleY) * t;
		}
		for (int i < weights.Count)
		{
			weights[i] += (other.weights[i] - weights[i]) * t;
			if (targets[i] != null && other.targets[i] != null)
			{
				let a = targets[i].Value, b = other.targets[i].Value;
				targets[i] = Vector2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
			}
			else if (t >= 0.5f)
				targets[i] = other.targets[i];
		}
	}

	/// Takes a slot out of the draw order and puts it back at `index` (0 draws first; clamped).
	public void MoveSlot(int32 slot, int32 index)
	{
		let at = order.IndexOf(slot);
		if (at < 0)
			return;
		order.RemoveAt(at);
		order.Insert(Math.Clamp(index, 0, (int32)order.Count), slot);
	}

	/// Recomputes the rig-space transforms from bone `from` on (parents come before their children).
	public void UpdateWorld(Rig2D rig, int32 from = 0)
	{
		for (int32 i = from; i < (int32)rig.bones.Count; i++)
		{
			let parent = rig.bones[i].parent;
			let own = Affine2.FromPose(local[i]);
			world[i] = parent < 0 ? own : world[parent].Multiply(own);
		}
	}

	/// Resolves the pose: the local pose, then each constraint in file order. A constraint sees the bones as those
	/// before it left them and is not solved again if a later one moves them.
	public void Solve(Rig2D rig)
	{
		UpdateWorld(rig);
		for (int32 i < (int32)rig.constraints.Count)
		{
			let constraint = rig.constraints[i];
			let weight = Math.Clamp(weights[i], 0, 1);
			if (!(weight > 0))
				continue;
			bool changed = false;
			switch (constraint.kind)
			{
			case .IK:
				let target = world[constraint.target];
				let point = targets[i] ?? Vector2(target.tx, target.ty);
				changed = constraint.child < 0 ? Reach(rig, constraint, point, constraint.mix * weight)
					: ReachTwo(rig, constraint, point, constraint.mix * weight);
			case .Transform:
				changed = Follow(rig, constraint, weight);
			case .Limit:
				changed = Limit(constraint, weight);
			}
			if (changed)
				UpdateWorld(rig, constraint.bone);
		}
	}

	/// A rig-space point (or, with direction, a vector) in a bone's parent space. False when the parent is flat.
	bool ToParent(Rig2D rig, int32 bone, Vector2 point, bool direction, out Vector2 result)
	{
		result = point;
		let parent = rig.bones[bone].parent;
		if (parent < 0)
			return true;
		if (!world[parent].TryInvert(var inverse))
			return false;
		if (direction)
		{
			inverse.tx = 0;
			inverse.ty = 0;
		}
		result = inverse.Point(point);
		return result.x.IsFinite && result.y.IsFinite;
	}

	const float Degrees = 180 / Math.PI_f;

	/// An angle's equivalent in [-180, 180).
	public static float Wrap(float degrees) => degrees - 360 * Math.Floor((degrees + 180) / 360);

	/// Part of the way from one angle to another, the short way round.
	static float LerpAngle(float from, float to, float t) => from + Wrap(to - from) * t;

	/// One-bone IK: the bone's +X axis turns towards the point.
	bool Reach(Rig2D rig, Rig2DConstraint c, Vector2 point, float mix)
	{
		if (!ToParent(rig, c.bone, point, false, var target))
			return false;
		var pose = ref local[c.bone];
		let dx = target.x - pose.x, dy = target.y - pose.y;
		if (dx * dx + dy * dy < 1.0e-12f)
			return false;
		var angle = Math.Atan2(dy, dx) * Degrees;
		if (pose.scaleX < 0)
			angle += 180;
		pose.rotation = LerpAngle(pose.rotation, angle, mix);
		return true;
	}

	/// Two-bone IK: the first bone and its child turn so the child's tip (its +X axis at its length) reaches the point,
	/// or points straight at it (or folds) when it is out of reach. The first bone is taken as evenly scaled.
	bool ReachTwo(Rig2D rig, Rig2DConstraint c, Vector2 point, float mix)
	{
		if (!ToParent(rig, c.bone, point, false, var target))
			return false;
		var a = ref local[c.bone];
		var b = ref local[c.child];
		let scale = Math.Abs(a.scaleX);
		float signX = a.scaleX < 0 ? -1 : 1, signY = a.scaleY < 0 ? -1 : 1;
		// The first segment, in the first bone's frame before its rotation.
		let ux = a.scaleX * b.x, uy = a.scaleY * b.y;
		let l1 = Math.Sqrt(ux * ux + uy * uy);
		let l2 = scale * Math.Abs(b.scaleX) * rig.bones[c.child].length;
		if (l1 < 1.0e-6f || l2 < 1.0e-6f)
			return false;
		let dx = target.x - a.x, dy = target.y - a.y;
		let distanceSquared = dx * dx + dy * dy;
		let cosine = Math.Clamp((distanceSquared - l1 * l1 - l2 * l2) / (2 * l1 * l2), -1.0f, 1.0f);
		let delta = c.bend * Math.Acos(cosine);
		let first = Math.Atan2(dy, dx) - Math.Atan2(l2 * Math.Sin(delta), l1 + l2 * Math.Cos(delta));
		let along = Math.Atan2(uy, ux);
		let rotation = (first - along) * Degrees;
		// The second segment's angle in the first bone's frame, undone through the mirrors between it and the child.
		let second = along + delta;
		var childRotation = Math.Atan2(signY * Math.Sin(second), signX * Math.Cos(second)) * Degrees;
		if (b.scaleX < 0)
			childRotation -= 180;
		if (!rotation.IsFinite || !childRotation.IsFinite)
			return false;
		a.rotation = LerpAngle(a.rotation, rotation, mix);
		b.rotation = LerpAngle(b.rotation, childRotation, mix);
		return true;
	}

	/// Takes the target's rig-space rotation, position and scale, each by its mix, expressed in the bone's parent.
	bool Follow(Rig2D rig, Rig2DConstraint c, float weight)
	{
		let target = world[c.target];
		var pose = ref local[c.bone];
		bool changed = false;
		let rotate = c.mixRotate * weight;
		if (rotate > 0)
		{
			let desired = Math.Atan2(target.b, target.a) + c.offsetRotation / Degrees;
			if (ToParent(rig, c.bone, .(Math.Cos(desired), Math.Sin(desired)), true, let direction) && (direction.x != 0 || direction.y != 0))
			{
				var angle = Math.Atan2(direction.y, direction.x) * Degrees;
				if (pose.scaleX < 0)
					angle += 180;
				pose.rotation = LerpAngle(pose.rotation, angle, rotate);
				changed = true;
			}
		}
		let translate = c.mixTranslate * weight;
		if (translate > 0 && ToParent(rig, c.bone, .(target.tx + c.offset.x, target.ty + c.offset.y), false, let position))
		{
			pose.x += (position.x - pose.x) * translate;
			pose.y += (position.y - pose.y) * translate;
			changed = true;
		}
		let grow = c.mixScale * weight;
		if (grow > 0)
		{
			let index = rig.bones[c.bone].parent;
			let parent = index < 0 ? Affine2() : world[index];
			void Scale(ref float value, float wanted, float over)
			{
				if (over < 1.0e-6f)
					return;
				let desired = (value < 0 ? -wanted : wanted) / over;
				value += (desired - value) * grow;
				changed = true;
			}
			Scale(ref pose.scaleX, Math.Sqrt(target.a * target.a + target.b * target.b), Math.Sqrt(parent.a * parent.a + parent.b * parent.b));
			Scale(ref pose.scaleY, Math.Sqrt(target.c * target.c + target.d * target.d), Math.Sqrt(parent.c * parent.c + parent.d * parent.d));
		}
		return changed;
	}

	/// Keeps the bone's local rotation within the range, measured the short way from its middle.
	bool Limit(Rig2DConstraint c, float weight)
	{
		var pose = ref local[c.bone];
		let center = (c.min + c.max) * 0.5f;
		let half = (c.max - c.min) * 0.5f;
		let delta = Wrap(pose.rotation - center);
		let clamped = Math.Clamp(delta, -half, half);
		if (clamped == delta)
			return false;
		pose.rotation += (clamped - delta) * weight;
		return true;
	}

	/// The bone whose segment is nearest a rig-space point within `radius` rig units, as last solved; -1 for none. A
	/// later bone (a child) wins a tie.
	public int32 NearestBone(Rig2D rig, Vector2 point, float radius)
	{
		int32 picked = -1;
		float best = radius * radius;
		for (int32 i < (int32)rig.bones.Count)
		{
			let from = Vector2(world[i].tx, world[i].ty);
			let to = world[i].Point(.(rig.bones[i].length, 0));
			let ax = to.x - from.x, ay = to.y - from.y;
			let length = ax * ax + ay * ay;
			let along = length > 0 ? Math.Clamp(((point.x - from.x) * ax + (point.y - from.y) * ay) / length, 0, 1) : 0;
			let dx = point.x - from.x - ax * along, dy = point.y - from.y - ay * along;
			let distance = dx * dx + dy * dy;
			if (distance <= best)
			{
				best = distance;
				picked = i;
			}
		}
		return picked;
	}

	/// An attachment's vertices in rig space under this pose (linear blend skinning), in vertex order.
	public void Skin(Rig2DAttachment attachment, List<Vector2> positions)
	{
		for (let vertex in attachment.vertices)
		{
			float x = 0, y = 0;
			for (int32 i < vertex.count)
			{
				let influence = attachment.influences[vertex.start + i];
				let p = world[influence.bone].Point(influence.local);
				x += p.x * influence.weight;
				y += p.y * influence.weight;
			}
			positions.Add(.(x, y));
		}
	}
}
