using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Joints;

namespace Stampede2D.Serialization;

// Binary snapshot of every piece of state a rollback needs: the per-slot
// BodyStorage arrays (including previous transforms, force accumulators and rest
// timers), the whole ShapeStorage (typed pools, metadata, body shape lists and
// free lists), the world tick count, and the warm-start impulse cache. Values
// are written little-endian and floats are stored as their IEEE-754 bit pattern,
// so a snapshot saved by one process restores bit-for-bit in another.
//
// The byte buffer belongs to the caller and is reused across saves: Clear() keeps
// the capacity, so a steady-state rollback loop does not allocate.
public static class PhysicsSnapshot
{
	public const uint32 Magic = 0x32444850; // "PHD2" in little-endian bytes
	public const uint32 FormatVersion = 26;

	public static void Save(BodyStorage storage, ShapeStorage shapes, JointStorage joints, uint64 tickCount, List<WarmStartImpulse> warmStart, List<PairState> pairs, List<uint8> buffer)
	{
		Writer writer = .(buffer);
		writer.WriteU32(Magic);
		writer.WriteU32(FormatVersion);
		writer.WriteU64(tickCount);

		int slotCount = storage.positions.Count;
		writer.WriteI32(slotCount);
		for (int i = 0; i < slotCount; i++)
		{
			writer.WriteBool(storage.active[i]);
			writer.WriteU32(storage.generations[i]);
			writer.WriteU8((uint8)storage.flags[i]);
			writer.WriteU8((uint8)storage.massModes[i]);
			writer.WriteU8((uint8)storage.motions[i]);
			writer.WriteBool(storage.hasTargets[i]);
			writer.WriteVector(storage.targetPositions[i]);
			writer.WriteFloat(storage.targetRotations[i]);
			writer.WriteI32((int32)storage.colliderTypes[i]);

			writer.WriteVector(storage.positions[i]);
			writer.WriteVector(storage.prevPositions[i]);
			writer.WriteVector(storage.velocities[i]);
			writer.WriteFloat(storage.rotations[i]);
			writer.WriteFloat(storage.prevRotations[i]);
			writer.WriteFloat(storage.angularVelocities[i]);

			writer.WriteFloat(storage.masses[i]);
			writer.WriteFloat(storage.invMasses[i]);
			writer.WriteFloat(storage.inertias[i]);
			writer.WriteFloat(storage.invInertias[i]);
			writer.WriteVector(storage.centersOfMass[i]);
			writer.WriteFloat(storage.gravityScales[i]);
			writer.WriteFloat(storage.linearDampings[i]);
			writer.WriteFloat(storage.angularDampings[i]);
			writer.WriteFloat(storage.extras[i].additionalMass);
			writer.WriteFloat(storage.extras[i].maxLinearSpeed);
			writer.WriteFloat(storage.extras[i].maxAngularSpeed);
			writer.WriteI32((int32)storage.extras[i].massOverrides);
			writer.WriteI32(storage.extras[i].disallowSleep ? 1 : 0);
			writer.WriteFloat(storage.extras[i].sleepLinearSpeed);
			writer.WriteFloat(storage.extras[i].sleepAngularSpeed);
			writer.WriteFloat(storage.extras[i].sleepTime);
			writer.WriteU32(storage.extras[i].ignoredEffectors);
			writer.WriteU32((uint32)storage.extras[i].targetDelay);
			writer.WriteBool(storage.extras[i].snapToPlatform);
			writer.WriteU32(storage.extras[i].platform.index);
			writer.WriteU32(storage.extras[i].platform.generation);
			writer.WriteVector(storage.extras[i].platformVelocity);
			writer.WriteBool(storage.teleported[i]);

			writer.WriteVector(storage.forces[i]);
			writer.WriteFloat(storage.torques[i]);
			writer.WriteFloat(storage.sleepTimers[i]);
			writer.WriteAABB(storage.bodyAABBs[i]);
			writer.WriteTransform(storage.frontBuffer[i]);
			writer.WriteTransform(storage.backBuffer[i]);
		}

		writer.WriteI32List(storage.freeSlots);
		writer.WriteI32List(storage.firstJointIndices);

		writer.WriteI32(shapes.circles.Count);
		for (int i = 0; i < shapes.circles.Count; i++)
		{
			var circle = ref shapes.circles[i];
			writer.WriteFloat(circle.radius);
			writer.WriteVector(circle.offset);
			writer.WriteFloat(circle.restitution);
			writer.WriteFloat(circle.friction);
		}

		writer.WriteI32(shapes.boxes.Count);
		for (int i = 0; i < shapes.boxes.Count; i++)
		{
			var shape = ref shapes.boxes[i];
			writer.WriteVector(shape.halfExtents);
			writer.WriteVector(shape.offset);
			writer.WriteFloat(shape.restitution);
			writer.WriteFloat(shape.friction);
		}

		writer.WriteI32(shapes.capsules.Count);
		for (int i = 0; i < shapes.capsules.Count; i++)
		{
			var capsule = ref shapes.capsules[i];
			writer.WriteVector(capsule.p1);
			writer.WriteVector(capsule.p2);
			writer.WriteFloat(capsule.radius);
			writer.WriteFloat(capsule.restitution);
			writer.WriteFloat(capsule.friction);
		}

		writer.WriteI32(shapes.polygons.Count);
		for (int i = 0; i < shapes.polygons.Count; i++)
		{
			var polygon = ref shapes.polygons[i];
			writer.WriteI32(polygon.count);
			for (int v = 0; v < polygon.count && v < PolygonShape.MaxVertices; v++)
			{
				writer.WriteVector(polygon.vertices[v]);
				writer.WriteVector(polygon.normals[v]);
			}
			writer.WriteFloat(polygon.restitution);
			writer.WriteFloat(polygon.friction);
			writer.WriteFloat(polygon.radius);
		}

		writer.WriteI32(shapes.segments.Count);
		for (int i = 0; i < shapes.segments.Count; i++)
		{
			var segment = ref shapes.segments[i];
			writer.WriteVector(segment.p1);
			writer.WriteVector(segment.p2);
			writer.WriteVector(segment.ghostPrev);
			writer.WriteVector(segment.ghostNext);
			writer.WriteBool(segment.hasGhostVertices);
			writer.WriteBool(segment.isOneSided);
			writer.WriteFloat(segment.restitution);
			writer.WriteFloat(segment.friction);
		}

		writer.WriteI32(shapes.chains.Count);
		for (int i = 0; i < shapes.chains.Count; i++)
		{
			var chain = ref shapes.chains[i];
			writer.WriteI32(chain.start);
			writer.WriteI32(chain.count);
			writer.WriteBool(chain.loop);
			writer.WriteBool(chain.isTwoSided);
			writer.WriteFloat(chain.restitution);
			writer.WriteFloat(chain.friction);
		}

		writer.WriteI32(shapes.metas.Count);
		for (int i = 0; i < shapes.metas.Count; i++)
		{
			var meta = ref shapes.metas[i];
			writer.WriteI32((int32)meta.type);
			writer.WriteU32(meta.filter.categoryBits);
			writer.WriteU32(meta.filter.maskBits);
			writer.WriteI32(meta.filter.groupIndex);
			writer.WriteFloat(meta.restitution);
			writer.WriteFloat(meta.friction);
			writer.WriteFloat(meta.density);
			writer.WriteI32(meta.bodyIndex);
			writer.WriteI32(meta.nextShapeIndex);
			writer.WriteI32(meta.poolIndex);
			writer.WriteU32(meta.generation);
			writer.WriteBool(meta.active);
			writer.WriteBool(meta.isSensor);
			writer.WriteI32(meta.colliderIndex);
			writer.WriteFloat(meta.localRotation);
			writer.WriteI32((int32)meta.frictionCombine);
			writer.WriteI32((int32)meta.restitutionCombine);
			writer.WriteBool(meta.reportContacts);
			writer.WriteFloat(meta.forceThreshold);
			writer.WriteVector(meta.oneWayDirection);
			writer.WriteFloat(meta.oneWayCos);
			writer.WriteFloat(meta.surfaceSpeed);
			writer.WriteU8((uint8)meta.effector.type);
			writer.WriteU32(meta.effector.layers);
			writer.WriteVector(meta.effector.vector);
			writer.WriteFloat(meta.effector.strength);
			writer.WriteU8((uint8)meta.effector.falloff);
			writer.WriteFloat(meta.effector.distance);
			writer.WriteBool(meta.effector.massIndependent);
			writer.WriteFloat(meta.effector.linearDrag);
			writer.WriteFloat(meta.effector.angularDrag);
			writer.WriteFloat(meta.effector.surfaceLevel);
		}

		writer.WriteI32List(shapes.firstShapeIndices);
		writer.WriteI32List(shapes.nextColliderIndices);
		writer.WriteI32(shapes.chainVertices.Count);
		for (int i = 0; i < shapes.chainVertices.Count; i++)
			writer.WriteVector(shapes.chainVertices[i]);

		writer.WriteI32List(shapes.freeMetas);
		writer.WriteI32List(shapes.freeCircles);
		writer.WriteI32List(shapes.freeBoxes);
		writer.WriteI32List(shapes.freeCapsules);
		writer.WriteI32List(shapes.freePolygons);
		writer.WriteI32List(shapes.freeSegments);
		writer.WriteI32List(shapes.freeChains);
		writer.WriteI32List(shapes.freeChainStarts);
		writer.WriteI32List(shapes.freeChainCounts);

		// Joint section (v11): metadata, the Distance/Revolute/Prismatic/Wheel/
		// Mouse/Aux/Weld/Friction/Motor/Pulley/Gear/Groove/Ratchet/Generic typed
		// pools (including accumulated warm-start impulses) and every free list.
		writer.WriteI32(joints.metas.Count);
		for (int i = 0; i < joints.metas.Count; i++)
		{
			var meta = ref joints.metas[i];
			writer.WriteU8((uint8)meta.type);
			writer.WriteU32(meta.bodyA.index);
			writer.WriteU32(meta.bodyA.generation);
			writer.WriteU32(meta.bodyB.index);
			writer.WriteU32(meta.bodyB.generation);
			writer.WriteI32(meta.poolIndex);
			writer.WriteI32(meta.nextJointIndexA);
			writer.WriteI32(meta.nextJointIndexB);
			writer.WriteU32(meta.generation);
			writer.WriteBool(meta.active);
			writer.WriteU32((uint32)(uint16)meta.flags);
			writer.WriteFloat(meta.breakForce);
			writer.WriteFloat(meta.breakTorque);
			writer.WriteFloat(meta.reactionForce);
			writer.WriteFloat(meta.reactionTorque);
		}

		writer.WriteI32(joints.distanceJoints.Count);
		for (int i = 0; i < joints.distanceJoints.Count; i++)
		{
			var joint = ref joints.distanceJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.minLength);
			writer.WriteFloat(joint.maxLength);
			writer.WriteFloat(joint.restLength);
			writer.WriteFloat(joint.frequency);
			writer.WriteFloat(joint.dampingRatio);
			writer.WriteFloat(joint.impulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.stiffness);
			writer.WriteFloat(joint.damping);
		}

