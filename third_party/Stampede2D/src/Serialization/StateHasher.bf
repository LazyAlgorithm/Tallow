using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D.Serialization;

// Deterministic FNV-1a state hash. Bodies are visited in slot index order and
// inactive slots contribute a single marker, so the hash depends only on the
// simulation state and never on container iteration order. Float fields are
// hashed through their canonical IEEE-754 bit pattern (with -0.0 folded to
// +0.0f), which makes two bit-identical simulations hash identically.
public static class StateHasher
{
	public static uint64 Compute(BodyStorage storage, ShapeStorage shapes, JointStorage joints, uint64 tickCount, List<WarmStartImpulse> warmStart, List<PairState> pairs)
	{
		uint64 hash = ComputeBodies(storage, tickCount);
		HashShapes(ref hash, shapes);
		HashJoints(ref hash, joints);
		HashWarmStart(ref hash, warmStart);
		HashPairs(ref hash, pairs);
		return hash;
	}

	// Joint configuration, accumulated warm-start impulses and reaction state are
	// rollback state: two worlds with different joint impulses diverge next tick.
	private static void HashJoints(ref uint64 hash, JointStorage joints)
	{
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.metas.Count);
		for (int i = 0; i < joints.metas.Count; i++)
		{
			var meta = ref joints.metas[i];
			hash = PhysicsMath.Fnv1aHash(hash, (uint8)meta.type);
			hash = PhysicsMath.Fnv1aHash(hash, meta.bodyA.index);
			hash = PhysicsMath.Fnv1aHash(hash, meta.bodyA.generation);
			hash = PhysicsMath.Fnv1aHash(hash, meta.bodyB.index);
			hash = PhysicsMath.Fnv1aHash(hash, meta.bodyB.generation);
			hash = PhysicsMath.Fnv1aHash(hash, meta.poolIndex);
			hash = PhysicsMath.Fnv1aHash(hash, meta.nextJointIndexA);
			hash = PhysicsMath.Fnv1aHash(hash, meta.nextJointIndexB);
			hash = PhysicsMath.Fnv1aHash(hash, meta.generation);
			hash = PhysicsMath.Fnv1aHash(hash, meta.active ? (uint8)1 : (uint8)0);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)(uint16)meta.flags);
			hash = PhysicsMath.Fnv1aHash(hash, meta.breakForce);
			hash = PhysicsMath.Fnv1aHash(hash, meta.breakTorque);
			hash = PhysicsMath.Fnv1aHash(hash, meta.reactionForce);
			hash = PhysicsMath.Fnv1aHash(hash, meta.reactionTorque);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.distanceJoints.Count);
		for (int i = 0; i < joints.distanceJoints.Count; i++)
		{
			var joint = ref joints.distanceJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.minLength);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxLength);
			hash = PhysicsMath.Fnv1aHash(hash, joint.restLength);
			hash = PhysicsMath.Fnv1aHash(hash, joint.frequency);
			hash = PhysicsMath.Fnv1aHash(hash, joint.dampingRatio);
			hash = PhysicsMath.Fnv1aHash(hash, joint.impulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			// Hashed only when set, so older joint scenes keep their hash.
			if (joint.stiffness != 0.0f || joint.damping != 0.0f)
			{
				hash = PhysicsMath.Fnv1aHash(hash, joint.stiffness);
				hash = PhysicsMath.Fnv1aHash(hash, joint.damping);
			}
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.revoluteJoints.Count);
		for (int i = 0; i < joints.revoluteJoints.Count; i++)
		{
			var joint = ref joints.revoluteJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxMotorTorque);
			hash = PhysicsMath.Fnv1aHash(hash, joint.frequency);
			hash = PhysicsMath.Fnv1aHash(hash, joint.dampingRatio);
			hash = HashVector(hash, joint.pointImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
			if (joint.motorStiffness != 0.0f || joint.motorDamping != 0.0f || joint.motorTarget != 0.0f)
			{
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorStiffness);
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorDamping);
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorTarget);
			}
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.prismaticJoints.Count);
		for (int i = 0; i < joints.prismaticJoints.Count; i++)
		{
			var joint = ref joints.prismaticJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = HashVector(hash, joint.localAxisA);
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerTranslation);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperTranslation);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxMotorForce);
			hash = PhysicsMath.Fnv1aHash(hash, joint.perpImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
			if (joint.motorStiffness != 0.0f || joint.motorDamping != 0.0f || joint.motorTarget != 0.0f)
			{
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorStiffness);
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorDamping);
				hash = PhysicsMath.Fnv1aHash(hash, joint.motorTarget);
			}
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.wheelJoints.Count);
		for (int i = 0; i < joints.wheelJoints.Count; i++)
		{
			var joint = ref joints.wheelJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = HashVector(hash, joint.localAxisA);
			hash = PhysicsMath.Fnv1aHash(hash, joint.frequency);
			hash = PhysicsMath.Fnv1aHash(hash, joint.dampingRatio);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxMotorTorque);
			hash = PhysicsMath.Fnv1aHash(hash, joint.perpImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.springImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.mouseJoints.Count);
		for (int i = 0; i < joints.mouseJoints.Count; i++)
		{
			var joint = ref joints.mouseJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.target);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxForce);
			hash = PhysicsMath.Fnv1aHash(hash, joint.frequency);
			hash = PhysicsMath.Fnv1aHash(hash, joint.dampingRatio);
			hash = HashVector(hash, joint.pointImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.auxJoints.Count);
		for (int i = 0; i < joints.auxJoints.Count; i++)
		{
			var joint = ref joints.auxJoints[i];
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.restAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxMotorTorque);
			hash = PhysicsMath.Fnv1aHash(hash, joint.frequency);
			hash = PhysicsMath.Fnv1aHash(hash, joint.dampingRatio);
			hash = PhysicsMath.Fnv1aHash(hash, joint.springImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lowerImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.upperImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.motorImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.weldJoints.Count);
		for (int i = 0; i < joints.weldJoints.Count; i++)
		{
			var joint = ref joints.weldJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.stiffness);
			hash = PhysicsMath.Fnv1aHash(hash, joint.damping);
			hash = HashVector(hash, joint.pointImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.frictionJoints.Count);
		for (int i = 0; i < joints.frictionJoints.Count; i++)
		{
			var joint = ref joints.frictionJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxForce);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxTorque);
			hash = HashVector(hash, joint.linearImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.motorJoints.Count);
		for (int i = 0; i < joints.motorJoints.Count; i++)
		{
			var joint = ref joints.motorJoints[i];
			hash = HashVector(hash, joint.linearOffset);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularOffset);
			hash = PhysicsMath.Fnv1aHash(hash, joint.correctionFactor);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxForce);
			hash = PhysicsMath.Fnv1aHash(hash, joint.maxTorque);
			hash = HashVector(hash, joint.linearImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.pulleyJoints.Count);
		for (int i = 0; i < joints.pulleyJoints.Count; i++)
		{
			var joint = ref joints.pulleyJoints[i];
			hash = HashVector(hash, joint.groundAnchorA);
			hash = HashVector(hash, joint.groundAnchorB);
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lengthA);
			hash = PhysicsMath.Fnv1aHash(hash, joint.lengthB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.ratio);
			hash = PhysicsMath.Fnv1aHash(hash, joint.constant);
			hash = PhysicsMath.Fnv1aHash(hash, joint.impulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
		}

		// Gear references are part of the state: a peer must resolve the same two
		// joints for the constraint to be replayed identically.
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.gearJoints.Count);
		for (int i = 0; i < joints.gearJoints.Count; i++)
		{
			var joint = ref joints.gearJoints[i];
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)joint.jointA.index);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)joint.jointA.generation);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)joint.jointB.index);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)joint.jointB.generation);
			hash = PhysicsMath.Fnv1aHash(hash, joint.ratio);
			hash = PhysicsMath.Fnv1aHash(hash, joint.constant);
			hash = PhysicsMath.Fnv1aHash(hash, joint.impulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.grooveJoints.Count);
		for (int i = 0; i < joints.grooveJoints.Count; i++)
		{
			var joint = ref joints.grooveJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localGrooveB);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.perpImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.axialImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
		}

		// The latched tooth is solver state: two peers that diverge on it would
		// ratchet differently, so it is part of the hash.
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.ratchetJoints.Count);
		for (int i = 0; i < joints.ratchetJoints.Count; i++)
		{
			var joint = ref joints.ratchetJoints[i];
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.pitch);
			hash = PhysicsMath.Fnv1aHash(hash, joint.phase);
			hash = PhysicsMath.Fnv1aHash(hash, joint.toothAngle);
			hash = PhysicsMath.Fnv1aHash(hash, joint.impulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.genericJoints.Count);
		for (int i = 0; i < joints.genericJoints.Count; i++)
		{
			var joint = ref joints.genericJoints[i];
			hash = HashVector(hash, joint.localAnchorA);
			hash = HashVector(hash, joint.localAnchorB);
			hash = HashVector(hash, joint.worldAnchorB);
			hash = PhysicsMath.Fnv1aHash(hash, joint.referenceAngle);
			hash = HashGenericAxis(hash, joint.linearX);
			hash = HashGenericAxis(hash, joint.linearY);
			hash = HashGenericAxis(hash, joint.angular);
			hash = HashVector(hash, joint.linearImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.angularImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, joint.reactionTorqueImpulse);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeMetas.Count);
		for (int i = 0; i < joints.freeMetas.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeMetas[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeDistanceJoints.Count);
		for (int i = 0; i < joints.freeDistanceJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeDistanceJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeRevoluteJoints.Count);
		for (int i = 0; i < joints.freeRevoluteJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeRevoluteJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freePrismaticJoints.Count);
		for (int i = 0; i < joints.freePrismaticJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freePrismaticJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeWheelJoints.Count);
		for (int i = 0; i < joints.freeWheelJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeWheelJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeMouseJoints.Count);
		for (int i = 0; i < joints.freeMouseJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeMouseJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeAuxJoints.Count);
		for (int i = 0; i < joints.freeAuxJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeAuxJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeWeldJoints.Count);
		for (int i = 0; i < joints.freeWeldJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeWeldJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeFrictionJoints.Count);
		for (int i = 0; i < joints.freeFrictionJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeFrictionJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeMotorJoints.Count);
		for (int i = 0; i < joints.freeMotorJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeMotorJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freePulleyJoints.Count);
		for (int i = 0; i < joints.freePulleyJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freePulleyJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeGearJoints.Count);
		for (int i = 0; i < joints.freeGearJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeGearJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeGrooveJoints.Count);
		for (int i = 0; i < joints.freeGrooveJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeGrooveJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeRatchetJoints.Count);
		for (int i = 0; i < joints.freeRatchetJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeRatchetJoints[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)joints.freeGenericJoints.Count);
		for (int i = 0; i < joints.freeGenericJoints.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, joints.freeGenericJoints[i]);
	}

	// A configurable axis contributes its mode and every tuning value; unused
	// fields are still hashed so two authoring paths that differ invisibly to the
	// solver produce different hashes.
	private static uint64 HashGenericAxis(uint64 hash, GenericAxis axis)
	{
		var result = hash;
		result = PhysicsMath.Fnv1aHash(result, (uint8)axis.mode);
		result = PhysicsMath.Fnv1aHash(result, axis.lower);
		result = PhysicsMath.Fnv1aHash(result, axis.upper);
		result = PhysicsMath.Fnv1aHash(result, axis.stiffness);
		result = PhysicsMath.Fnv1aHash(result, axis.damping);
		result = PhysicsMath.Fnv1aHash(result, axis.motorSpeed);
		result = PhysicsMath.Fnv1aHash(result, axis.maxMotorForce);
		return result;
	}

	// The cached contact impulses decide next tick's trajectory, so a state hash
	// that ignored them could call two divergent futures identical. The mirror
	// list is emitted in deterministic manifold order.
	private static void HashPairs(ref uint64 hash, List<PairState> pairs)
	{
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)pairs.Count);
		for (let pair in pairs)
		{
			hash = PhysicsMath.Fnv1aHash(hash, pair.slotA);
			hash = PhysicsMath.Fnv1aHash(hash, pair.generationA);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)pair.colliderA);
			hash = PhysicsMath.Fnv1aHash(hash, pair.slotB);
			hash = PhysicsMath.Fnv1aHash(hash, pair.generationB);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)pair.colliderB);
			hash = PhysicsMath.Fnv1aHash(hash, pair.isSensor ? (uint8)1 : (uint8)0);
		}
	}

	private static void HashWarmStart(ref uint64 hash, List<WarmStartImpulse> warmStart)
	{
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)warmStart.Count);
		for (int i = 0; i < warmStart.Count; i++)
		{
			var impulse = ref warmStart[i];
			hash = PhysicsMath.Fnv1aHash(hash, impulse.pairKey);
			hash = PhysicsMath.Fnv1aHash(hash, impulse.subKey);
			hash = PhysicsMath.Fnv1aHash(hash, impulse.featureId);
			hash = HashVector(hash, impulse.position);
			hash = PhysicsMath.Fnv1aHash(hash, impulse.normalImpulse);
			hash = PhysicsMath.Fnv1aHash(hash, impulse.tangentImpulse);
		}
	}

	public static uint64 ComputeBodies(BodyStorage storage, uint64 tickCount)
	{
		uint64 hash = PhysicsMath.FnvOffsetBasis;
		hash = PhysicsMath.Fnv1aHash(hash, tickCount);

		int slotCount = storage.positions.Count;
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)slotCount);

		for (int i = 0; i < slotCount; i++)
		{
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)i);

			bool isActive = storage.active[i];
			hash = PhysicsMath.Fnv1aHash(hash, isActive ? (uint8)1 : (uint8)0);
			if (!isActive)
				continue;

			hash = PhysicsMath.Fnv1aHash(hash, storage.generations[i]);
			hash = PhysicsMath.Fnv1aHash(hash, (uint8)storage.flags[i]);
			hash = PhysicsMath.Fnv1aHash(hash, (uint8)storage.massModes[i]);
			hash = PhysicsMath.Fnv1aHash(hash, (uint8)storage.motions[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.hasTargets[i] ? (uint8)1 : (uint8)0);
			if (storage.hasTargets[i])
			{
				hash = HashVector(hash, storage.targetPositions[i]);
				hash = PhysicsMath.Fnv1aHash(hash, storage.targetRotations[i]);
				if (storage.extras[i].targetDelay > 0)
					hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].targetDelay);
			}
			hash = PhysicsMath.Fnv1aHash(hash, (int32)storage.colliderTypes[i]);

			hash = HashVector(hash, storage.positions[i]);
			hash = HashVector(hash, storage.prevPositions[i]);
			hash = HashVector(hash, storage.velocities[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.rotations[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.prevRotations[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.angularVelocities[i]);

			hash = PhysicsMath.Fnv1aHash(hash, storage.masses[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.invMasses[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.inertias[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.invInertias[i]);
			hash = HashVector(hash, storage.centersOfMass[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.gravityScales[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.linearDampings[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.angularDampings[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].additionalMass);
			hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].maxLinearSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].maxAngularSpeed);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)storage.extras[i].massOverrides);
			if (storage.extras[i].disallowSleep || storage.extras[i].sleepLinearSpeed != 0.0f || storage.extras[i].sleepAngularSpeed != 0.0f || storage.extras[i].sleepTime != 0.0f)
			{
				// Only hashed when set, so default bodies keep the golden hash.
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].disallowSleep ? 1 : 0);
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].sleepLinearSpeed);
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].sleepAngularSpeed);
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].sleepTime);
			}
			if (storage.extras[i].ignoredEffectors != 0)
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].ignoredEffectors);
			if (storage.extras[i].snapToPlatform)
			{
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].platform.index);
				hash = PhysicsMath.Fnv1aHash(hash, storage.extras[i].platform.generation);
				hash = HashVector(hash, storage.extras[i].platformVelocity);
			}

			// Accumulators and rest timers are carried into the next tick, so they
			// are rollback state just like transforms and velocities.
			hash = HashVector(hash, storage.forces[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.torques[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.sleepTimers[i]);
			hash = PhysicsMath.Fnv1aHash(hash, storage.firstJointIndices[i]);
		}

		return hash;
	}

	public static uint64 ComputeJoints(JointStorage joints)
	{
		uint64 hash = PhysicsMath.FnvOffsetBasis;
		HashJoints(ref hash, joints);
		return hash;
	}

	// Touching pairs and the warm-start impulses carried with them.
	public static uint64 ComputePairs(List<WarmStartImpulse> warmStart, List<PairState> pairs)
	{
		uint64 hash = PhysicsMath.FnvOffsetBasis;
		HashWarmStart(ref hash, warmStart);
		HashPairs(ref hash, pairs);
		return hash;
	}

	public static uint64 ComputeShapes(ShapeStorage shapes)
	{
		uint64 hash = PhysicsMath.FnvOffsetBasis;
		HashShapes(ref hash, shapes);
		return hash;
	}

	private static uint64 HashVector(uint64 hash, Vector2D value)
	{
		var result = hash;
		result = PhysicsMath.Fnv1aHash(result, value.x);
		result = PhysicsMath.Fnv1aHash(result, value.y);
		return result;
	}

	private static void HashShapes(ref uint64 hash, ShapeStorage shapes)
	{
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.circles.Count);
		for (int i = 0; i < shapes.circles.Count; i++)
		{
			var shape = ref shapes.circles[i];
			hash = PhysicsMath.Fnv1aHash(hash, shape.radius);
			hash = HashVector(hash, shape.offset);
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.boxes.Count);
		for (int i = 0; i < shapes.boxes.Count; i++)
		{
			var shape = ref shapes.boxes[i];
			hash = HashVector(hash, shape.halfExtents);
			hash = HashVector(hash, shape.offset);
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.capsules.Count);
		for (int i = 0; i < shapes.capsules.Count; i++)
		{
			var shape = ref shapes.capsules[i];
			hash = HashVector(hash, shape.p1);
			hash = HashVector(hash, shape.p2);
			hash = PhysicsMath.Fnv1aHash(hash, shape.radius);
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.polygons.Count);
		for (int i = 0; i < shapes.polygons.Count; i++)
		{
			var shape = ref shapes.polygons[i];
			hash = PhysicsMath.Fnv1aHash(hash, (int32)shape.count);
			for (int v = 0; v < shape.count && v < PolygonShape.MaxVertices; v++)
			{
				hash = HashVector(hash, shape.vertices[v]);
				hash = HashVector(hash, shape.normals[v]);
			}
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
			if (shape.radius != 0.0f)
				hash = PhysicsMath.Fnv1aHash(hash, shape.radius);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.segments.Count);
		for (int i = 0; i < shapes.segments.Count; i++)
		{
			var shape = ref shapes.segments[i];
			hash = HashVector(hash, shape.p1);
			hash = HashVector(hash, shape.p2);
			hash = HashVector(hash, shape.ghostPrev);
			hash = HashVector(hash, shape.ghostNext);
			hash = PhysicsMath.Fnv1aHash(hash, shape.hasGhostVertices ? (uint8)1 : (uint8)0);
			hash = PhysicsMath.Fnv1aHash(hash, shape.isOneSided ? (uint8)1 : (uint8)0);
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.chains.Count);
		for (int i = 0; i < shapes.chains.Count; i++)
		{
			var shape = ref shapes.chains[i];
			hash = PhysicsMath.Fnv1aHash(hash, shape.start);
			hash = PhysicsMath.Fnv1aHash(hash, shape.count);
			hash = PhysicsMath.Fnv1aHash(hash, shape.loop ? (uint8)1 : (uint8)0);
			if (shape.isTwoSided)
				hash = PhysicsMath.Fnv1aHash(hash, (uint8)2);
			hash = PhysicsMath.Fnv1aHash(hash, shape.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, shape.friction);
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.metas.Count);
		for (int i = 0; i < shapes.metas.Count; i++)
		{
			var meta = ref shapes.metas[i];
			hash = PhysicsMath.Fnv1aHash(hash, (int32)meta.type);
			hash = PhysicsMath.Fnv1aHash(hash, meta.filter.categoryBits);
			hash = PhysicsMath.Fnv1aHash(hash, meta.filter.maskBits);
			hash = PhysicsMath.Fnv1aHash(hash, meta.filter.groupIndex);
			hash = PhysicsMath.Fnv1aHash(hash, meta.restitution);
			hash = PhysicsMath.Fnv1aHash(hash, meta.friction);
			hash = PhysicsMath.Fnv1aHash(hash, meta.density);
			hash = PhysicsMath.Fnv1aHash(hash, meta.bodyIndex);
			hash = PhysicsMath.Fnv1aHash(hash, meta.nextShapeIndex);
			hash = PhysicsMath.Fnv1aHash(hash, meta.poolIndex);
			hash = PhysicsMath.Fnv1aHash(hash, meta.generation);
			hash = PhysicsMath.Fnv1aHash(hash, meta.active ? (uint8)1 : (uint8)0);
			hash = PhysicsMath.Fnv1aHash(hash, meta.isSensor ? (uint8)1 : (uint8)0);
			// Hashed only when non-default so worlds that never set a rule keep their hash.
			if (meta.frictionCombine != .Average || meta.restitutionCombine != .Average)
			{
				hash = PhysicsMath.Fnv1aHash(hash, (uint8)meta.frictionCombine);
				hash = PhysicsMath.Fnv1aHash(hash, (uint8)meta.restitutionCombine);
			}
			if (meta.reportContacts || meta.forceThreshold != 0.0f)
			{
				hash = PhysicsMath.Fnv1aHash(hash, meta.reportContacts ? (uint8)1 : (uint8)0);
				hash = PhysicsMath.Fnv1aHash(hash, meta.forceThreshold);
			}
			if (meta.oneWayDirection != .Zero || meta.surfaceSpeed != 0.0f)
			{
				hash = HashVector(hash, meta.oneWayDirection);
				hash = PhysicsMath.Fnv1aHash(hash, meta.oneWayCos);
				hash = PhysicsMath.Fnv1aHash(hash, meta.surfaceSpeed);
			}
			if (meta.effector.type != .None)
			{
				hash = PhysicsMath.Fnv1aHash(hash, (uint8)meta.effector.type);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.layers);
				hash = HashVector(hash, meta.effector.vector);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.strength);
				hash = PhysicsMath.Fnv1aHash(hash, (uint8)meta.effector.falloff);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.distance);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.massIndependent ? (uint8)1 : (uint8)0);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.linearDrag);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.angularDrag);
				hash = PhysicsMath.Fnv1aHash(hash, meta.effector.surfaceLevel);
			}
		}

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.firstShapeIndices.Count);
		for (int i = 0; i < shapes.firstShapeIndices.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.firstShapeIndices[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.chainVertices.Count);
		for (int i = 0; i < shapes.chainVertices.Count; i++)
			hash = HashVector(hash, shapes.chainVertices[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeMetas.Count);
		for (int i = 0; i < shapes.freeMetas.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeMetas[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeCircles.Count);
		for (int i = 0; i < shapes.freeCircles.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeCircles[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeBoxes.Count);
		for (int i = 0; i < shapes.freeBoxes.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeBoxes[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeCapsules.Count);
		for (int i = 0; i < shapes.freeCapsules.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeCapsules[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freePolygons.Count);
		for (int i = 0; i < shapes.freePolygons.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freePolygons[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeSegments.Count);
		for (int i = 0; i < shapes.freeSegments.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeSegments[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeChains.Count);
		for (int i = 0; i < shapes.freeChains.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeChains[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeChainStarts.Count);
		for (int i = 0; i < shapes.freeChainStarts.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeChainStarts[i]);

		hash = PhysicsMath.Fnv1aHash(hash, (uint32)shapes.freeChainCounts.Count);
		for (int i = 0; i < shapes.freeChainCounts.Count; i++)
			hash = PhysicsMath.Fnv1aHash(hash, shapes.freeChainCounts[i]);
	}
}
