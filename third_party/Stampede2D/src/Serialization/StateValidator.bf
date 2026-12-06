using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Joints;

namespace Stampede2D.Serialization;

// Structural invariants of freshly parsed storage: every index the engine follows
// is in range, every list terminates and no slot or pool entry has two owners.
// Float values are not checked. marks is caller-owned scratch.
static class StateValidator
{
	public static bool Check(BodyStorage storage, ShapeStorage shapes, JointStorage joints, List<PairState> pairs, uint32 lastToken, List<bool> marks)
	{
		for (uint32 token in storage.tokens)
			if (token > lastToken)
				return false;
		for (uint32 token in shapes.tokens)
			if (token > lastToken)
				return false;
		for (uint32 token in joints.tokens)
			if (token > lastToken)
				return false;

		int bodyCount = storage.positions.Count;
		for (let pair in pairs)
			if (pair.slotA >= (uint32)bodyCount || pair.slotB >= (uint32)bodyCount)
				return false;

		return CheckBodies(storage, marks) && CheckShapes(storage, shapes, marks) && CheckJoints(storage, joints, marks);
	}

	private static void Reset(List<bool> marks, int count)
	{
		marks.Clear();
		for (int i < count)
			marks.Add(false);
	}

	// False when index is out of range or already owned.
	private static bool Claim(List<bool> marks, int index)
	{
		if (index < 0 || index >= marks.Count || marks[index])
			return false;
		marks[index] = true;
		return true;
	}

	private static bool ClaimAll(List<bool> marks, List<int> indices)
	{
		for (int index in indices)
			if (!Claim(marks, index))
				return false;
		return true;
	}

	private static bool CheckBodies(BodyStorage storage, List<bool> marks)
	{
		int count = storage.positions.Count;
		if (storage.firstJointIndices.Count != count)
			return false;
		for (int i < count)
		{
			if ((uint8)storage.massModes[i] > (uint8)MassMode.Density || (uint8)storage.motions[i] > (uint8)BodyMotion.Dynamic
				|| (uint32)storage.colliderTypes[i] > (uint32)ColliderType.Chain)
				return false;
		}
		Reset(marks, count);
		for (int slot in storage.freeSlots)
			if (!Claim(marks, slot) || storage.active[slot])
				return false;
		return true;
	}

	private static bool CheckShapes(BodyStorage storage, ShapeStorage shapes, List<bool> marks)
	{
		int bodyCount = storage.positions.Count;
		if (shapes.firstShapeIndices.Count < bodyCount || shapes.nextColliderIndices.Count < bodyCount)
			return false;

		int vertexCount = shapes.chainVertices.Count;
		int activeShapes = 0;
		for (let meta in shapes.metas)
		{
			if (!meta.active)
				continue;
			activeShapes++;
			if (meta.type <= .None || meta.type > .Chain || meta.bodyIndex < 0 || meta.bodyIndex >= bodyCount || !storage.active[meta.bodyIndex])
				return false;
		}

		// Each list may only hold its own body's shapes; more steps than active
		// shapes means a cycle.
		int linked = 0;
		for (int body < shapes.firstShapeIndices.Count)
		{
			for (int s = shapes.firstShapeIndices[body]; s != -1; s = shapes.metas[s].nextShapeIndex)
			{
				if (s < 0 || s >= shapes.metas.Count || !shapes.metas[s].active || shapes.metas[s].bodyIndex != body
					|| ++linked > activeShapes)
					return false;
			}
		}
		if (linked != activeShapes)
			return false;

		Reset(marks, shapes.metas.Count);
		for (int slot in shapes.freeMetas)
			if (!Claim(marks, slot) || shapes.metas[slot].active)
				return false;

		bool Pool(ColliderType type, int count, List<int> free)
		{
			Reset(marks, count);
			for (let meta in shapes.metas)
				if (meta.active && meta.type == type && !Claim(marks, meta.poolIndex))
					return false;
			return ClaimAll(marks, free);
		}

		if (!Pool(.Circle, shapes.circles.Count, shapes.freeCircles) || !Pool(.Box, shapes.boxes.Count, shapes.freeBoxes)
			|| !Pool(.Capsule, shapes.capsules.Count, shapes.freeCapsules) || !Pool(.Polygon, shapes.polygons.Count, shapes.freePolygons)
			|| !Pool(.Segment, shapes.segments.Count, shapes.freeSegments) || !Pool(.Chain, shapes.chains.Count, shapes.freeChains))
			return false;

		for (let meta in shapes.metas)
		{
			if (!meta.active || meta.type != .Chain)
				continue;
			ChainShape chain = shapes.chains[meta.poolIndex];
			if (chain.start < 0 || chain.count < 0 || chain.count > vertexCount - chain.start)
				return false;
		}

		if (shapes.freeChainStarts.Count != shapes.freeChainCounts.Count)
			return false;
		for (int i < shapes.freeChainStarts.Count)
		{
			int start = shapes.freeChainStarts[i];
			int count = shapes.freeChainCounts[i];
			if (start < 0 || count <= 0 || count > vertexCount - start)
				return false;
		}
		return true;
	}

