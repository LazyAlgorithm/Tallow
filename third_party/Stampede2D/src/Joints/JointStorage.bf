using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Globals;

namespace Stampede2D.Joints;

// Metadata shared by every joint type. Typed tuning data lives in the matching
// per-type pool (poolIndex), exactly like ShapeStorage. The two intrusive links
// place the joint in its bodyA and bodyB lists; BodyStorage.firstJointIndices
// stores the heads, so a joint between two bodies is reachable from either one.
[System.Reflect(.NonStaticFields)]
public struct JointMeta
{
	public JointType type;
	public BodyId bodyA;
	public BodyId bodyB;              // Invalid = anchored to the world point
	public int poolIndex;
	public int nextJointIndexA;
	public int nextJointIndexB;
	public uint32 generation;
	public bool active;
	public JointFlags flags;
	public float breakForce;          // float.MaxValue = unbreakable
	public float breakTorque;
	public float reactionForce;       // |accumulated impulse| / dt, last tick
	public float reactionTorque;
}

// Deterministic joint storage: a shared JointMeta slot array plus one typed pool
// per joint type. Slots are reused through a LIFO free list; generations make
// stale JointIds harmless. All per-body relationships are maintained here so the
// broadphase (collideConnected), the wake pass and the sleep islands can walk
// them without touching the typed pools.
public class JointStorage
{
	// (1e-5 m)^2: a shorter groove has no usable axis.
	const float MinGrooveLengthSquared = 0.0000001f;

	public BodyStorage bodies;

	public List<JointMeta> metas = new .() ~ delete _;
	public List<DistanceJoint> distanceJoints = new .() ~ delete _;
	public List<RevoluteJoint> revoluteJoints = new .() ~ delete _;
	public List<PrismaticJoint> prismaticJoints = new .() ~ delete _;
	public List<WheelJoint> wheelJoints = new .() ~ delete _;
	public List<MouseJoint> mouseJoints = new .() ~ delete _;
	public List<AuxJoint> auxJoints = new .() ~ delete _;
	public List<WeldJoint> weldJoints = new .() ~ delete _;
	public List<FrictionJoint> frictionJoints = new .() ~ delete _;
	public List<MotorJoint> motorJoints = new .() ~ delete _;
	public List<PulleyJoint> pulleyJoints = new .() ~ delete _;
	public List<GearJoint> gearJoints = new .() ~ delete _;
	public List<GrooveJoint> grooveJoints = new .() ~ delete _;
	public List<RatchetJoint> ratchetJoints = new .() ~ delete _;
	public List<GenericJoint> genericJoints = new .() ~ delete _;

	public List<int> freeMetas = new .() ~ delete _;
	// World-scoped never-reused joint token per slot, assigned at ReserveSlot.
	public List<uint32> tokens = new .() ~ delete _;
	public List<int> freeDistanceJoints = new .() ~ delete _;
	public List<int> freeRevoluteJoints = new .() ~ delete _;
	public List<int> freePrismaticJoints = new .() ~ delete _;
	public List<int> freeWheelJoints = new .() ~ delete _;
	public List<int> freeMouseJoints = new .() ~ delete _;
	public List<int> freeAuxJoints = new .() ~ delete _;
	public List<int> freeWeldJoints = new .() ~ delete _;
	public List<int> freeFrictionJoints = new .() ~ delete _;
	public List<int> freeMotorJoints = new .() ~ delete _;
	public List<int> freePulleyJoints = new .() ~ delete _;
	public List<int> freeGearJoints = new .() ~ delete _;
	public List<int> freeGrooveJoints = new .() ~ delete _;
	public List<int> freeRatchetJoints = new .() ~ delete _;
	public List<int> freeGenericJoints = new .() ~ delete _;

	// Scratch list used by DestroyJointsOfBody, kept so body destruction does
	// not allocate in steady state.
	private List<int> destroyScratch = new .() ~ delete _;

	// Gear joints that reference a joint being destroyed. Filled in ascending
	// joint-slot order so dependent destruction is deterministic.
	private List<JointId> dependentGears = new .() ~ delete _;

	public this(BodyStorage bodies)
	{
		this.bodies = bodies;
	}

	public int SlotCount => metas.Count;

	public int GetActiveJointCount()
	{
		int count = 0;
		for (int i = 0; i < metas.Count; i++)
		{
			if (metas[i].active)
				count++;
		}
		return count;
	}