		writer.WriteI32(joints.revoluteJoints.Count);
		for (int i = 0; i < joints.revoluteJoints.Count; i++)
		{
			var joint = ref joints.revoluteJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.referenceAngle);
			writer.WriteFloat(joint.lowerAngle);
			writer.WriteFloat(joint.upperAngle);
			writer.WriteFloat(joint.motorSpeed);
			writer.WriteFloat(joint.maxMotorTorque);
			writer.WriteFloat(joint.frequency);
			writer.WriteFloat(joint.dampingRatio);
			writer.WriteVector(joint.pointImpulse);
			writer.WriteFloat(joint.lowerImpulse);
			writer.WriteFloat(joint.upperImpulse);
			writer.WriteFloat(joint.motorImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
			writer.WriteFloat(joint.motorStiffness);
			writer.WriteFloat(joint.motorDamping);
			writer.WriteFloat(joint.motorTarget);
		}

		writer.WriteI32(joints.prismaticJoints.Count);
		for (int i = 0; i < joints.prismaticJoints.Count; i++)
		{
			var joint = ref joints.prismaticJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteVector(joint.localAxisA);
			writer.WriteFloat(joint.referenceAngle);
			writer.WriteFloat(joint.lowerTranslation);
			writer.WriteFloat(joint.upperTranslation);
			writer.WriteFloat(joint.motorSpeed);
			writer.WriteFloat(joint.maxMotorForce);
			writer.WriteFloat(joint.perpImpulse);
			writer.WriteFloat(joint.angularImpulse);
			writer.WriteFloat(joint.lowerImpulse);
			writer.WriteFloat(joint.upperImpulse);
			writer.WriteFloat(joint.motorImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
			writer.WriteFloat(joint.motorStiffness);
			writer.WriteFloat(joint.motorDamping);
			writer.WriteFloat(joint.motorTarget);
		}

		writer.WriteI32(joints.wheelJoints.Count);
		for (int i = 0; i < joints.wheelJoints.Count; i++)
		{
			var joint = ref joints.wheelJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteVector(joint.localAxisA);
			writer.WriteFloat(joint.frequency);
			writer.WriteFloat(joint.dampingRatio);
			writer.WriteFloat(joint.motorSpeed);
			writer.WriteFloat(joint.maxMotorTorque);
			writer.WriteFloat(joint.perpImpulse);
			writer.WriteFloat(joint.springImpulse);
			writer.WriteFloat(joint.motorImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.mouseJoints.Count);
		for (int i = 0; i < joints.mouseJoints.Count; i++)
		{
			var joint = ref joints.mouseJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.target);
			writer.WriteFloat(joint.maxForce);
			writer.WriteFloat(joint.frequency);
			writer.WriteFloat(joint.dampingRatio);
			writer.WriteVector(joint.pointImpulse);
			writer.WriteFloat(joint.reactionImpulse);
		}

		writer.WriteI32(joints.auxJoints.Count);
		for (int i = 0; i < joints.auxJoints.Count; i++)
		{
			var joint = ref joints.auxJoints[i];
			writer.WriteFloat(joint.referenceAngle);
			writer.WriteFloat(joint.restAngle);
			writer.WriteFloat(joint.lowerAngle);
			writer.WriteFloat(joint.upperAngle);
			writer.WriteFloat(joint.motorSpeed);
			writer.WriteFloat(joint.maxMotorTorque);
			writer.WriteFloat(joint.frequency);
			writer.WriteFloat(joint.dampingRatio);
			writer.WriteFloat(joint.springImpulse);
			writer.WriteFloat(joint.lowerImpulse);
			writer.WriteFloat(joint.upperImpulse);
			writer.WriteFloat(joint.motorImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.weldJoints.Count);
		for (int i = 0; i < joints.weldJoints.Count; i++)
		{
			var joint = ref joints.weldJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.referenceAngle);
			writer.WriteFloat(joint.stiffness);
			writer.WriteFloat(joint.damping);
			writer.WriteVector(joint.pointImpulse);
			writer.WriteFloat(joint.angularImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.frictionJoints.Count);
		for (int i = 0; i < joints.frictionJoints.Count; i++)
		{
			var joint = ref joints.frictionJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.maxForce);
			writer.WriteFloat(joint.maxTorque);
			writer.WriteVector(joint.linearImpulse);
			writer.WriteFloat(joint.angularImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.motorJoints.Count);
		for (int i = 0; i < joints.motorJoints.Count; i++)
		{
			var joint = ref joints.motorJoints[i];
			writer.WriteVector(joint.linearOffset);
			writer.WriteFloat(joint.angularOffset);
			writer.WriteFloat(joint.correctionFactor);
			writer.WriteFloat(joint.maxForce);
			writer.WriteFloat(joint.maxTorque);
			writer.WriteVector(joint.linearImpulse);
			writer.WriteFloat(joint.angularImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.pulleyJoints.Count);
		for (int i = 0; i < joints.pulleyJoints.Count; i++)
		{
			var joint = ref joints.pulleyJoints[i];
			writer.WriteVector(joint.groundAnchorA);
			writer.WriteVector(joint.groundAnchorB);
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteFloat(joint.lengthA);
			writer.WriteFloat(joint.lengthB);
			writer.WriteFloat(joint.ratio);
			writer.WriteFloat(joint.constant);
			writer.WriteFloat(joint.impulse);
			writer.WriteFloat(joint.reactionImpulse);
		}

		// Gear references are serialized as full JointIds (index + generation), so
		// a restored gear names exactly the same two joints.
		writer.WriteI32(joints.gearJoints.Count);
		for (int i = 0; i < joints.gearJoints.Count; i++)
		{
			var joint = ref joints.gearJoints[i];
			writer.WriteU32(joint.jointA.index);
			writer.WriteU32(joint.jointA.generation);
			writer.WriteU32(joint.jointB.index);
			writer.WriteU32(joint.jointB.generation);
			writer.WriteFloat(joint.ratio);
			writer.WriteFloat(joint.constant);
			writer.WriteFloat(joint.impulse);
			writer.WriteFloat(joint.reactionImpulse);
		}

		writer.WriteI32(joints.grooveJoints.Count);
		for (int i = 0; i < joints.grooveJoints.Count; i++)
		{
			var joint = ref joints.grooveJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localGrooveB);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.perpImpulse);
			writer.WriteFloat(joint.axialImpulse);
			writer.WriteFloat(joint.reactionImpulse);
		}

		// The latched tooth is solver state, so it is serialized with the tuning
		// values to keep rollback bit-exact.
		writer.WriteI32(joints.ratchetJoints.Count);
		for (int i = 0; i < joints.ratchetJoints.Count; i++)
		{
			var joint = ref joints.ratchetJoints[i];
			writer.WriteFloat(joint.referenceAngle);
			writer.WriteFloat(joint.pitch);
			writer.WriteFloat(joint.phase);
			writer.WriteFloat(joint.toothAngle);
			writer.WriteFloat(joint.impulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32(joints.genericJoints.Count);
		for (int i = 0; i < joints.genericJoints.Count; i++)
		{
			var joint = ref joints.genericJoints[i];
			writer.WriteVector(joint.localAnchorA);
			writer.WriteVector(joint.localAnchorB);
			writer.WriteVector(joint.worldAnchorB);
			writer.WriteFloat(joint.referenceAngle);
			WriteGenericAxis(writer, joint.linearX);
			WriteGenericAxis(writer, joint.linearY);
			WriteGenericAxis(writer, joint.angular);
			writer.WriteVector(joint.linearImpulse);
			writer.WriteFloat(joint.angularImpulse);
			writer.WriteFloat(joint.reactionImpulse);
			writer.WriteFloat(joint.reactionTorqueImpulse);
		}

		writer.WriteI32List(joints.freeMetas);
		writer.WriteI32List(joints.freeDistanceJoints);
		writer.WriteI32List(joints.freeRevoluteJoints);
		writer.WriteI32List(joints.freePrismaticJoints);
		writer.WriteI32List(joints.freeWheelJoints);
		writer.WriteI32List(joints.freeMouseJoints);
		writer.WriteI32List(joints.freeAuxJoints);
		writer.WriteI32List(joints.freeWeldJoints);
		writer.WriteI32List(joints.freeFrictionJoints);
		writer.WriteI32List(joints.freeMotorJoints);
		writer.WriteI32List(joints.freePulleyJoints);
		writer.WriteI32List(joints.freeGearJoints);
		writer.WriteI32List(joints.freeGrooveJoints);
		writer.WriteI32List(joints.freeRatchetJoints);
		writer.WriteI32List(joints.freeGenericJoints);

		writer.WriteI32(warmStart.Count);
		for (int i = 0; i < warmStart.Count; i++)
		{
			writer.WriteU64(warmStart[i].pairKey);
			writer.WriteU64(warmStart[i].subKey);
			writer.WriteU32(warmStart[i].featureId);
			writer.WriteVector(warmStart[i].position);
			writer.WriteFloat(warmStart[i].normalImpulse);
			writer.WriteFloat(warmStart[i].tangentImpulse);
		}

		writer.WriteI32((int32)pairs.Count);
		for (let pair in pairs)
		{
			writer.WriteU32(pair.slotA);
			writer.WriteU32(pair.generationA);
			writer.WriteI32(pair.colliderA);
			writer.WriteU32(pair.tokenA);
			writer.WriteU32(pair.slotB);
			writer.WriteU32(pair.generationB);
			writer.WriteI32(pair.colliderB);
			writer.WriteU32(pair.tokenB);
			writer.WriteBool(pair.isSensor);
		}

		// Identity tokens ride along so handles keep their tokens across restore.
		for (uint32 token in storage.tokens)
			writer.WriteU32(token);
		for (uint32 token in shapes.tokens)
			writer.WriteU32(token);
		for (uint32 token in joints.tokens)
			writer.WriteU32(token);
	}

	// Low level and not atomic: a false return leaves the storages half written,
	// and indices are not cross-checked. Load external bytes with
	// PhysicsWorld.RestoreState instead.
	public static bool Restore(BodyStorage storage, ShapeStorage shapes, JointStorage joints, out uint64 tickCount, List<WarmStartImpulse> warmStart, List<PairState> pairs, Span<uint8> buffer)
	{
		tickCount = 0;

		Reader reader = .(buffer);

		uint32 magic;
		if (!reader.ReadU32(out magic) || magic != Magic)
			return false;

		uint32 version;
		if (!reader.ReadU32(out version) || version != FormatVersion)
			return false;

		if (!reader.ReadU64(out tickCount))
			return false;

		int slotCount;
		if (!reader.ReadCount(out slotCount, 200))
			return false;

		storage.ResizeSlotCount(slotCount);
		for (int i = 0; i < slotCount; i++)
		{
			bool active;
			uint32 generation;
			uint8 flags;
			uint8 massMode;
			uint8 motion;
			bool hasTarget;
			Vector2D targetPosition;
			float targetRotation;
			int colliderType;
			Vector2D position;
			Vector2D prevPosition;
			Vector2D velocity;
			float rotation;
			float prevRotation;
			float angularVelocity;
			float mass;
			float invMass;
			float inertia;
			float invInertia;
			Vector2D centerOfMass;
			float gravityScale;
			float linearDamping;
			float angularDamping;
			BodyExtras extra = .();
			int extraOverrides;
			Vector2D force;
			float torque;
			float sleepTimer;
			AABB bodyAABB;
			BodyTransform front;
			BodyTransform back;

			if (!reader.ReadBool(out active))
				return false;
			if (!reader.ReadU32(out generation))
				return false;
			if (!reader.ReadU8(out flags))
				return false;
			if (!reader.ReadU8(out massMode))
				return false;
			if (!reader.ReadU8(out motion))
				return false;
			if (!reader.ReadBool(out hasTarget))
				return false;
			if (!reader.ReadVector(out targetPosition))
				return false;
			if (!reader.ReadFloat(out targetRotation))
				return false;
			if (!reader.ReadI32(out colliderType))
				return false;
			if (!reader.ReadVector(out position))
				return false;
			if (!reader.ReadVector(out prevPosition))
				return false;
			if (!reader.ReadVector(out velocity))
				return false;
			if (!reader.ReadFloat(out rotation))
				return false;
			if (!reader.ReadFloat(out prevRotation))
				return false;
			if (!reader.ReadFloat(out angularVelocity))
				return false;
			if (!reader.ReadFloat(out mass))
				return false;
			if (!reader.ReadFloat(out invMass))
				return false;
			if (!reader.ReadFloat(out inertia))
				return false;
			if (!reader.ReadFloat(out invInertia))
				return false;
			if (!reader.ReadVector(out centerOfMass))
				return false;
			if (!reader.ReadFloat(out gravityScale))
				return false;
			if (!reader.ReadFloat(out linearDamping))
				return false;
			if (!reader.ReadFloat(out angularDamping))
				return false;
			if (!reader.ReadFloat(out extra.additionalMass))
				return false;
			if (!reader.ReadFloat(out extra.maxLinearSpeed))
				return false;
			if (!reader.ReadFloat(out extra.maxAngularSpeed))
				return false;
			if (!reader.ReadI32(out extraOverrides))
				return false;
			extra.massOverrides = (uint8)extraOverrides;
			int disallowSleep;
			if (!reader.ReadI32(out disallowSleep))
				return false;
			extra.disallowSleep = disallowSleep != 0;
			if (!reader.ReadFloat(out extra.sleepLinearSpeed))
				return false;
			if (!reader.ReadFloat(out extra.sleepAngularSpeed))
				return false;
			if (!reader.ReadFloat(out extra.sleepTime))
				return false;
			if (!reader.ReadU32(out extra.ignoredEffectors))
				return false;
			uint32 targetDelay;
			if (!reader.ReadU32(out targetDelay))
				return false;
			extra.targetDelay = (int32)targetDelay;
			if (!reader.ReadBool(out extra.snapToPlatform))
				return false;
			if (!reader.ReadU32(out extra.platform.index))
				return false;
			if (!reader.ReadU32(out extra.platform.generation))
				return false;
			if (!reader.ReadVector(out extra.platformVelocity))
				return false;
			bool teleported;
			if (!reader.ReadBool(out teleported))
				return false;
			if (!reader.ReadVector(out force))
				return false;
			if (!reader.ReadFloat(out torque))
				return false;
			if (!reader.ReadFloat(out sleepTimer))
				return false;
			if (!reader.ReadAABB(out bodyAABB))
				return false;
			if (!reader.ReadTransform(out front))
				return false;
			if (!reader.ReadTransform(out back))
				return false;

			storage.active[i] = active;
			storage.generations[i] = generation;
			storage.flags[i] = (BodyFlags)flags;
			storage.massModes[i] = (MassMode)massMode;
			storage.motions[i] = (BodyMotion)motion;
			storage.hasTargets[i] = hasTarget;
			storage.targetPositions[i] = targetPosition;
			storage.targetRotations[i] = targetRotation;
			storage.colliderTypes[i] = (ColliderType)colliderType;
			storage.positions[i] = position;
			storage.prevPositions[i] = prevPosition;
			storage.velocities[i] = velocity;
			storage.rotations[i] = rotation;
			storage.prevRotations[i] = prevRotation;
			storage.angularVelocities[i] = angularVelocity;
			storage.masses[i] = mass;
			storage.invMasses[i] = invMass;
			storage.inertias[i] = inertia;
			storage.invInertias[i] = invInertia;
			storage.centersOfMass[i] = centerOfMass;
			storage.gravityScales[i] = gravityScale;
			storage.linearDampings[i] = linearDamping;
			storage.angularDampings[i] = angularDamping;
			storage.extras[i] = extra;
			storage.forces[i] = force;
			storage.torques[i] = torque;
			storage.sleepTimers[i] = sleepTimer;
			storage.bodyAABBs[i] = bodyAABB;
			storage.frontBuffer[i] = front;
			storage.backBuffer[i] = back;
			storage.teleported[i] = teleported;
		}

		if (!ReadI32List(ref reader, storage.freeSlots))
			return false;
		if (!ReadI32List(ref reader, storage.firstJointIndices))
			return false;

		int circleCount;
		if (!reader.ReadCount(out circleCount, 20))
			return false;
		shapes.circles.Resize(circleCount);
		for (int i = 0; i < circleCount; i++)
		{
			float radius;
			Vector2D offset;
			float restitution;
			float friction;
			if (!reader.ReadFloat(out radius))
				return false;
			if (!reader.ReadVector(out offset))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;

			CircleShape circle = .(0.0f);
			circle.radius = radius;
			circle.offset = offset;
			circle.restitution = restitution;
			circle.friction = friction;
			shapes.circles[i] = circle;
		}

		int boxCount;
		if (!reader.ReadCount(out boxCount, 24))
			return false;
		shapes.boxes.Resize(boxCount);
		for (int i = 0; i < boxCount; i++)
		{
			Vector2D halfExtents;
			Vector2D offset;
			float restitution;
			float friction;
			if (!reader.ReadVector(out halfExtents))
				return false;
			if (!reader.ReadVector(out offset))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;

			BoxShape shape = .(0.0f, 0.0f);
			shape.halfExtents = halfExtents;
			shape.offset = offset;
			shape.restitution = restitution;
			shape.friction = friction;
			shapes.boxes[i] = shape;
		}

		int capsuleCount;
		if (!reader.ReadCount(out capsuleCount, 28))
			return false;
		shapes.capsules.Resize(capsuleCount);
		for (int i = 0; i < capsuleCount; i++)
		{
			Vector2D p1;
			Vector2D p2;
			float radius;
			float restitution;
			float friction;
			if (!reader.ReadVector(out p1))
				return false;
			if (!reader.ReadVector(out p2))
				return false;
			if (!reader.ReadFloat(out radius))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;

			CapsuleShape capsule = .(p1, p2, radius, restitution, friction);
			shapes.capsules[i] = capsule;
		}

		int polygonShapeCount;
		if (!reader.ReadCount(out polygonShapeCount, 64))
			return false;
		shapes.polygons.Resize(polygonShapeCount);
		for (int i = 0; i < polygonShapeCount; i++)
		{
			int vertexCount;
			if (!reader.ReadI32(out vertexCount) || vertexCount < 3 || vertexCount > PolygonShape.MaxVertices)
				return false;

			PolygonShape polygon = default;
			polygon.count = vertexCount;
			for (int v = 0; v < vertexCount; v++)
			{
				Vector2D vertex;
				Vector2D normal;
				if (!reader.ReadVector(out vertex))
					return false;
				if (!reader.ReadVector(out normal))
					return false;
				polygon.vertices[v] = vertex;
				polygon.normals[v] = normal;
			}

			float restitution;
			float friction;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;
			float polygonRadius;
			if (!reader.ReadFloat(out polygonRadius))
				return false;
			polygon.restitution = restitution;
			polygon.friction = friction;
			polygon.radius = polygonRadius;
			shapes.polygons[i] = polygon;
		}

		int segmentCount;
		if (!reader.ReadCount(out segmentCount, 42))
			return false;
		shapes.segments.Resize(segmentCount);
		for (int i = 0; i < segmentCount; i++)
		{
			Vector2D p1;
			Vector2D p2;
			Vector2D ghostPrev;
			Vector2D ghostNext;
			bool hasGhostVertices;
			bool isOneSided;
			float restitution;
			float friction;
			if (!reader.ReadVector(out p1))
				return false;
			if (!reader.ReadVector(out p2))
				return false;
			if (!reader.ReadVector(out ghostPrev))
				return false;
			if (!reader.ReadVector(out ghostNext))
				return false;
			if (!reader.ReadBool(out hasGhostVertices))
				return false;
			if (!reader.ReadBool(out isOneSided))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;

			SegmentShape segment = .(p1, p2, restitution, friction, isOneSided, hasGhostVertices, ghostPrev, ghostNext);
			shapes.segments[i] = segment;
		}

		int chainCount;
		if (!reader.ReadCount(out chainCount, 18))
			return false;
		shapes.chains.Resize(chainCount);
		for (int i = 0; i < chainCount; i++)
		{
			int start;
			int count;
			bool loop;
			bool isTwoSided;
			float restitution;
			float friction;
			if (!reader.ReadI32(out start))
				return false;
			if (!reader.ReadI32(out count))
				return false;
			if (!reader.ReadBool(out loop))
				return false;
			if (!reader.ReadBool(out isTwoSided))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;

			ChainShape chain = default;
			chain.vertices = shapes.chainVertices;
			chain.start = start;
			chain.count = count;
			chain.loop = loop;
			chain.isTwoSided = isTwoSided;
			chain.restitution = restitution;
			chain.friction = friction;
			shapes.chains[i] = chain;
		}

		int metaCount;
		if (!reader.ReadCount(out metaCount, 90))
			return false;
		shapes.metas.Resize(metaCount);
		for (int i = 0; i < metaCount; i++)
		{
			int type;
			uint32 categoryBits;
			uint32 maskBits;
			int groupIndex;
			float restitution;
			float friction;
			float density;
			int bodyIndex;
			int nextShapeIndex;
			int poolIndex;
			uint32 generation;
			bool active;
			bool isSensor;
			int colliderIndex;
			float localRotation;
			int frictionCombine;
			int restitutionCombine;
			bool reportContacts;
			float forceThreshold;

			if (!reader.ReadI32(out type))
				return false;
			if (!reader.ReadU32(out categoryBits))
				return false;
			if (!reader.ReadU32(out maskBits))
				return false;
			if (!reader.ReadI32(out groupIndex))
				return false;
			if (!reader.ReadFloat(out restitution))
				return false;
			if (!reader.ReadFloat(out friction))
				return false;
			if (!reader.ReadFloat(out density))
				return false;
			if (!reader.ReadI32(out bodyIndex))
				return false;
			if (!reader.ReadI32(out nextShapeIndex))
				return false;
			if (!reader.ReadI32(out poolIndex))
				return false;
			if (!reader.ReadU32(out generation))
				return false;
			if (!reader.ReadBool(out active))
				return false;
			if (!reader.ReadBool(out isSensor))
				return false;
			if (!reader.ReadI32(out colliderIndex))
				return false;
			if (!reader.ReadFloat(out localRotation))
				return false;
			if (!reader.ReadI32(out frictionCombine))
				return false;
			if (!reader.ReadI32(out restitutionCombine))
				return false;
			if (frictionCombine < 0 || frictionCombine > 3 || restitutionCombine < 0 || restitutionCombine > 3)
				return false;
			if (!reader.ReadBool(out reportContacts))
				return false;
			if (!reader.ReadFloat(out forceThreshold))
				return false;
			Vector2D oneWayDirection;
			float oneWayCos;
			float surfaceSpeed;
			if (!reader.ReadVector(out oneWayDirection))
				return false;
			if (!reader.ReadFloat(out oneWayCos))
				return false;
			if (!reader.ReadFloat(out surfaceSpeed))
				return false;
			Effector2D effector = .();
			uint8 effectorType;
			uint8 effectorFalloff;
			if (!reader.ReadU8(out effectorType) || effectorType > (uint8)EffectorType.Fluid)
				return false;
			if (!reader.ReadU32(out effector.layers) || !reader.ReadVector(out effector.vector) || !reader.ReadFloat(out effector.strength))
				return false;
			if (!reader.ReadU8(out effectorFalloff) || effectorFalloff > (uint8)EffectorFalloff.InverseSquare)
				return false;
			if (!reader.ReadFloat(out effector.distance) || !reader.ReadBool(out effector.massIndependent))
				return false;
			if (!reader.ReadFloat(out effector.linearDrag) || !reader.ReadFloat(out effector.angularDrag) || !reader.ReadFloat(out effector.surfaceLevel))
				return false;
			effector.type = (EffectorType)effectorType;
			effector.falloff = (EffectorFalloff)effectorFalloff;

			var meta = ref shapes.metas[i];
			meta.frictionCombine = (CombineRule)frictionCombine;
			meta.restitutionCombine = (CombineRule)restitutionCombine;
			meta.colliderIndex = colliderIndex;
			meta.reportContacts = reportContacts;
			meta.forceThreshold = forceThreshold;
			meta.oneWayDirection = oneWayDirection;
			meta.oneWayCos = oneWayCos;
			meta.surfaceSpeed = surfaceSpeed;
			meta.effector = effector;
			meta.localRotation = localRotation;
			meta.type = (ColliderType)type;
			meta.filter = .(categoryBits, maskBits, (int32)groupIndex);
			meta.restitution = restitution;
			meta.friction = friction;
			meta.density = density;
			meta.bodyIndex = bodyIndex;
			meta.nextShapeIndex = nextShapeIndex;
			meta.poolIndex = poolIndex;
			meta.generation = generation;
			meta.active = active;
			meta.isSensor = isSensor;
		}
		shapes.RecountEffectors();

		if (!ReadI32List(ref reader, shapes.firstShapeIndices))
			return false;
		if (!ReadI32List(ref reader, shapes.nextColliderIndices))
			return false;

		int chainVertexCount;
		if (!reader.ReadCount(out chainVertexCount, 8))
			return false;
		shapes.chainVertices.Resize(chainVertexCount);
		for (int i = 0; i < chainVertexCount; i++)
		{
			Vector2D vertex;
			if (!reader.ReadVector(out vertex))
				return false;
			shapes.chainVertices[i] = vertex;
		}

		if (!ReadI32List(ref reader, shapes.freeMetas))
			return false;
		if (!ReadI32List(ref reader, shapes.freeCircles))
			return false;
		if (!ReadI32List(ref reader, shapes.freeBoxes))
			return false;
		if (!ReadI32List(ref reader, shapes.freeCapsules))
			return false;
		if (!ReadI32List(ref reader, shapes.freePolygons))
			return false;
		if (!ReadI32List(ref reader, shapes.freeSegments))
			return false;
		if (!ReadI32List(ref reader, shapes.freeChains))
			return false;
		if (!ReadI32List(ref reader, shapes.freeChainStarts))
			return false;
		if (!ReadI32List(ref reader, shapes.freeChainCounts))
			return false;

		int jointMetaCount;
		if (!reader.ReadCount(out jointMetaCount, 54))
			return false;
		joints.metas.Resize(jointMetaCount);
		for (int i = 0; i < jointMetaCount; i++)
		{
			uint8 type;
			uint32 bodyAIndex;
			uint32 bodyAGeneration;
			uint32 bodyBIndex;
			uint32 bodyBGeneration;
			int poolIndex;
			int nextJointIndexA;
			int nextJointIndexB;
			uint32 generation;
			bool active;
			uint32 flags;
			float breakForce;
			float breakTorque;
			float reactionForce;
			float reactionTorque;

			if (!reader.ReadU8(out type))
				return false;
			if (!reader.ReadU32(out bodyAIndex))
				return false;
			if (!reader.ReadU32(out bodyAGeneration))
				return false;
			if (!reader.ReadU32(out bodyBIndex))
				return false;
			if (!reader.ReadU32(out bodyBGeneration))
				return false;
			if (!reader.ReadI32(out poolIndex))
				return false;
			if (!reader.ReadI32(out nextJointIndexA))
				return false;
			if (!reader.ReadI32(out nextJointIndexB))
				return false;
			if (!reader.ReadU32(out generation))
				return false;
			if (!reader.ReadBool(out active))
				return false;
			if (!reader.ReadU32(out flags))
				return false;
			if (!reader.ReadFloat(out breakForce))
				return false;
			if (!reader.ReadFloat(out breakTorque))
				return false;
			if (!reader.ReadFloat(out reactionForce))
				return false;
			if (!reader.ReadFloat(out reactionTorque))
				return false;

			var meta = ref joints.metas[i];
			meta.type = (JointType)type;
			meta.bodyA = .(bodyAIndex, bodyAGeneration);
			meta.bodyB = .(bodyBIndex, bodyBGeneration);
			meta.poolIndex = poolIndex;
			meta.nextJointIndexA = nextJointIndexA;
			meta.nextJointIndexB = nextJointIndexB;
			meta.generation = generation;
			meta.active = active;
			meta.flags = (JointFlags)(uint16)flags;
			meta.breakForce = breakForce;
			meta.breakTorque = breakTorque;
			meta.reactionForce = reactionForce;
			meta.reactionTorque = reactionTorque;
		}

		int distanceCount;
		if (!reader.ReadCount(out distanceCount, 24))
			return false;
		joints.distanceJoints.Resize(distanceCount);
		for (int i = 0; i < distanceCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float minLength;
			float maxLength;
			float restLength;
			float frequency;
			float dampingRatio;
			float impulse;
			float reactionImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out minLength))
				return false;
			if (!reader.ReadFloat(out maxLength))
				return false;
			if (!reader.ReadFloat(out restLength))
				return false;
			if (!reader.ReadFloat(out frequency))
				return false;
			if (!reader.ReadFloat(out dampingRatio))
				return false;
			if (!reader.ReadFloat(out impulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;

			DistanceJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.minLength = minLength;
			joint.maxLength = maxLength;
			joint.restLength = restLength;
			joint.frequency = frequency;
			joint.dampingRatio = dampingRatio;
			joint.impulse = impulse;
			joint.reactionImpulse = reactionImpulse;
			if (!reader.ReadFloat(out joint.stiffness) || !reader.ReadFloat(out joint.damping))
				return false;
			joints.distanceJoints[i] = joint;
		}

		int revoluteCount;
		if (!reader.ReadCount(out revoluteCount, 24))
			return false;
		joints.revoluteJoints.Resize(revoluteCount);
		for (int i = 0; i < revoluteCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float referenceAngle;
			float lowerAngle;
			float upperAngle;
			float motorSpeed;
			float maxMotorTorque;
			float frequency;
			float dampingRatio;
			Vector2D pointImpulse;
			float lowerImpulse;
			float upperImpulse;
			float motorImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!reader.ReadFloat(out lowerAngle))
				return false;
			if (!reader.ReadFloat(out upperAngle))
				return false;
			if (!reader.ReadFloat(out motorSpeed))
				return false;
			if (!reader.ReadFloat(out maxMotorTorque))
				return false;
			if (!reader.ReadFloat(out frequency))
				return false;
			if (!reader.ReadFloat(out dampingRatio))
				return false;
			if (!reader.ReadVector(out pointImpulse))
				return false;
			if (!reader.ReadFloat(out lowerImpulse))
				return false;
			if (!reader.ReadFloat(out upperImpulse))
				return false;
			if (!reader.ReadFloat(out motorImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			RevoluteJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.referenceAngle = referenceAngle;
			joint.lowerAngle = lowerAngle;
			joint.upperAngle = upperAngle;
			joint.motorSpeed = motorSpeed;
			joint.maxMotorTorque = maxMotorTorque;
			joint.frequency = frequency;
			joint.dampingRatio = dampingRatio;
			joint.pointImpulse = pointImpulse;
			joint.lowerImpulse = lowerImpulse;
			joint.upperImpulse = upperImpulse;
			joint.motorImpulse = motorImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			if (!reader.ReadFloat(out joint.motorStiffness) || !reader.ReadFloat(out joint.motorDamping) || !reader.ReadFloat(out joint.motorTarget))
				return false;
			joints.revoluteJoints[i] = joint;
		}

		int prismaticCount;
		if (!reader.ReadCount(out prismaticCount, 24))
			return false;
		joints.prismaticJoints.Resize(prismaticCount);
		for (int i = 0; i < prismaticCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			Vector2D localAxisA;
			float referenceAngle;
			float lowerTranslation;
			float upperTranslation;
			float motorSpeed;
			float maxMotorForce;
			float perpImpulse;
			float angularImpulse;
			float lowerImpulse;
			float upperImpulse;
			float motorImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadVector(out localAxisA))
				return false;
			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!reader.ReadFloat(out lowerTranslation))
				return false;
			if (!reader.ReadFloat(out upperTranslation))
				return false;
			if (!reader.ReadFloat(out motorSpeed))
				return false;
			if (!reader.ReadFloat(out maxMotorForce))
				return false;
			if (!reader.ReadFloat(out perpImpulse))
				return false;
			if (!reader.ReadFloat(out angularImpulse))
				return false;
			if (!reader.ReadFloat(out lowerImpulse))
				return false;
			if (!reader.ReadFloat(out upperImpulse))
				return false;
			if (!reader.ReadFloat(out motorImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			PrismaticJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.localAxisA = localAxisA;
			joint.referenceAngle = referenceAngle;
			joint.lowerTranslation = lowerTranslation;
			joint.upperTranslation = upperTranslation;
			joint.motorSpeed = motorSpeed;
			joint.maxMotorForce = maxMotorForce;
			joint.perpImpulse = perpImpulse;
			joint.angularImpulse = angularImpulse;
			joint.lowerImpulse = lowerImpulse;
			joint.upperImpulse = upperImpulse;
			joint.motorImpulse = motorImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			if (!reader.ReadFloat(out joint.motorStiffness) || !reader.ReadFloat(out joint.motorDamping) || !reader.ReadFloat(out joint.motorTarget))
				return false;
			joints.prismaticJoints[i] = joint;
		}

		int wheelCount;
		if (!reader.ReadCount(out wheelCount, 24))
			return false;
		joints.wheelJoints.Resize(wheelCount);
		for (int i = 0; i < wheelCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			Vector2D localAxisA;
			float frequency;
			float dampingRatio;
			float motorSpeed;
			float maxMotorTorque;
			float perpImpulse;
			float springImpulse;
			float motorImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadVector(out localAxisA))
				return false;
			if (!reader.ReadFloat(out frequency))
				return false;
			if (!reader.ReadFloat(out dampingRatio))
				return false;
			if (!reader.ReadFloat(out motorSpeed))
				return false;
			if (!reader.ReadFloat(out maxMotorTorque))
				return false;
			if (!reader.ReadFloat(out perpImpulse))
				return false;
			if (!reader.ReadFloat(out springImpulse))
				return false;
			if (!reader.ReadFloat(out motorImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			WheelJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.localAxisA = localAxisA;
			joint.frequency = frequency;
			joint.dampingRatio = dampingRatio;
			joint.motorSpeed = motorSpeed;
			joint.maxMotorTorque = maxMotorTorque;
			joint.perpImpulse = perpImpulse;
			joint.springImpulse = springImpulse;
			joint.motorImpulse = motorImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.wheelJoints[i] = joint;
		}

		int mouseCount;
		if (!reader.ReadCount(out mouseCount, 24))
			return false;
		joints.mouseJoints.Resize(mouseCount);
		for (int i = 0; i < mouseCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D target;
			float maxForce;
			float frequency;
			float dampingRatio;
			Vector2D pointImpulse;
			float reactionImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out target))
				return false;
			if (!reader.ReadFloat(out maxForce))
				return false;
			if (!reader.ReadFloat(out frequency))
				return false;
			if (!reader.ReadFloat(out dampingRatio))
				return false;
			if (!reader.ReadVector(out pointImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;

			MouseJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.target = target;
			joint.maxForce = maxForce;
			joint.frequency = frequency;
			joint.dampingRatio = dampingRatio;
			joint.pointImpulse = pointImpulse;
			joint.reactionImpulse = reactionImpulse;
			joints.mouseJoints[i] = joint;
		}

		int auxCount;
		if (!reader.ReadCount(out auxCount, 24))
			return false;
		joints.auxJoints.Resize(auxCount);
		for (int i = 0; i < auxCount; i++)
		{
			float referenceAngle;
			float restAngle;
			float lowerAngle;
			float upperAngle;
			float motorSpeed;
			float maxMotorTorque;
			float frequency;
			float dampingRatio;
			float springImpulse;
			float lowerImpulse;
			float upperImpulse;
			float motorImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!reader.ReadFloat(out restAngle))
				return false;
			if (!reader.ReadFloat(out lowerAngle))
				return false;
			if (!reader.ReadFloat(out upperAngle))
				return false;
			if (!reader.ReadFloat(out motorSpeed))
				return false;
			if (!reader.ReadFloat(out maxMotorTorque))
				return false;
			if (!reader.ReadFloat(out frequency))
				return false;
			if (!reader.ReadFloat(out dampingRatio))
				return false;
			if (!reader.ReadFloat(out springImpulse))
				return false;
			if (!reader.ReadFloat(out lowerImpulse))
				return false;
			if (!reader.ReadFloat(out upperImpulse))
				return false;
			if (!reader.ReadFloat(out motorImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			AuxJoint joint = default;
			joint.referenceAngle = referenceAngle;
			joint.restAngle = restAngle;
			joint.lowerAngle = lowerAngle;
			joint.upperAngle = upperAngle;
			joint.motorSpeed = motorSpeed;
			joint.maxMotorTorque = maxMotorTorque;
			joint.frequency = frequency;
			joint.dampingRatio = dampingRatio;
			joint.springImpulse = springImpulse;
			joint.lowerImpulse = lowerImpulse;
			joint.upperImpulse = upperImpulse;
			joint.motorImpulse = motorImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.auxJoints[i] = joint;
		}

		int weldCount;
		if (!reader.ReadCount(out weldCount, 24))
			return false;
		joints.weldJoints.Resize(weldCount);
		for (int i = 0; i < weldCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float referenceAngle;
			float stiffness;
			float damping;
			Vector2D pointImpulse;
			float angularImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!reader.ReadFloat(out stiffness))
				return false;
			if (!reader.ReadFloat(out damping))
				return false;
			if (!reader.ReadVector(out pointImpulse))
				return false;
			if (!reader.ReadFloat(out angularImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			WeldJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.referenceAngle = referenceAngle;
			joint.stiffness = stiffness;
			joint.damping = damping;
			joint.pointImpulse = pointImpulse;
			joint.angularImpulse = angularImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.weldJoints[i] = joint;
		}

		int frictionCount;
		if (!reader.ReadCount(out frictionCount, 24))
			return false;
		joints.frictionJoints.Resize(frictionCount);
		for (int i = 0; i < frictionCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float maxForce;
			float maxTorque;
			Vector2D linearImpulse;
			float angularImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out maxForce))
				return false;
			if (!reader.ReadFloat(out maxTorque))
				return false;
			if (!reader.ReadVector(out linearImpulse))
				return false;
			if (!reader.ReadFloat(out angularImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			FrictionJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.maxForce = maxForce;
			joint.maxTorque = maxTorque;
			joint.linearImpulse = linearImpulse;
			joint.angularImpulse = angularImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.frictionJoints[i] = joint;
		}

		int motorCount;
		if (!reader.ReadCount(out motorCount, 24))
			return false;
		joints.motorJoints.Resize(motorCount);
		for (int i = 0; i < motorCount; i++)
		{
			Vector2D linearOffset;
			float angularOffset;
			float correctionFactor;
			float maxForce;
			float maxTorque;
			Vector2D linearImpulse;
			float angularImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out linearOffset))
				return false;
			if (!reader.ReadFloat(out angularOffset))
				return false;
			if (!reader.ReadFloat(out correctionFactor))
				return false;
			if (!reader.ReadFloat(out maxForce))
				return false;
			if (!reader.ReadFloat(out maxTorque))
				return false;
			if (!reader.ReadVector(out linearImpulse))
				return false;
			if (!reader.ReadFloat(out angularImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			MotorJoint joint = default;
			joint.linearOffset = linearOffset;
			joint.angularOffset = angularOffset;
			joint.correctionFactor = correctionFactor;
			joint.maxForce = maxForce;
			joint.maxTorque = maxTorque;
			joint.linearImpulse = linearImpulse;
			joint.angularImpulse = angularImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.motorJoints[i] = joint;
		}

		int pulleyCount;
		if (!reader.ReadCount(out pulleyCount, 24))
			return false;
		joints.pulleyJoints.Resize(pulleyCount);
		for (int i = 0; i < pulleyCount; i++)
		{
			Vector2D groundAnchorA;
			Vector2D groundAnchorB;
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			float lengthA;
			float lengthB;
			float ratio;
			float constant;
			float impulse;
			float reactionImpulse;

			if (!reader.ReadVector(out groundAnchorA))
				return false;
			if (!reader.ReadVector(out groundAnchorB))
				return false;
			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadFloat(out lengthA))
				return false;
			if (!reader.ReadFloat(out lengthB))
				return false;
			if (!reader.ReadFloat(out ratio))
				return false;
			if (!reader.ReadFloat(out constant))
				return false;
			if (!reader.ReadFloat(out impulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;

			PulleyJoint joint = default;
			joint.groundAnchorA = groundAnchorA;
			joint.groundAnchorB = groundAnchorB;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.lengthA = lengthA;
			joint.lengthB = lengthB;
			joint.ratio = ratio;
			joint.constant = constant;
			joint.impulse = impulse;
			joint.reactionImpulse = reactionImpulse;
			joints.pulleyJoints[i] = joint;
		}

		int gearCount;
		if (!reader.ReadCount(out gearCount, 24))
			return false;
		joints.gearJoints.Resize(gearCount);
		for (int i = 0; i < gearCount; i++)
		{
			uint32 jointAIndex;
			uint32 jointAGeneration;
			uint32 jointBIndex;
			uint32 jointBGeneration;
			float ratio;
			float constant;
			float impulse;
			float reactionImpulse;

			if (!reader.ReadU32(out jointAIndex))
				return false;
			if (!reader.ReadU32(out jointAGeneration))
				return false;
			if (!reader.ReadU32(out jointBIndex))
				return false;
			if (!reader.ReadU32(out jointBGeneration))
				return false;
			if (!reader.ReadFloat(out ratio))
				return false;
			if (!reader.ReadFloat(out constant))
				return false;
			if (!reader.ReadFloat(out impulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;

			GearJoint joint = default;
			joint.jointA = .(jointAIndex, jointAGeneration);
			joint.jointB = .(jointBIndex, jointBGeneration);
			joint.ratio = ratio;
			joint.constant = constant;
			joint.impulse = impulse;
			joint.reactionImpulse = reactionImpulse;
			joints.gearJoints[i] = joint;
		}

		int grooveCount;
		if (!reader.ReadCount(out grooveCount, 24))
			return false;
		joints.grooveJoints.Resize(grooveCount);
		for (int i = 0; i < grooveCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localGrooveB;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float perpImpulse;
			float axialImpulse;
			float reactionImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localGrooveB))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out perpImpulse))
				return false;
			if (!reader.ReadFloat(out axialImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;

			GrooveJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localGrooveB = localGrooveB;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.perpImpulse = perpImpulse;
			joint.axialImpulse = axialImpulse;
			joint.reactionImpulse = reactionImpulse;
			joints.grooveJoints[i] = joint;
		}

		int ratchetCount;
		if (!reader.ReadCount(out ratchetCount, 24))
			return false;
		joints.ratchetJoints.Resize(ratchetCount);
		for (int i = 0; i < ratchetCount; i++)
		{
			float referenceAngle;
			float pitch;
			float phase;
			float toothAngle;
			float impulse;
			float reactionTorqueImpulse;

			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!reader.ReadFloat(out pitch))
				return false;
			if (!reader.ReadFloat(out phase))
				return false;
			if (!reader.ReadFloat(out toothAngle))
				return false;
			if (!reader.ReadFloat(out impulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			RatchetJoint joint = default;
			joint.referenceAngle = referenceAngle;
			joint.pitch = pitch;
			joint.phase = phase;
			joint.toothAngle = toothAngle;
			joint.impulse = impulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.ratchetJoints[i] = joint;
		}

		int genericCount;
		if (!reader.ReadCount(out genericCount, 24))
			return false;
		joints.genericJoints.Resize(genericCount);
		for (int i = 0; i < genericCount; i++)
		{
			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			float referenceAngle;
			GenericAxis linearX;
			GenericAxis linearY;
			GenericAxis angular;
			Vector2D linearImpulse;
			float angularImpulse;
			float reactionImpulse;
			float reactionTorqueImpulse;

			if (!reader.ReadVector(out localAnchorA))
				return false;
			if (!reader.ReadVector(out localAnchorB))
				return false;
			if (!reader.ReadVector(out worldAnchorB))
				return false;
			if (!reader.ReadFloat(out referenceAngle))
				return false;
			if (!ReadGenericAxis(ref reader, out linearX))
				return false;
			if (!ReadGenericAxis(ref reader, out linearY))
				return false;
			if (!ReadGenericAxis(ref reader, out angular))
				return false;
			if (!reader.ReadVector(out linearImpulse))
				return false;
			if (!reader.ReadFloat(out angularImpulse))
				return false;
			if (!reader.ReadFloat(out reactionImpulse))
				return false;
			if (!reader.ReadFloat(out reactionTorqueImpulse))
				return false;

			GenericJoint joint = default;
			joint.localAnchorA = localAnchorA;
			joint.localAnchorB = localAnchorB;
			joint.worldAnchorB = worldAnchorB;
			joint.referenceAngle = referenceAngle;
			joint.linearX = linearX;
			joint.linearY = linearY;
			joint.angular = angular;
			joint.linearImpulse = linearImpulse;
			joint.angularImpulse = angularImpulse;
			joint.reactionImpulse = reactionImpulse;
			joint.reactionTorqueImpulse = reactionTorqueImpulse;
			joints.genericJoints[i] = joint;
		}

		if (!ReadI32List(ref reader, joints.freeMetas))
			return false;
		if (!ReadI32List(ref reader, joints.freeDistanceJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeRevoluteJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freePrismaticJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeWheelJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeMouseJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeAuxJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeWeldJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeFrictionJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeMotorJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freePulleyJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeGearJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeGrooveJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeRatchetJoints))
			return false;
		if (!ReadI32List(ref reader, joints.freeGenericJoints))
			return false;

		int warmStartCount;
		if (!reader.ReadCount(out warmStartCount, 36))
			return false;
		warmStart.Resize(warmStartCount);
		for (int i = 0; i < warmStartCount; i++)
		{
			uint64 pairKey;
			uint64 subKey;
			uint32 featureId;
			Vector2D position;
			float normalImpulse;
			float tangentImpulse;
			if (!reader.ReadU64(out pairKey))
				return false;
			if (!reader.ReadU64(out subKey))
				return false;
			if (!reader.ReadU32(out featureId))
				return false;
			if (!reader.ReadVector(out position))
				return false;
			if (!reader.ReadFloat(out normalImpulse))
				return false;
			if (!reader.ReadFloat(out tangentImpulse))
				return false;
			warmStart[i] = .(pairKey, subKey, featureId, position, normalImpulse, tangentImpulse);
		}

		int pairCount;
		if (!reader.ReadCount(out pairCount, 33))
			return false;
		pairs.Clear();
		for (int i = 0; i < pairCount; i++)
		{
			PairState pair = .();
			int colliderA = 0;
			int colliderB = 0;
			if (!reader.ReadU32(out pair.slotA) || !reader.ReadU32(out pair.generationA)
				|| !reader.ReadI32(out colliderA) || !reader.ReadU32(out pair.tokenA)
				|| !reader.ReadU32(out pair.slotB) || !reader.ReadU32(out pair.generationB)
				|| !reader.ReadI32(out colliderB) || !reader.ReadU32(out pair.tokenB)
				|| !reader.ReadBool(out pair.isSensor))
				return false;
			pair.colliderA = (int32)colliderA;
			pair.colliderB = (int32)colliderB;
			pairs.Add(pair);
		}

		storage.tokens.Resize(slotCount);
		shapes.tokens.Resize(shapes.metas.Count);
		joints.tokens.Resize(joints.metas.Count);
		for (int i = 0; i < storage.tokens.Count; i++)
			if (!reader.ReadU32(out storage.tokens[i]))
				return false;
		for (int i = 0; i < shapes.tokens.Count; i++)
			if (!reader.ReadU32(out shapes.tokens[i]))
				return false;
		for (int i = 0; i < joints.tokens.Count; i++)
			if (!reader.ReadU32(out joints.tokens[i]))
				return false;

		if (reader.failed || reader.position != buffer.Length)
			return false;

		return true;
	}

	private static void WriteGenericAxis(Writer writer, GenericAxis axis)
	{
		writer.WriteU8((uint8)axis.mode);
		writer.WriteFloat(axis.lower);
		writer.WriteFloat(axis.upper);
		writer.WriteFloat(axis.stiffness);
		writer.WriteFloat(axis.damping);
		writer.WriteFloat(axis.motorSpeed);
		writer.WriteFloat(axis.maxMotorForce);
	}

	private static bool ReadGenericAxis(ref Reader reader, out GenericAxis axis)
	{
		axis = default;

		uint8 mode;
		float lower;
		float upper;
		float stiffness;
		float damping;
		float motorSpeed;
		float maxMotorForce;

		if (!reader.ReadU8(out mode))
			return false;
		if (!reader.ReadFloat(out lower))
			return false;
		if (!reader.ReadFloat(out upper))
			return false;
		if (!reader.ReadFloat(out stiffness))
			return false;
		if (!reader.ReadFloat(out damping))
			return false;
		if (!reader.ReadFloat(out motorSpeed))
			return false;
		if (!reader.ReadFloat(out maxMotorForce))
			return false;

		if (mode > (uint8)JointDofMode.Motor)
			return false;

		axis.mode = (JointDofMode)mode;
		axis.lower = lower;
		axis.upper = upper;
		axis.stiffness = stiffness;
		axis.damping = damping;
		axis.motorSpeed = motorSpeed;
		axis.maxMotorForce = maxMotorForce;
		return true;
	}

	private static bool ReadI32List(ref Reader reader, List<int> values)
	{
		int count;
		if (!reader.ReadCount(out count, 4))
			return false;

		values.Resize(count);
		for (int i = 0; i < count; i++)
		{
			int value;
			if (!reader.ReadI32(out value))
				return false;
			values[i] = value;
		}
		return true;
	}

	// Sequential little-endian writer over a caller-owned reusable buffer.
	public struct Writer
	{
		private List<uint8> buffer;

		public this(List<uint8> buffer, bool clear = true)
		{
			this.buffer = buffer;
			if (clear)
				buffer.Clear();
		}

		public void WriteU8(uint8 value)
		{
			buffer.Add(value);
		}

		public void WriteBool(bool value)
		{
			buffer.Add(value ? 1 : 0);
		}

		public void WriteU32(uint32 value)
		{
			buffer.Add((uint8)(value & 0xFF));
			buffer.Add((uint8)((value >> 8) & 0xFF));
			buffer.Add((uint8)((value >> 16) & 0xFF));
			buffer.Add((uint8)((value >> 24) & 0xFF));
		}

		public void WriteI32(int value)
		{
			WriteU32((uint32)value);
		}

		public void WriteU64(uint64 value)
		{
			WriteU32((uint32)value);
			WriteU32((uint32)(value >> 32));
		}

		public void WriteFloat(float value)
		{
			WriteU32(BitConverter.Convert<float, uint32>(value));
		}

		public void WriteVector(Vector2D value)
		{
			WriteFloat(value.x);
			WriteFloat(value.y);
		}

		public void WriteAABB(AABB value)
		{
			WriteVector(value.min);
			WriteVector(value.max);
		}

		public void WriteTransform(BodyTransform value)
		{
			WriteVector(value.position);
			WriteFloat(value.rotation);
		}

		public void WriteI32List(List<int> values)
		{
			WriteI32(values.Count);
			for (int i = 0; i < values.Count; i++)
				WriteI32(values[i]);
		}
	}

	// Sequential little-endian reader. Every read reports failure instead of
	// trapping, so a truncated or foreign buffer cannot corrupt the world.
	public struct Reader
	{
		private Span<uint8> buffer;
		public int position;
		public bool failed;

		public this(Span<uint8> buffer)
		{
			this.buffer = buffer;
			this.position = 0;
			this.failed = false;
		}

		public bool ReadU8(out uint8 value) mut
		{
			if (position < 0 || position >= buffer.Length)
			{
				failed = true;
				value = 0;
				return false;
			}

			value = buffer[position];
			position++;
			return true;
		}

		public bool ReadBool(out bool value) mut
		{
			uint8 raw;
			if (!ReadU8(out raw))
			{
				value = false;
				return false;
			}

			value = raw != 0;
			return true;
		}

		public bool ReadU32(out uint32 value) mut
		{
			value = 0;
			for (int i = 0; i < 4; i++)
			{
				uint8 chunk;
				if (!ReadU8(out chunk))
					return false;
				value |= (uint32)chunk << (i * 8);
			}
			return true;
		}

		public bool ReadI32(out int value) mut
		{
			uint32 raw;
			if (!ReadU32(out raw))
			{
				value = 0;
				return false;
			}

			// Sign-extend through int32: native int is 64-bit, so a plain (int)raw
			// would turn serialized -1 sentinels into 4294967295.
			value = (int)(int32)raw;
			return true;
		}

		// An element count that the remaining bytes can actually hold, so a bad
		// count cannot size an allocation. minElementBytes is a wire-size floor.
		public bool ReadCount(out int count, int minElementBytes) mut
		{
			if (ReadI32(out count) && count >= 0 && count <= (buffer.Length - position) / minElementBytes)
				return true;
			failed = true;
			count = 0;
			return false;
		}

		public bool ReadU64(out uint64 value) mut
		{
			value = 0;
			uint32 low;
			uint32 high;
			if (!ReadU32(out low))
				return false;
			if (!ReadU32(out high))
				return false;
			value = (uint64)low | ((uint64)high << 32);
			return true;
		}

		public bool ReadFloat(out float value) mut
		{
			uint32 bits;
			if (!ReadU32(out bits))
			{
				value = 0.0f;
				return false;
			}

			value = BitConverter.Convert<uint32, float>(bits);
			return true;
		}

		public bool ReadVector(out Vector2D value) mut
		{
			float x;
			float y;
			if (!ReadFloat(out x))
			{
				value = .Zero;
				return false;
			}
			if (!ReadFloat(out y))
			{
				value = .Zero;
				return false;
			}

			value = .(x, y);
			return true;
		}

		public bool ReadAABB(out AABB value) mut
		{
			Vector2D min;
			Vector2D max;
			if (!ReadVector(out min))
			{
				value = .(.Zero, .Zero);
				return false;
			}
			if (!ReadVector(out max))
			{
				value = .(.Zero, .Zero);
				return false;
			}

			value = .(min, max);
			return true;
		}

		public bool ReadTransform(out BodyTransform value) mut
		{
			Vector2D position;
			float rotation;
			if (!ReadVector(out position))
			{
				value = .(.Zero, 0.0f);
				return false;
			}
			if (!ReadFloat(out rotation))
			{
				value = .(.Zero, 0.0f);
				return false;
			}

			value = .(position, rotation);
			return true;
		}
	}
}