	private static bool CheckJoints(BodyStorage storage, JointStorage joints, List<bool> marks)
	{
		uint32 bodyCount = (uint32)storage.positions.Count;
		for (let meta in joints.metas)
		{
			if (meta.active && (meta.type <= .None || meta.type > .Generic
				|| meta.bodyA.index >= bodyCount || (meta.bodyB.IsValid && meta.bodyB.index >= bodyCount)))
				return false;
		}

		// Body lists are sorted by joint index, so strictly ascending means finite.
		for (int body < storage.firstJointIndices.Count)
		{
			int previous = -1;
			for (int j = storage.firstJointIndices[body]; j != -1;)
			{
				if (j <= previous || j >= joints.metas.Count || !joints.metas[j].active)
					return false;
				JointMeta meta = joints.metas[j];
				bool isA = (int)meta.bodyA.index == body;
				if (!isA && !(meta.bodyB.IsValid && (int)meta.bodyB.index == body))
					return false;
				previous = j;
				j = isA ? meta.nextJointIndexA : meta.nextJointIndexB;
			}
		}

		Reset(marks, joints.metas.Count);
		for (int slot in joints.freeMetas)
			if (!Claim(marks, slot) || joints.metas[slot].active)
				return false;

		bool Pool(JointType type, int count, List<int> free)
		{
			Reset(marks, count);
			for (let meta in joints.metas)
			{
				// The three rotary types share the aux pool.
				JointType pooled = meta.type == .DampedRotarySpring || meta.type == .SimpleMotor ? .RotaryLimit : meta.type;
				if (meta.active && pooled == type && !Claim(marks, meta.poolIndex))
					return false;
			}
			return ClaimAll(marks, free);
		}

		return Pool(.Distance, joints.distanceJoints.Count, joints.freeDistanceJoints)
			&& Pool(.Revolute, joints.revoluteJoints.Count, joints.freeRevoluteJoints)
			&& Pool(.Prismatic, joints.prismaticJoints.Count, joints.freePrismaticJoints)
			&& Pool(.Wheel, joints.wheelJoints.Count, joints.freeWheelJoints)
			&& Pool(.Mouse, joints.mouseJoints.Count, joints.freeMouseJoints)
			&& Pool(.RotaryLimit, joints.auxJoints.Count, joints.freeAuxJoints)
			&& Pool(.Weld, joints.weldJoints.Count, joints.freeWeldJoints)
			&& Pool(.Friction, joints.frictionJoints.Count, joints.freeFrictionJoints)
			&& Pool(.Motor, joints.motorJoints.Count, joints.freeMotorJoints)
			&& Pool(.Pulley, joints.pulleyJoints.Count, joints.freePulleyJoints)
			&& Pool(.Gear, joints.gearJoints.Count, joints.freeGearJoints)
			&& Pool(.Groove, joints.grooveJoints.Count, joints.freeGrooveJoints)
			&& Pool(.Ratchet, joints.ratchetJoints.Count, joints.freeRatchetJoints)
			&& Pool(.Generic, joints.genericJoints.Count, joints.freeGenericJoints);
	}
}