	public bool IsValid(JointId id)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return false;
		return metas[index].active && metas[index].generation == id.generation;
	}

	public bool TryGetMeta(JointId id, out int index)
	{
		index = (int)id.index;
		if (!IsValid(id))
			return false;
		return true;
	}

	// Reserves a slot with a fresh generation without activating it. Queued
	// CreateJoint commands carry this pre-assigned handle so lockstep peers agree
	// on the id before the joint exists.
	public JointId ReserveSlot()
	{
		int index;
		if (freeMetas.Count > 0)
			index = freeMetas.PopBack();
		else
		{
			index = metas.Count;
			JointMeta fresh = default;
			metas.Add(fresh);
		}
		while (tokens.Count < metas.Count)
			tokens.Add(0);
		tokens[index] = TokenSource.Next();

		JointMeta meta = default;
		meta.bodyA = BodyId.Invalid;
		meta.bodyB = BodyId.Invalid;
		meta.poolIndex = -1;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = metas[index].generation;
		meta.generation++;
		if (meta.generation == 0)
			meta.generation = 1;
		meta.type = .None;
		meta.active = false;
		metas[index] = meta;
		return .((uint32)index, meta.generation);
	}

	public JointId CreateDistanceJoint(DistanceJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateJoint(id, def);
		return id;
	}

	// Fills a previously reserved slot. Bad handles (invalid bodyA, stale id)
	// release the slot again and leave the storage unchanged.
	public void ApplyCreateJoint(JointId id, DistanceJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			// A joint between a body and itself is meaningless.
			freeMetas.Add(index);
			return;
		}

		Vector2D anchorA = bodies.positions[bodyIndexA]
			+ def.localAnchorA.Rotate(bodies.rotations[bodyIndexA]);
		Vector2D anchorB;
		if (hasBodyB)
			anchorB = bodies.positions[bodyIndexB] + def.localAnchorB.Rotate(bodies.rotations[bodyIndexB]);
		else
			anchorB = def.worldAnchorB;

		float anchorDistance = (anchorB - anchorA).Length;
		float restLength = def.restLength >= 0.0f ? def.restLength : anchorDistance;
		float minLength = restLength;
		float maxLength = restLength;
		if (def.hasLengthBounds)
		{
			minLength = def.minLength >= 0.0f ? def.minLength : 0.0f;
			maxLength = def.maxLength >= 0.0f ? def.maxLength : restLength;
			if (maxLength < minLength)
				maxLength = minLength;
		}

		int poolIndex = AllocateDistanceSlot();
		DistanceJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.minLength = minLength;
		joint.maxLength = maxLength;
		joint.restLength = restLength;
		joint.frequency = def.frequency > 0.0f ? def.frequency : 0.0f;
		joint.dampingRatio = def.dampingRatio;
		distanceJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.useSpring && def.frequency > 0.0f)
			flags = flags | .UseSpring;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Distance;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateRevoluteJoint(RevoluteJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateRevoluteJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Revolute joint. The reference angle is captured
	// from the current body rotations unless the def supplies one explicitly.
	public void ApplyCreateRevoluteJoint(JointId id, RevoluteJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		float lowerAngle = def.lowerAngle;
		float upperAngle = def.upperAngle;
		if (upperAngle < lowerAngle)
		{
			float swap = lowerAngle;
			lowerAngle = upperAngle;
			upperAngle = swap;
		}

		int poolIndex = AllocateRevoluteSlot();
		RevoluteJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.referenceAngle = referenceAngle;
		joint.lowerAngle = lowerAngle;
		joint.upperAngle = upperAngle;
		joint.motorSpeed = def.enableMotor ? def.motorSpeed : 0.0f;
		joint.maxMotorTorque = def.maxMotorTorque > 0.0f ? def.maxMotorTorque : 0.0f;
		joint.frequency = def.frequency > 0.0f ? def.frequency : 0.0f;
		joint.dampingRatio = def.dampingRatio;
		revoluteJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.enableLimit)
			flags = flags | .EnableLimit;
		if (def.enableMotor)
			flags = flags | .EnableMotor;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Revolute;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreatePrismaticJoint(PrismaticJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreatePrismaticJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Prismatic (slider) joint. The reference angle
	// and the axis are captured from the current body transforms; limits are
	// normalized so lower <= upper, and the local axis is normalized with a
	// deterministic fallback when the def carries a zero axis.
	public void ApplyCreatePrismaticJoint(JointId id, PrismaticJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		float lowerTranslation = def.lowerTranslation;
		float upperTranslation = def.upperTranslation;
		if (upperTranslation < lowerTranslation)
		{
			float swap = lowerTranslation;
			lowerTranslation = upperTranslation;
			upperTranslation = swap;
		}

		Vector2D axis = def.localAxisA.Normalized;
		if (axis.LengthSquared <= 0.0f)
			axis = .(1.0f, 0.0f);

		int poolIndex = AllocatePrismaticSlot();
		PrismaticJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.localAxisA = axis;
		joint.referenceAngle = referenceAngle;
		joint.lowerTranslation = lowerTranslation;
		joint.upperTranslation = upperTranslation;
		joint.motorSpeed = def.enableMotor ? def.motorSpeed : 0.0f;
		joint.maxMotorForce = def.maxMotorForce > 0.0f ? def.maxMotorForce : 0.0f;
		prismaticJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.enableLimit)
			flags = flags | .EnableLimit;
		if (def.enableMotor)
			flags = flags | .EnableMotor;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Prismatic;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateWheelJoint(WheelJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateWheelJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Wheel joint. The suspension axis is captured
	// from body A's current transform and the spring flags follow frequency.
	public void ApplyCreateWheelJoint(JointId id, WheelJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		Vector2D axis = def.localAxisA.Normalized;
		if (axis.LengthSquared <= 0.0f)
			axis = .(0.0f, 1.0f);

		int poolIndex = AllocateWheelSlot();
		WheelJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.localAxisA = axis;
		joint.frequency = def.frequency > 0.0f ? def.frequency : 0.0f;
		joint.dampingRatio = def.dampingRatio;
		joint.motorSpeed = def.enableMotor ? def.motorSpeed : 0.0f;
		joint.maxMotorTorque = def.maxMotorTorque > 0.0f ? def.maxMotorTorque : 0.0f;
		wheelJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (joint.frequency > 0.0f)
			flags = flags | .UseSpring;
		if (def.enableMotor && joint.maxMotorTorque > 0.0f)
			flags = flags | .EnableMotor;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Wheel;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateMouseJoint(MouseJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateMouseJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Mouse joint. The body is bodyA; bodyB is the
	// fixed world target, so the joint has no second body to wake.
	public void ApplyCreateMouseJoint(JointId id, MouseJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.body, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int poolIndex = AllocateMouseSlot();
		MouseJoint joint = default;
		joint.localAnchorA = def.localAnchor;
		joint.target = def.target;
		joint.maxForce = def.maxForce > 0.0f ? def.maxForce : 0.0f;
		joint.frequency = def.frequency > 0.0f ? def.frequency : 5.0f;
		joint.dampingRatio = def.dampingRatio;
		mouseJoints[poolIndex] = joint;

		JointFlags flags = .Enabled | .UseSpring | .IsWorldAnchor;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Mouse;
		meta.bodyA = def.body;
		meta.bodyB = BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
	}

	public JointId CreateAuxJoint(AuxJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateAuxJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a DampedRotarySpring, RotaryLimit or SimpleMotor.
	// All three share one typed pool; the relative angle is captured from the
	// current body rotations unless the def supplies one explicitly. The pool
	// fields that do not belong to the joint's type stay zero, which keeps the
	// state hash deterministic because creation always starts from default.
	public void ApplyCreateAuxJoint(JointId id, AuxJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		if (def.type != .DampedRotarySpring && def.type != .RotaryLimit && def.type != .SimpleMotor)
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		float lowerAngle = def.lowerAngle;
		float upperAngle = def.upperAngle;
		if (upperAngle < lowerAngle)
		{
			float swap = lowerAngle;
			lowerAngle = upperAngle;
			upperAngle = swap;
		}

		int poolIndex = AllocateAuxSlot();
		AuxJoint joint = default;
		joint.referenceAngle = referenceAngle;
		joint.restAngle = def.type == .DampedRotarySpring ? def.restAngle : 0.0f;
		joint.lowerAngle = def.type == .RotaryLimit ? lowerAngle : 0.0f;
		joint.upperAngle = def.type == .RotaryLimit ? upperAngle : 0.0f;
		joint.motorSpeed = def.type == .SimpleMotor ? def.motorSpeed : 0.0f;
		joint.maxMotorTorque = def.type == .SimpleMotor && def.maxMotorTorque > 0.0f ? def.maxMotorTorque : 0.0f;
		joint.frequency = def.type == .DampedRotarySpring && def.frequency > 0.0f ? def.frequency : 0.0f;
		joint.dampingRatio = def.type == .DampedRotarySpring ? def.dampingRatio : 0.0f;
		auxJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.type == .DampedRotarySpring && joint.frequency > 0.0f)
			flags = flags | .UseSpring;
		if (def.type == .RotaryLimit)
			flags = flags | .EnableLimit;
		if (def.type == .SimpleMotor && joint.maxMotorTorque > 0.0f)
			flags = flags | .EnableMotor;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = def.type;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateWeldJoint(WeldJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateWeldJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Weld joint. The reference angle is captured
	// from the body rotations unless the def supplies one explicitly; a positive
	// stiffness activates the soft rows and the UseSpring flag that keeps the
	// island awake.
	public void ApplyCreateWeldJoint(JointId id, WeldJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		float stiffness = def.stiffness > 0.0f ? def.stiffness : 0.0f;
		float damping = stiffness > 0.0f && def.damping > 0.0f ? def.damping : 0.0f;

		int poolIndex = AllocateWeldSlot();
		WeldJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.referenceAngle = referenceAngle;
		joint.stiffness = stiffness;
		joint.damping = damping;
		weldJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (stiffness > 0.0f)
			flags = flags | .UseSpring;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Weld;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateFrictionJoint(FrictionJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateFrictionJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Friction joint. Negative caps are treated as
	// zero, which makes the matching row inactive without extra per-tick work.
	public void ApplyCreateFrictionJoint(JointId id, FrictionJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		int poolIndex = AllocateFrictionSlot();
		FrictionJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = def.worldAnchorB;
		joint.maxForce = def.maxForce > 0.0f ? def.maxForce : 0.0f;
		joint.maxTorque = def.maxTorque > 0.0f ? def.maxTorque : 0.0f;
		frictionJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Friction;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateMotorJoint(MotorJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateMotorJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Box2D-style Motor joint. It needs two live
	// bodies (the target pose is relative to body A), so an invalid body B
	// releases the slot. correctionFactor is clamped to [0, 1]; negative force
	// and torque caps are treated as zero.
	public void ApplyCreateMotorJoint(JointId id, MotorJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB;
		if (!bodies.TryGetIndex(def.bodyB, out bodyIndexB) || bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		int poolIndex = AllocateMotorSlot();
		MotorJoint joint = default;
		joint.linearOffset = def.linearOffset;
		joint.angularOffset = def.angularOffset;
		joint.correctionFactor = Math.Clamp(def.correctionFactor, 0.0f, 1.0f);
		joint.maxForce = def.maxForce > 0.0f ? def.maxForce : 0.0f;
		joint.maxTorque = def.maxTorque > 0.0f ? def.maxTorque : 0.0f;
		motorJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (joint.maxForce > 0.0f || joint.maxTorque > 0.0f)
			flags = flags | .EnableMotor;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Motor;
		meta.bodyA = def.bodyA;
		meta.bodyB = def.bodyB;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		AttachToChain(index, bodyIndexB);
	}

	public JointId CreatePulleyJoint(PulleyJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreatePulleyJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Pulley joint. Two live, distinct bodies are
	// required: each body anchor is pulled towards its own fixed ground anchor.
	// Missing rope lengths are derived from the current anchor distances and a
	// missing constant is captured as lengthA + ratio * lengthB, so the joint
	// starts satisfied. A non-positive ratio is degenerate and releases the slot.
	public void ApplyCreatePulleyJoint(JointId id, PulleyJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB;
		if (!bodies.TryGetIndex(def.bodyB, out bodyIndexB) || bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float ratio = def.ratio;
		if (!(ratio > 0.0f))
		{
			freeMetas.Add(index);
			return;
		}

		Vector2D worldA = bodies.positions[bodyIndexA] + def.localAnchorA.Rotate(bodies.rotations[bodyIndexA]);
		Vector2D worldB = bodies.positions[bodyIndexB] + def.localAnchorB.Rotate(bodies.rotations[bodyIndexB]);
		float lengthA = def.lengthA > 0.0f ? def.lengthA : (worldA - def.groundAnchorA).Length;
		float lengthB = def.lengthB > 0.0f ? def.lengthB : (worldB - def.groundAnchorB).Length;
		float constant = def.constant >= 0.0f ? def.constant : lengthA + ratio * lengthB;

		int poolIndex = AllocatePulleySlot();
		PulleyJoint joint = default;
		joint.groundAnchorA = def.groundAnchorA;
		joint.groundAnchorB = def.groundAnchorB;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.lengthA = lengthA;
		joint.lengthB = lengthB;
		joint.ratio = ratio;
		joint.constant = constant;
		pulleyJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Pulley;
		meta.bodyA = def.bodyA;
		meta.bodyB = def.bodyB;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		AttachToChain(index, bodyIndexB);
	}

	public JointId CreateGearJoint(GearJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateGearJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Gear joint. The two references must be live
	// Revolute or Prismatic joints on two different moving bodies. The constant is
	// captured from the current coordinates, so the gear starts exactly satisfied.
	// The gear's meta bodies are the two geared (moving) bodies, which keeps wake
	// propagation, sleep islands and collideConnected working unchanged.
	public void ApplyCreateGearJoint(JointId id, GearJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		if (def.jointA == def.jointB)
		{
			freeMetas.Add(index);
			return;
		}

		if (!IsGearReference(def.jointA) || !IsGearReference(def.jointB))
		{
			freeMetas.Add(index);
			return;
		}

		int movingIndexA;
		if (!TryGetGearedBody(def.jointA, out movingIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int movingIndexB;
		if (!TryGetGearedBody(def.jointB, out movingIndexB) || movingIndexA == movingIndexB)
		{
			freeMetas.Add(index);
			return;
		}

		float coordinateA;
		if (!TryGetGearCoordinate(def.jointA, out coordinateA))
		{
			freeMetas.Add(index);
			return;
		}

		float coordinateB;
		if (!TryGetGearCoordinate(def.jointB, out coordinateB))
		{
			freeMetas.Add(index);
			return;
		}

		if (!(def.ratio == def.ratio))
		{
			// NaN ratio: reject the authoring data instead of poisoning the solve.
			freeMetas.Add(index);
			return;
		}

		int poolIndex = AllocateGearSlot();
		GearJoint joint = default;
		joint.jointA = def.jointA;
		joint.jointB = def.jointB;
		joint.ratio = def.ratio;
		joint.constant = coordinateA + joint.ratio * coordinateB;
		gearJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Gear;
		meta.bodyA = bodies.GetId(movingIndexA);
		meta.bodyB = bodies.GetId(movingIndexB);
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, movingIndexA);
		AttachToChain(index, movingIndexB);
	}

	public JointId CreateGrooveJoint(GrooveJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateGrooveJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Groove joint. Body A must be live, body B (when
	// present) must be a different live body, and the groove segment must have a
	// non-zero length so the axis is well defined. An invalid body B stores the
	// moving anchor as worldAnchorB.
	public void ApplyCreateGrooveJoint(JointId id, GrooveJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		Vector2D groove = def.localGrooveB - def.localAnchorA;
		if (groove.LengthSquared <= MinGrooveLengthSquared)
		{
			freeMetas.Add(index);
			return;
		}

		int poolIndex = AllocateGrooveSlot();
		GrooveJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localGrooveB = def.localGrooveB;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = hasBodyB ? .Zero : def.worldAnchorB;
		grooveJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Groove;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateRatchetJoint(RatchetJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateRatchetJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Ratchet joint. The reference angle is captured
	// from the body rotations unless supplied explicitly, and the initial tooth
	// is the greatest tooth at or below the current relative angle. A non-positive
	// pitch is degenerate (no teeth) and releases the slot.
	public void ApplyCreateRatchetJoint(JointId id, RatchetJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		float pitch = def.pitch;
		if (!(pitch > 0.0f))
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		float phase = def.phase;
		float theta = hasBodyB
			? bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA] - referenceAngle
			: bodies.rotations[bodyIndexA] - referenceAngle;
		float toothAngle = phase + pitch * PhysicsMath.Floor((theta - phase) / pitch);

		int poolIndex = AllocateRatchetSlot();
		RatchetJoint joint = default;
		joint.referenceAngle = referenceAngle;
		joint.pitch = pitch;
		joint.phase = phase;
		joint.toothAngle = toothAngle;
		ratchetJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Ratchet;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	public JointId CreateGenericJoint(GenericJointDef def)
	{
		JointId id = ReserveSlot();
		ApplyCreateGenericJoint(id, def);
		return id;
	}

	// Fills a reserved slot with a Generic joint. Body A must be live and body B
	// (when present) a different live body. Each axis mode must be a known
	// JointDofMode; a limited axis with lower > upper has its bounds swapped so
	// authoring order never silently disables the limit.
	public void ApplyCreateGenericJoint(JointId id, GenericJointDef def)
	{
		int index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= metas.Count)
			return;
		if (metas[index].generation != id.generation)
			return;
		if (metas[index].active || metas[index].type != .None)
			return;
		if (!HasValidNumbers(def))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexA;
		if (!bodies.TryGetIndex(def.bodyA, out bodyIndexA))
		{
			freeMetas.Add(index);
			return;
		}

		int bodyIndexB = -1;
		bool hasBodyB = bodies.TryGetIndex(def.bodyB, out bodyIndexB);
		if (hasBodyB && bodyIndexB == bodyIndexA)
		{
			freeMetas.Add(index);
			return;
		}

		if (!IsValidGenericAxis(def.linearX) || !IsValidGenericAxis(def.linearY) || !IsValidGenericAxis(def.angular))
		{
			freeMetas.Add(index);
			return;
		}

		float referenceAngle;
		if (def.captureReferenceAngle)
		{
			if (hasBodyB)
				referenceAngle = bodies.rotations[bodyIndexB] - bodies.rotations[bodyIndexA];
			else
				referenceAngle = bodies.rotations[bodyIndexA];
		}
		else
			referenceAngle = def.referenceAngle;

		int poolIndex = AllocateGenericSlot();
		GenericJoint joint = default;
		joint.localAnchorA = def.localAnchorA;
		joint.localAnchorB = def.localAnchorB;
		joint.worldAnchorB = hasBodyB ? .Zero : def.worldAnchorB;
		joint.referenceAngle = referenceAngle;
		joint.linearX = NormalizeGenericAxis(def.linearX);
		joint.linearY = NormalizeGenericAxis(def.linearY);
		joint.angular = NormalizeGenericAxis(def.angular);
		genericJoints[poolIndex] = joint;

		JointFlags flags = .Enabled;
		if (def.collideConnected)
			flags = flags | .CollideConnected;
		if (joint.linearX.mode == .Spring || joint.linearY.mode == .Spring || joint.angular.mode == .Spring)
			flags = flags | .UseSpring;
		if (def.breakable)
			flags = flags | .Breakable;
		if (!hasBodyB)
			flags = flags | .IsWorldAnchor;
		if (!def.enabled)
			flags = (JointFlags)((uint16)flags & ~(uint16)JointFlags.Enabled);

		JointMeta meta = default;
		meta.type = .Generic;
		meta.bodyA = def.bodyA;
		meta.bodyB = hasBodyB ? def.bodyB : BodyId.Invalid;
		meta.poolIndex = poolIndex;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.generation = id.generation;
		meta.active = true;
		meta.flags = flags;
		meta.breakForce = def.breakable ? def.breakForce : float.MaxValue;
		meta.breakTorque = def.breakable ? def.breakTorque : float.MaxValue;
		metas[index] = meta;

		AttachToChain(index, bodyIndexA);
		if (hasBodyB)
			AttachToChain(index, bodyIndexB);
	}

	private static bool IsValidGenericAxis(GenericAxis axis)
	{
		return (uint8)axis.mode <= (uint8)JointDofMode.Motor;
	}

	// Clamps spring tuning to non-negative values and orders limited bounds.
	private static GenericAxis NormalizeGenericAxis(GenericAxis axis)
	{
		GenericAxis result = axis;
		if (result.mode == .Spring)
		{
			result.stiffness = result.stiffness > 0.0f ? result.stiffness : 0.0f;
			result.damping = result.damping > 0.0f ? result.damping : 0.0f;
		}
		else if (result.mode == .Limited && result.lower > result.upper)
		{
			float swap = result.lower;
			result.lower = result.upper;
			result.upper = swap;
		}
		else if (result.mode == .Motor)
			result.maxMotorForce = result.maxMotorForce > 0.0f ? result.maxMotorForce : 0.0f;
		return result;
	}

	// A gear may only reference a revolute or prismatic joint; a gear-of-gear
	// reference would make dependent destruction recursive and is rejected.
	private bool IsGearReference(JointId id)
	{
		int jointIndex;
		if (!TryGetMeta(id, out jointIndex))
			return false;
		JointType type = metas[jointIndex].type;
		return type == .Revolute || type == .Prismatic;
	}

	// The geared body of a referenced joint: body B when it exists, otherwise
	// body A (the world-anchored side).
	private bool TryGetGearedBody(JointId id, out int bodyIndex)
	{
		bodyIndex = -1;
		int jointIndex;
		if (!TryGetMeta(id, out jointIndex))
			return false;

		JointMeta meta = metas[jointIndex];
		if (meta.bodyB.IsValid && bodies.TryGetIndex(meta.bodyB, out bodyIndex))
			return true;
		return bodies.TryGetIndex(meta.bodyA, out bodyIndex);
	}

	// Current coordinate of a referenced joint, measured exactly like the solver
	// measures it: the relative angle for a revolute joint and the translation
	// along the slider axis for a prismatic joint.
	private bool TryGetGearCoordinate(JointId id, out float coordinate)
	{
		coordinate = 0.0f;
		int jointIndex;
		if (!TryGetMeta(id, out jointIndex))
			return false;

		JointMeta meta = metas[jointIndex];
		int indexA;
		if (!bodies.TryGetIndex(meta.bodyA, out indexA))
			return false;

		if (meta.type == .Revolute)
		{
			if (meta.poolIndex < 0 || meta.poolIndex >= revoluteJoints.Count)
				return false;

			RevoluteJoint joint = revoluteJoints[meta.poolIndex];
			int indexB;
			if (meta.bodyB.IsValid && bodies.TryGetIndex(meta.bodyB, out indexB))
				coordinate = bodies.rotations[indexB] - bodies.rotations[indexA] - joint.referenceAngle;
			else
				coordinate = bodies.rotations[indexA] - joint.referenceAngle;
			return true;
		}

		if (meta.type == .Prismatic)
		{
			if (meta.poolIndex < 0 || meta.poolIndex >= prismaticJoints.Count)
				return false;

			PrismaticJoint joint = prismaticJoints[meta.poolIndex];
			Vector2D positionA = bodies.positions[indexA];
			float rotationA = bodies.rotations[indexA];
			Vector2D worldA = positionA + joint.localAnchorA.Rotate(rotationA);

			Vector2D worldB;
			int indexB;
			if (meta.bodyB.IsValid && bodies.TryGetIndex(meta.bodyB, out indexB))
				worldB = bodies.positions[indexB] + joint.localAnchorB.Rotate(bodies.rotations[indexB]);
			else
				worldB = joint.worldAnchorB;

			Vector2D axis = joint.localAxisA.Rotate(rotationA);
			coordinate = Vector2D.Dot(axis, worldB - worldA);
			return true;
		}

		return false;
	}

	public bool Destroy(JointId id)
	{
		if (!DestroyInternal(id))
			return false;

		// A gear that named this joint can never be satisfied again, so it is
		// destroyed with it. The scan runs in ascending slot order, which makes the
		// dependent destruction order deterministic for lockstep peers and replay.
		dependentGears.Clear();
		for (int i = 0; i < metas.Count; i++)
		{
			if (!metas[i].active || metas[i].type != .Gear)
				continue;
			if (metas[i].poolIndex < 0 || metas[i].poolIndex >= gearJoints.Count)
				continue;

			ref GearJoint gear = ref gearJoints[metas[i].poolIndex];
			if (gear.jointA == id || gear.jointB == id)
				dependentGears.Add(.((uint32)i, metas[i].generation));
		}

		for (int i = 0; i < dependentGears.Count; i++)
			DestroyInternal(dependentGears[i]);

		return true;
	}

	private bool DestroyInternal(JointId id)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		int bodyIndexA = (int)meta.bodyA.index;
		DetachFromChain(index, bodyIndexA);
		if (meta.bodyB.IsValid)
			DetachFromChain(index, (int)meta.bodyB.index);

		if (meta.poolIndex >= 0)
		{
			switch (meta.type)
			{
			case .Distance:
				freeDistanceJoints.Add(meta.poolIndex);
			case .Revolute:
				freeRevoluteJoints.Add(meta.poolIndex);
			case .Prismatic:
				freePrismaticJoints.Add(meta.poolIndex);
			case .Wheel:
				freeWheelJoints.Add(meta.poolIndex);
			case .Mouse:
				freeMouseJoints.Add(meta.poolIndex);
			case .DampedRotarySpring:
				freeAuxJoints.Add(meta.poolIndex);
			case .RotaryLimit:
				freeAuxJoints.Add(meta.poolIndex);
			case .SimpleMotor:
				freeAuxJoints.Add(meta.poolIndex);
			case .Weld:
				freeWeldJoints.Add(meta.poolIndex);
			case .Friction:
				freeFrictionJoints.Add(meta.poolIndex);
			case .Motor:
				freeMotorJoints.Add(meta.poolIndex);
			case .Pulley:
				freePulleyJoints.Add(meta.poolIndex);
			case .Gear:
				freeGearJoints.Add(meta.poolIndex);
			case .Groove:
				freeGrooveJoints.Add(meta.poolIndex);
			case .Ratchet:
				freeRatchetJoints.Add(meta.poolIndex);
			case .Generic:
				freeGenericJoints.Add(meta.poolIndex);
			default:
				break;
			}
			meta.poolIndex = -1;
		}

		meta.type = .None;
		meta.active = false;
		meta.bodyA = BodyId.Invalid;
		meta.bodyB = BodyId.Invalid;
		meta.nextJointIndexA = -1;
		meta.nextJointIndexB = -1;
		meta.flags = .None;
		meta.reactionForce = 0.0f;
		meta.reactionTorque = 0.0f;
		metas[index] = meta;
		freeMetas.Add(index);
		return true;
	}

	// Removes every joint attached to the body. Called by the world before the
	// body slot is freed so a reused slot never inherits stale joint edges.
	public void DestroyJointsOfBody(BodyId body)
	{
		destroyScratch.Clear();
		for (int i = 0; i < metas.Count; i++)
		{
			if (!metas[i].active)
				continue;
			if (metas[i].bodyA == body || (metas[i].bodyB.IsValid && metas[i].bodyB == body))
				destroyScratch.Add(i);
		}

		for (int i = 0; i < destroyScratch.Count; i++)
		{
			int index = destroyScratch[i];
			Destroy(.((uint32)index, metas[index].generation));
		}
	}

	// Reserved by ReserveSlot but not yet filled by its create command.
	public bool IsPending(JointId id)
	{
		int index = (int)id.index;
		return id.IsValid && index >= 0 && index < metas.Count && metas[index].generation == id.generation
			&& !metas[index].active && !freeMetas.Contains(index);
	}

	// Replaces limit and motor of a hinge or slider. The caller has validated both.
	public void Configure(JointId id, JointControls controls)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return;

		JointMeta meta = metas[index];
		meta.flags &= ~(.EnableLimit | .EnableMotor);
		meta.flags |= .ForceBased;
		if (controls.limitEnabled)
			meta.flags |= .EnableLimit;
		if (controls.motorEnabled)
			meta.flags |= .EnableMotor;

		if (meta.type == .Revolute)
		{
			var joint = ref revoluteJoints[meta.poolIndex];
			joint.lowerAngle = controls.minimum;
			joint.upperAngle = controls.maximum;
			joint.motorTarget = controls.targetPosition;
			joint.motorSpeed = controls.targetVelocity;
			joint.motorStiffness = controls.stiffness;
			joint.motorDamping = controls.damping;
			joint.maxMotorTorque = controls.maxForce;
			joint.pointImpulse = .Zero;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		}
		else if (meta.type == .Prismatic)
		{
			var joint = ref prismaticJoints[meta.poolIndex];
			joint.lowerTranslation = controls.minimum;
			joint.upperTranslation = controls.maximum;
			joint.motorTarget = controls.targetPosition;
			joint.motorSpeed = controls.targetVelocity;
			joint.motorStiffness = controls.stiffness;
			joint.motorDamping = controls.damping;
			joint.maxMotorForce = controls.maxForce;
			joint.perpImpulse = 0.0f;
			joint.angularImpulse = 0.0f;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		}
		else
			return;

		metas[index] = meta;
	}

	// Drops the cached warm-start impulses of a joint slot, whatever its type.
	public void ClearImpulses(int index)
	{
		JointMeta meta = metas[index];
		int pool = meta.poolIndex;
		switch (meta.type)
		{
		case .Distance:
			distanceJoints[pool].impulse = 0.0f;
		case .Revolute:
			var joint = ref revoluteJoints[pool];
			joint.pointImpulse = .Zero;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		case .Prismatic:
			var joint = ref prismaticJoints[pool];
			joint.perpImpulse = 0.0f;
			joint.angularImpulse = 0.0f;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		case .Wheel:
			var joint = ref wheelJoints[pool];
			joint.perpImpulse = 0.0f;
			joint.springImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		case .Mouse:
			mouseJoints[pool].pointImpulse = .Zero;
		case .DampedRotarySpring, .RotaryLimit, .SimpleMotor:
			var joint = ref auxJoints[pool];
			joint.springImpulse = 0.0f;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;
			joint.motorImpulse = 0.0f;
		case .Weld:
			var joint = ref weldJoints[pool];
			joint.pointImpulse = .Zero;
			joint.angularImpulse = 0.0f;
		case .Friction:
			var joint = ref frictionJoints[pool];
			joint.linearImpulse = .Zero;
			joint.angularImpulse = 0.0f;
		case .Motor:
			var joint = ref motorJoints[pool];
			joint.linearImpulse = .Zero;
			joint.angularImpulse = 0.0f;
		case .Pulley:
			pulleyJoints[pool].impulse = 0.0f;
		case .Gear:
			gearJoints[pool].impulse = 0.0f;
		case .Groove:
			var joint = ref grooveJoints[pool];
			joint.perpImpulse = 0.0f;
			joint.axialImpulse = 0.0f;
		case .Ratchet:
			ratchetJoints[pool].impulse = 0.0f;
		case .Generic:
			var joint = ref genericJoints[pool];
			joint.linearImpulse = .Zero;
			joint.angularImpulse = 0.0f;
		case .None:
		}
	}

	public bool IsDynamic(BodyId body)
	{
		int index;
		return bodies.TryGetIndex(body, out index) && bodies.motions[index] == .Dynamic;
	}

	public bool SetEnabled(JointId id, bool enabled)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		if (enabled)
			metas[index].flags = metas[index].flags | .Enabled;
		else
		{
			// Warm-start policy: disabling forgets impulses and reaction, so a
			// re-enabled joint always starts cold. Repeating a state changes nothing.
			if (metas[index].flags.HasFlag(.Enabled))
			{
				ClearImpulses(index);
				metas[index].reactionForce = 0.0f;
				metas[index].reactionTorque = 0.0f;
			}
			metas[index].flags = (JointFlags)((uint16)metas[index].flags & ~(uint16)JointFlags.Enabled);
		}
		return true;
	}

	public bool SetBreakThresholds(JointId id, float force, float torque)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		metas[index].breakForce = force;
		metas[index].breakTorque = torque;
		if (force < float.MaxValue || torque < float.MaxValue)
			metas[index].flags = metas[index].flags | .Breakable;
		return true;
	}

	// Queued motor setter: updates the flag and, for revolute and simple-motor
	// joints, the target speed and torque cap. Disabling also clears the
	// accumulated motor impulse so re-enabling never warm-starts from stale
	// torque.
	public bool SetMotor(JointId id, bool enabled, float speed, float maxMagnitude)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		// Only motor-capable types consume the flag; a Distance joint must not
		// become pinned awake by an unrelated command.
		if (meta.poolIndex < 0)
			return false;

		if (meta.type == .Revolute || meta.type == .Prismatic)
			meta.flags &= ~.ForceBased; // This setter is the rigid velocity motor.

		if (meta.type == .Revolute && meta.poolIndex < revoluteJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableMotor;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableMotor);

			var joint = ref revoluteJoints[meta.poolIndex];
			joint.motorSpeed = speed;
			joint.maxMotorTorque = maxMagnitude > 0.0f ? maxMagnitude : 0.0f;
			if (!enabled)
				joint.motorImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		if (meta.type == .SimpleMotor && meta.poolIndex < auxJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableMotor;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableMotor);

			var joint = ref auxJoints[meta.poolIndex];
			joint.motorSpeed = speed;
			joint.maxMotorTorque = maxMagnitude > 0.0f ? maxMagnitude : 0.0f;
			if (!enabled)
				joint.motorImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		if (meta.type == .Prismatic && meta.poolIndex < prismaticJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableMotor;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableMotor);

			var joint = ref prismaticJoints[meta.poolIndex];
			joint.motorSpeed = speed;
			joint.maxMotorForce = maxMagnitude > 0.0f ? maxMagnitude : 0.0f;
			if (!enabled)
				joint.motorImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		if (meta.type == .Wheel && meta.poolIndex < wheelJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableMotor;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableMotor);

			var joint = ref wheelJoints[meta.poolIndex];
			joint.motorSpeed = speed;
			joint.maxMotorTorque = maxMagnitude > 0.0f ? maxMagnitude : 0.0f;
			if (!enabled)
				joint.motorImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		return false;
	}

	// Queued limit setter. Revolute and rotary-limit joints treat the bounds as
	// angles; a prismatic joint treats them as translations along its axis. The
	// bodies are still woken by the command application.
	public bool SetLimits(JointId id, bool enabled, float lower, float upper)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.poolIndex < 0)
			return false;

		float newLower = lower;
		float newUpper = upper;
		if (newUpper < newLower)
		{
			float swap = newLower;
			newLower = newUpper;
			newUpper = swap;
		}

		if (meta.type == .Revolute && meta.poolIndex < revoluteJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableLimit;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableLimit);

			var joint = ref revoluteJoints[meta.poolIndex];
			joint.lowerAngle = newLower;
			joint.upperAngle = newUpper;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		if (meta.type == .RotaryLimit && meta.poolIndex < auxJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableLimit;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableLimit);

			var joint = ref auxJoints[meta.poolIndex];
			joint.lowerAngle = newLower;
			joint.upperAngle = newUpper;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		if (meta.type == .Prismatic && meta.poolIndex < prismaticJoints.Count)
		{
			if (enabled)
				meta.flags = meta.flags | .EnableLimit;
			else
				meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableLimit);

			var joint = ref prismaticJoints[meta.poolIndex];
			joint.lowerTranslation = newLower;
			joint.upperTranslation = newUpper;
			joint.lowerImpulse = 0.0f;
			joint.upperImpulse = 0.0f;

			metas[index] = meta;
			return true;
		}

		return false;
	}

	// Queued suspension setter for wheel joints. A frequency of zero makes the
	// suspension rigid (the axial row becomes an equality), so the cached spring
	// impulse is reset whenever the tune changes.
	public bool SetSuspension(JointId id, float frequency, float dampingRatio)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Wheel || meta.poolIndex < 0 || meta.poolIndex >= wheelJoints.Count)
			return false;

		var joint = ref wheelJoints[meta.poolIndex];
		joint.frequency = frequency > 0.0f ? frequency : 0.0f;
		joint.dampingRatio = dampingRatio;
		joint.springImpulse = 0.0f;

		if (joint.frequency > 0.0f)
			meta.flags = meta.flags | .UseSpring;
		else
			meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.UseSpring);

		metas[index] = meta;
		return true;
	}

	// Queued soft-weld tune. stiffness 0 makes the weld rigid again; the cached
	// impulses are reset so a tune change never warm-starts from stale values.
	public bool SetWeldSoftness(JointId id, float stiffness, float damping)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Weld || meta.poolIndex < 0 || meta.poolIndex >= weldJoints.Count)
			return false;

		var joint = ref weldJoints[meta.poolIndex];
		joint.stiffness = stiffness > 0.0f ? stiffness : 0.0f;
		joint.damping = joint.stiffness > 0.0f && damping > 0.0f ? damping : 0.0f;
		joint.pointImpulse = .Zero;
		joint.angularImpulse = 0.0f;

		if (joint.stiffness > 0.0f)
			meta.flags = meta.flags | .UseSpring;
		else
			meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.UseSpring);

		metas[index] = meta;
		return true;
	}

	// Queued friction caps. The cached impulses are clamped to the new bounds on
	// the next assembly anyway; resetting them keeps the change immediate.
	public bool SetFrictionLimits(JointId id, float maxForce, float maxTorque)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Friction || meta.poolIndex < 0 || meta.poolIndex >= frictionJoints.Count)
			return false;

		var joint = ref frictionJoints[meta.poolIndex];
		joint.maxForce = maxForce > 0.0f ? maxForce : 0.0f;
		joint.maxTorque = maxTorque > 0.0f ? maxTorque : 0.0f;
		joint.linearImpulse = .Zero;
		joint.angularImpulse = 0.0f;
		return true;
	}

	// Queued motor pose target. linearOffset is in body A's local frame and
	// correctionFactor is clamped to [0, 1]; the cached impulses are reset so the
	// motor follows the new pose without a stale kick.
	public bool SetMotorJointTarget(JointId id, Vector2D linearOffset, float angularOffset, float correctionFactor)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Motor || meta.poolIndex < 0 || meta.poolIndex >= motorJoints.Count)
			return false;

		var joint = ref motorJoints[meta.poolIndex];
		joint.linearOffset = linearOffset;
		joint.angularOffset = angularOffset;
		joint.correctionFactor = Math.Clamp(correctionFactor, 0.0f, 1.0f);
		joint.linearImpulse = .Zero;
		joint.angularImpulse = 0.0f;
		return true;
	}

	// Queued motor force/torque caps. A motor with both caps at zero keeps its
	// rows inactive and no longer pins its island awake.
	public bool SetMotorJointLimits(JointId id, float maxForce, float maxTorque)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Motor || meta.poolIndex < 0 || meta.poolIndex >= motorJoints.Count)
			return false;

		var joint = ref motorJoints[meta.poolIndex];
		joint.maxForce = maxForce > 0.0f ? maxForce : 0.0f;
		joint.maxTorque = maxTorque > 0.0f ? maxTorque : 0.0f;
		joint.linearImpulse = .Zero;
		joint.angularImpulse = 0.0f;

		if (joint.maxForce > 0.0f || joint.maxTorque > 0.0f)
			meta.flags = meta.flags | .EnableMotor;
		else
			meta.flags = (JointFlags)((uint16)meta.flags & ~(uint16)JointFlags.EnableMotor);

		metas[index] = meta;
		return true;
	}

	// Queued mouse-target setter. Moving the target also resets the accumulated
	// soft impulse so the drag follows the new point without a stale kick.
	public bool SetTarget(JointId id, Vector2D target)
	{
		int index;
		if (!TryGetMeta(id, out index))
			return false;

		JointMeta meta = metas[index];
		if (meta.type != .Mouse || meta.poolIndex < 0 || meta.poolIndex >= mouseJoints.Count)
			return false;

		var joint = ref mouseJoints[meta.poolIndex];
		joint.target = target;
		joint.pointImpulse = .Zero;
		return true;
	}

	public bool TryGetRevoluteJoint(JointId id, out RevoluteJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Revolute || metas[index].poolIndex < 0)
		{
			joint = default;
			return false;
		}

		joint = revoluteJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetPrismaticJoint(JointId id, out PrismaticJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Prismatic
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= prismaticJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = prismaticJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetWheelJoint(JointId id, out WheelJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Wheel
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= wheelJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = wheelJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetMouseJoint(JointId id, out MouseJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Mouse || metas[index].poolIndex < 0)
		{
			joint = default;
			return false;
		}

		joint = mouseJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetAuxJoint(JointId id, out AuxJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index))
		{
			joint = default;
			return false;
		}

		JointMeta meta = metas[index];
		if ((meta.type != .DampedRotarySpring && meta.type != .RotaryLimit && meta.type != .SimpleMotor)
			|| meta.poolIndex < 0 || meta.poolIndex >= auxJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = auxJoints[meta.poolIndex];
		return true;
	}

	public bool TryGetWeldJoint(JointId id, out WeldJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Weld
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= weldJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = weldJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetFrictionJoint(JointId id, out FrictionJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Friction
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= frictionJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = frictionJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetMotorJoint(JointId id, out MotorJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Motor
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= motorJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = motorJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetDistanceJoint(JointId id, out DistanceJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Distance || metas[index].poolIndex < 0)
		{
			joint = default;
			return false;
		}

		joint = distanceJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetPulleyJoint(JointId id, out PulleyJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Pulley
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= pulleyJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = pulleyJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetGearJoint(JointId id, out GearJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Gear
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= gearJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = gearJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetGrooveJoint(JointId id, out GrooveJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Groove
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= grooveJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = grooveJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetRatchetJoint(JointId id, out RatchetJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Ratchet
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= ratchetJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = ratchetJoints[metas[index].poolIndex];
		return true;
	}

	public bool TryGetGenericJoint(JointId id, out GenericJoint joint)
	{
		int index;
		if (!TryGetMeta(id, out index) || metas[index].type != .Generic
			|| metas[index].poolIndex < 0 || metas[index].poolIndex >= genericJoints.Count)
		{
			joint = default;
			return false;
		}

		joint = genericJoints[metas[index].poolIndex];
		return true;
	}

	// collideConnected broadphase rejection. Walks one body's intrusive list in
	// ascending JointId order and drops the pair as soon as an enabled joint
	// without CollideConnected connects the two bodies.
	public bool SuppressesContact(int indexA, int indexB)
	{
		if (indexA < 0 || indexA >= bodies.firstJointIndices.Count)
			return false;

		int jointIndex = bodies.firstJointIndices[indexA];
		while (jointIndex >= 0 && jointIndex < metas.Count)
		{
			JointMeta meta = metas[jointIndex];
			int next = NextLink(jointIndex, indexA);
			if (meta.active && meta.flags.HasFlag(.Enabled) && !meta.flags.HasFlag(.CollideConnected))
			{
				int other = -1;
				if ((int)meta.bodyA.index == indexA)
				{
					if (meta.bodyB.IsValid)
						other = (int)meta.bodyB.index;
				}
				else if (meta.bodyB.IsValid && (int)meta.bodyB.index == indexA)
					other = (int)meta.bodyA.index;

				if (other == indexB)
					return true;
			}

			jointIndex = next;
		}
		return false;
	}

	// Body-list traversal for PhysicsWorld (wake propagation / sleep islands).
	public int FirstJoint(int bodyIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= bodies.firstJointIndices.Count)
			return -1;
		return bodies.firstJointIndices[bodyIndex];
	}

	public int NextJoint(int jointIndex, int bodyIndex)
	{
		if (jointIndex < 0 || jointIndex >= metas.Count)
			return -1;
		return NextLink(jointIndex, bodyIndex);
	}

	public int GetBufferCapacity()
	{
		return metas.Capacity + distanceJoints.Capacity + revoluteJoints.Capacity
			+ prismaticJoints.Capacity + wheelJoints.Capacity
			+ mouseJoints.Capacity + auxJoints.Capacity
			+ weldJoints.Capacity + frictionJoints.Capacity + motorJoints.Capacity
			+ pulleyJoints.Capacity + gearJoints.Capacity
			+ grooveJoints.Capacity + ratchetJoints.Capacity + genericJoints.Capacity
			+ freeMetas.Capacity
			+ freeDistanceJoints.Capacity + freeRevoluteJoints.Capacity
			+ freePrismaticJoints.Capacity + freeWheelJoints.Capacity
			+ freeMouseJoints.Capacity + freeAuxJoints.Capacity
			+ freeWeldJoints.Capacity + freeFrictionJoints.Capacity + freeMotorJoints.Capacity
			+ freePulleyJoints.Capacity + freeGearJoints.Capacity
			+ freeGrooveJoints.Capacity + freeRatchetJoints.Capacity + freeGenericJoints.Capacity
			+ destroyScratch.Capacity + dependentGears.Capacity;
	}

	private int AllocateDistanceSlot()
	{
		int poolIndex;
		if (freeDistanceJoints.Count > 0)
			poolIndex = freeDistanceJoints.PopBack();
		else
		{
			poolIndex = distanceJoints.Count;
			DistanceJoint fresh = default;
			distanceJoints.Add(fresh);
		}

		DistanceJoint joint = default;
		distanceJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateRevoluteSlot()
	{
		int poolIndex;
		if (freeRevoluteJoints.Count > 0)
			poolIndex = freeRevoluteJoints.PopBack();
		else
		{
			poolIndex = revoluteJoints.Count;
			RevoluteJoint fresh = default;
			revoluteJoints.Add(fresh);
		}

		RevoluteJoint joint = default;
		revoluteJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocatePrismaticSlot()
	{
		int poolIndex;
		if (freePrismaticJoints.Count > 0)
			poolIndex = freePrismaticJoints.PopBack();
		else
		{
			poolIndex = prismaticJoints.Count;
			PrismaticJoint fresh = default;
			prismaticJoints.Add(fresh);
		}

		PrismaticJoint joint = default;
		prismaticJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateWheelSlot()
	{
		int poolIndex;
		if (freeWheelJoints.Count > 0)
			poolIndex = freeWheelJoints.PopBack();
		else
		{
			poolIndex = wheelJoints.Count;
			WheelJoint fresh = default;
			wheelJoints.Add(fresh);
		}

		WheelJoint joint = default;
		wheelJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateMouseSlot()
	{
		int poolIndex;
		if (freeMouseJoints.Count > 0)
			poolIndex = freeMouseJoints.PopBack();
		else
		{
			poolIndex = mouseJoints.Count;
			MouseJoint fresh = default;
			mouseJoints.Add(fresh);
		}

		MouseJoint joint = default;
		mouseJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateAuxSlot()
	{
		int poolIndex;
		if (freeAuxJoints.Count > 0)
			poolIndex = freeAuxJoints.PopBack();
		else
		{
			poolIndex = auxJoints.Count;
			AuxJoint fresh = default;
			auxJoints.Add(fresh);
		}

		AuxJoint joint = default;
		auxJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateWeldSlot()
	{
		int poolIndex;
		if (freeWeldJoints.Count > 0)
			poolIndex = freeWeldJoints.PopBack();
		else
		{
			poolIndex = weldJoints.Count;
			WeldJoint fresh = default;
			weldJoints.Add(fresh);
		}

		WeldJoint joint = default;
		weldJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateFrictionSlot()
	{
		int poolIndex;
		if (freeFrictionJoints.Count > 0)
			poolIndex = freeFrictionJoints.PopBack();
		else
		{
			poolIndex = frictionJoints.Count;
			FrictionJoint fresh = default;
			frictionJoints.Add(fresh);
		}

		FrictionJoint joint = default;
		frictionJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateMotorSlot()
	{
		int poolIndex;
		if (freeMotorJoints.Count > 0)
			poolIndex = freeMotorJoints.PopBack();
		else
		{
			poolIndex = motorJoints.Count;
			MotorJoint fresh = default;
			motorJoints.Add(fresh);
		}

		MotorJoint joint = default;
		motorJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocatePulleySlot()
	{
		int poolIndex;
		if (freePulleyJoints.Count > 0)
			poolIndex = freePulleyJoints.PopBack();
		else
		{
			poolIndex = pulleyJoints.Count;
			PulleyJoint fresh = default;
			pulleyJoints.Add(fresh);
		}

		PulleyJoint joint = default;
		pulleyJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateGearSlot()
	{
		int poolIndex;
		if (freeGearJoints.Count > 0)
			poolIndex = freeGearJoints.PopBack();
		else
		{
			poolIndex = gearJoints.Count;
			GearJoint fresh = default;
			gearJoints.Add(fresh);
		}

		GearJoint joint = default;
		gearJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateGrooveSlot()
	{
		int poolIndex;
		if (freeGrooveJoints.Count > 0)
			poolIndex = freeGrooveJoints.PopBack();
		else
		{
			poolIndex = grooveJoints.Count;
			GrooveJoint fresh = default;
			grooveJoints.Add(fresh);
		}

		GrooveJoint joint = default;
		grooveJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateRatchetSlot()
	{
		int poolIndex;
		if (freeRatchetJoints.Count > 0)
			poolIndex = freeRatchetJoints.PopBack();
		else
		{
			poolIndex = ratchetJoints.Count;
			RatchetJoint fresh = default;
			ratchetJoints.Add(fresh);
		}

		RatchetJoint joint = default;
		ratchetJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int AllocateGenericSlot()
	{
		int poolIndex;
		if (freeGenericJoints.Count > 0)
			poolIndex = freeGenericJoints.PopBack();
		else
		{
			poolIndex = genericJoints.Count;
			GenericJoint fresh = default;
			genericJoints.Add(fresh);
		}

		GenericJoint joint = default;
		genericJoints[poolIndex] = joint;
		return poolIndex;
	}

	private int NextLink(int jointIndex, int bodyIndex)
	{
		JointMeta meta = metas[jointIndex];
		if ((int)meta.bodyA.index == bodyIndex)
			return meta.nextJointIndexA;
		return meta.nextJointIndexB;
	}

	private void SetNextLink(int jointIndex, int bodyIndex, int next)
	{
		if ((int)metas[jointIndex].bodyA.index == bodyIndex)
			metas[jointIndex].nextJointIndexA = next;
		else
			metas[jointIndex].nextJointIndexB = next;
	}

	// Sorted (ascending joint index) insertion keeps every body list in
	// deterministic JointId order regardless of free-list reuse.
	private void AttachToChain(int jointIndex, int bodyIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= bodies.firstJointIndices.Count)
			return;

		int head = bodies.firstJointIndices[bodyIndex];
		if (head < 0 || head > jointIndex)
		{
			SetNextLink(jointIndex, bodyIndex, head);
			bodies.firstJointIndices[bodyIndex] = jointIndex;
			return;
		}

		int previous = head;
		while (true)
		{
			int next = NextLink(previous, bodyIndex);
			if (next < 0 || next > jointIndex)
			{
				SetNextLink(previous, bodyIndex, jointIndex);
				SetNextLink(jointIndex, bodyIndex, next);
				return;
			}
			previous = next;
		}
	}

	private void DetachFromChain(int jointIndex, int bodyIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= bodies.firstJointIndices.Count)
			return;

		int head = bodies.firstJointIndices[bodyIndex];
		if (head < 0)
			return;

		if (head == jointIndex)
		{
			bodies.firstJointIndices[bodyIndex] = NextLink(jointIndex, bodyIndex);
			return;
		}

		int previous = head;
		while (previous >= 0)
		{
			int next = NextLink(previous, bodyIndex);
			if (next == jointIndex)
			{
				SetNextLink(previous, bodyIndex, NextLink(jointIndex, bodyIndex));
				return;
			}
			previous = next;
		}
	}
}
