using System;
using System.Collections;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D.Bodies;

// Kind of mutation carried by a PhysicsCommand. Shape topology creation is not
// queued: AddCircleShape/AddBoxShape must hand back a ShapeId to the caller, so
// the plan lets them reserve that handle synchronously. Everything that only
// changes simulation state, including body destruction and shape removal, goes
// through the queue.
public enum PhysicsCommandType : uint8
{
	None = 0,
	SetPosition,
	SetRotation,
	SetVelocity,
	SetAngularVelocity,
	SetMass,
	SetGravityScale,
	SetStatic,
	SetFreezeRotation,
	SetLinearDamping,
	SetAngularDamping,
	ApplyForce,
	ApplyTorque,
	ApplyForceAtPoint,
	ApplyImpulse,
	ApplyAngularImpulse,
	ClearForces,
	WakeBody,
	DestroyBody,
	RemoveShape,
	CreateJoint,
	DestroyJoint,
	SetJointEnabled,
	SetJointBreakThresholds,
	SetJointMotor,
	SetJointLimits,
	SetJointTarget,
	WakeJoint,
	CreateRevoluteJoint,
	CreateMouseJoint,
	CreateDampedRotarySpring,
	CreateRotaryLimit,
	CreateSimpleMotor,
	CreatePrismaticJoint,
	CreateWheelJoint,
	SetJointSuspension,
	CreateWeldJoint,
	CreateFrictionJoint,
	CreateMotorJoint,
	SetJointWeldSoftness,
	SetJointFrictionLimits,
	SetJointMotorTarget,
	SetJointMotorLimits,
	CreatePulleyJoint,
	CreateGearJoint,
	CreateGrooveJoint,
	CreateRatchetJoint,
	CreateGenericJoint,
	ConfigureJoint,
	SetMassFromDensity,
	SetShapeDensity,
	SetMotion,
	SetKinematicTarget,
	SetStepTarget,
	SetMassProperties,
	SetCentreOfMass,
	SetAdditionalMass,
	SetSpeedLimits,
	SetPositionLocks,
	SleepBody,
	SetAllowSleep,
	SetSleepThresholds,
	SetPose,
	SetJointAnchors,
	SetJointAxis,
	SetJointFrames,
	ApplyImpulseAtPoint,
	Fracture
}

// One tagged external mutation. (targetTick, sequenceId) is the deterministic
// sort key: targetTick is the first tick the command must be applied for, and
// sequenceId is assigned by the sender in lockstep/rollback code (or by the
// owning PhysicsWorld for local calls). Senders must keep the pair unique; that
// is what makes shuffled network arrival orders produce the same state.
[System.Reflect(.NonStaticFields)]
public struct PhysicsCommand
{
	public PhysicsCommandType type;
	public uint64 targetTick;
	public uint32 sequenceId;
	public BodyId body;
	public ShapeId shape;
	public JointId joint;
	public Vector2D vector;
	public Vector2D point;
	public float scalar;
	public float scalar2;
	public bool boolValue;

	// CreateJoint carries the pre-assigned id plus the full typed definition, so
	// a lockstep peer can reproduce the joint deterministically without relying
	// on local allocation order. Revolute/Mouse use their own typed defs so every
	// command stays a fixed-size value that can be queued and replayed. The three
	// angular-only types share the compact AuxJointDef payload.
	public DistanceJointDef jointDef;
	public RevoluteJointDef revoluteDef;
	public PrismaticJointDef prismaticDef;
	public WheelJointDef wheelDef;
	public MouseJointDef mouseDef;
	public AuxJointDef auxDef;
	public WeldJointDef weldDef;
	public FrictionJointDef frictionDef;
	public MotorJointDef motorDef;
	public PulleyJointDef pulleyDef;
	public GearJointDef gearDef;
	public GrooveJointDef grooveDef;
	public RatchetJointDef ratchetDef;
	public GenericJointDef genericDef;
	public JointControls jointControls;
	public uint32 fractureBodySlots;
	public uint32 fractureShapeSlots;

	// Magnitude and threshold use the same host-selected units. The directed
	// line is in the source body's frame.
	public static PhysicsCommand Fracture(BodyId body, Vector2D start, Vector2D end, float magnitude,
		float threshold, uint64 targetTick, uint32 sequenceId, uint32 bodySlots = uint32.MaxValue,
		uint32 shapeSlots = uint32.MaxValue)
	{
		return .() { type = .Fracture, body = body, vector = start, point = end, scalar = magnitude,
			scalar2 = threshold, targetTick = targetTick, sequenceId = sequenceId,
			fractureBodySlots = bodySlots, fractureShapeSlots = shapeSlots };
	}

	public static int CompareOrder(PhysicsCommand lhs, PhysicsCommand rhs)
	{
		if (lhs.targetTick < rhs.targetTick)
			return -1;
		if (lhs.targetTick > rhs.targetTick)
			return 1;
		if (lhs.sequenceId < rhs.sequenceId)
			return -1;
		if (lhs.sequenceId > rhs.sequenceId)
			return 1;
		return 0;
	}

	public static PhysicsCommand SetPosition(BodyId body, Vector2D position, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetPosition;
		command.body = body;
		command.vector = position;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetRotation(BodyId body, float rotation, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetRotation;
		command.body = body;
		command.scalar = rotation;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Teleport: vector = position, scalar = rotation.
	public static PhysicsCommand SetPose(BodyId body, Vector2D position, float rotation, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetPose;
		command.body = body;
		command.vector = position;
		command.scalar = rotation;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetVelocity(BodyId body, Vector2D velocity, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetVelocity;
		command.body = body;
		command.vector = velocity;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetAngularVelocity(BodyId body, float angularVelocity, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetAngularVelocity;
		command.body = body;
		command.scalar = angularVelocity;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetMass(BodyId body, float mass, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetMass;
		command.body = body;
		command.scalar = mass;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// vector = centre of mass, scalar = mass, scalar2 = inertia. A command with
	// boolValue false carries only the centre of mass (SetCentreOfMass).
	public static PhysicsCommand SetMassProperties(BodyId body, float mass, Vector2D centreOfMass, float inertia)
	{
		PhysicsCommand command = .();
		command.type = .SetMassProperties;
		command.body = body;
		command.scalar = mass;
		command.vector = centreOfMass;
		command.scalar2 = inertia;
		return command;
	}

	public static PhysicsCommand Simple(PhysicsCommandType type, BodyId body, float scalar, float scalar2 = 0.0f, Vector2D vector = .Zero)
	{
		PhysicsCommand command = .();
		command.type = type;
		command.body = body;
		command.scalar = scalar;
		command.scalar2 = scalar2;
		command.vector = vector;
		return command;
	}

	public static PhysicsCommand SetMassFromDensity(BodyId body, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetMassFromDensity;
		command.body = body;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetShapeDensity(ShapeId shape, float density, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetShapeDensity;
		command.shape = shape;
		command.scalar = density;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetGravityScale(BodyId body, float gravityScale, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetGravityScale;
		command.body = body;
		command.scalar = gravityScale;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetStatic(BodyId body, bool isStatic, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetStatic;
		command.body = body;
		command.boolValue = isStatic;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetMotion(BodyId body, BodyMotion motion, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetMotion;
		command.body = body;
		command.scalar = (float)(int)motion;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetKinematicTarget(BodyId body, Vector2D position, float rotation, uint64 targetTick = 0, uint32 sequenceId = 0, int32 ticks = 1)
	{
		PhysicsCommand command = .();
		command.type = .SetKinematicTarget;
		command.body = body;
		command.vector = position;
		command.scalar = rotation;
		command.scalar2 = Math.Clamp(ticks, 1, 1 << 20) - 1;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetStepTarget(BodyId body, Vector2D position, float rotation, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = SetKinematicTarget(body, position, rotation, targetTick, sequenceId);
		command.type = .SetStepTarget;
		return command;
	}

	public static PhysicsCommand SetFreezeRotation(BodyId body, bool freezeRotation, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetFreezeRotation;
		command.body = body;
		command.boolValue = freezeRotation;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetLinearDamping(BodyId body, float damping, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetLinearDamping;
		command.body = body;
		command.scalar = damping;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetAngularDamping(BodyId body, float damping, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetAngularDamping;
		command.body = body;
		command.scalar = damping;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ApplyForce(BodyId body, Vector2D force, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ApplyForce;
		command.body = body;
		command.vector = force;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ApplyTorque(BodyId body, float torque, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ApplyTorque;
		command.body = body;
		command.scalar = torque;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ApplyForceAtPoint(BodyId body, Vector2D force, Vector2D worldPoint, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ApplyForceAtPoint;
		command.body = body;
		command.vector = force;
		command.point = worldPoint;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ApplyImpulse(BodyId body, Vector2D impulse, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ApplyImpulse;
		command.body = body;
		command.vector = impulse;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ApplyImpulseAtPoint(BodyId body, Vector2D impulse, Vector2D worldPoint, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = ApplyImpulse(body, impulse, targetTick, sequenceId);
		command.type = .ApplyImpulseAtPoint;
		command.point = worldPoint;
		return command;
	}

	public static PhysicsCommand ApplyAngularImpulse(BodyId body, float angularImpulse, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ApplyAngularImpulse;
		command.body = body;
		command.scalar = angularImpulse;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand ClearForces(BodyId body, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ClearForces;
		command.body = body;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand WakeBody(BodyId body, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .WakeBody;
		command.body = body;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand DestroyBody(BodyId body, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .DestroyBody;
		command.body = body;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand RemoveShape(ShapeId shape, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .RemoveShape;
		command.shape = shape;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateJoint(DistanceJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateJoint;
		command.joint = id;
		command.jointDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateRevoluteJoint(RevoluteJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateRevoluteJoint;
		command.joint = id;
		command.revoluteDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateMouseJoint(MouseJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateMouseJoint;
		command.joint = id;
		command.mouseDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateDampedRotarySpring(DampedRotarySpringDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateDampedRotarySpring;
		command.joint = id;
		command.auxDef = AuxJointDef.FromDampedRotarySpring(def);
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateRotaryLimit(RotaryLimitDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateRotaryLimit;
		command.joint = id;
		command.auxDef = AuxJointDef.FromRotaryLimit(def);
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateSimpleMotor(SimpleMotorDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateSimpleMotor;
		command.joint = id;
		command.auxDef = AuxJointDef.FromSimpleMotor(def);
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreatePrismaticJoint(PrismaticJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreatePrismaticJoint;
		command.joint = id;
		command.prismaticDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateWheelJoint(WheelJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateWheelJoint;
		command.joint = id;
		command.wheelDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateWeldJoint(WeldJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateWeldJoint;
		command.joint = id;
		command.weldDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateFrictionJoint(FrictionJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateFrictionJoint;
		command.joint = id;
		command.frictionDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateMotorJoint(MotorJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateMotorJoint;
		command.joint = id;
		command.motorDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreatePulleyJoint(PulleyJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreatePulleyJoint;
		command.joint = id;
		command.pulleyDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Gear references travel as JointIds inside the def, so a lockstep peer
	// resolves the same two joints without any local lookup.
	public static PhysicsCommand CreateGearJoint(GearJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateGearJoint;
		command.joint = id;
		command.gearDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateGrooveJoint(GrooveJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateGrooveJoint;
		command.joint = id;
		command.grooveDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateRatchetJoint(RatchetJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateRatchetJoint;
		command.joint = id;
		command.ratchetDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand CreateGenericJoint(GenericJointDef def, JointId id, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .CreateGenericJoint;
		command.joint = id;
		command.genericDef = def;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Soft-weld tune. stiffness 0 makes the weld rigid again.
	public static PhysicsCommand ConfigureJoint(JointId joint, JointControls controls, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .ConfigureJoint;
		command.joint = joint;
		command.jointControls = controls;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetJointWeldSoftness(JointId joint, float stiffness, float damping, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointWeldSoftness;
		command.joint = joint;
		command.scalar = stiffness;
		command.scalar2 = damping;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Friction impulse caps.
	public static PhysicsCommand SetJointFrictionLimits(JointId joint, float maxForce, float maxTorque, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointFrictionLimits;
		command.joint = joint;
		command.scalar = maxForce;
		command.scalar2 = maxTorque;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Motor pose target: linearOffset in body A's local frame, angularOffset in
	// radians and the correction factor in [0, 1].
	public static PhysicsCommand SetJointMotorTarget(JointId joint, Vector2D linearOffset, float angularOffset, float correctionFactor, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointMotorTarget;
		command.joint = joint;
		command.vector = linearOffset;
		command.scalar = angularOffset;
		command.scalar2 = correctionFactor;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Motor force/torque caps.
	public static PhysicsCommand SetJointMotorLimits(JointId joint, float maxForce, float maxTorque, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointMotorLimits;
		command.joint = joint;
		command.scalar = maxForce;
		command.scalar2 = maxTorque;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Wheel suspension tune. frequency 0 makes the suspension rigid.
	public static PhysicsCommand SetJointSuspension(JointId joint, float frequency, float dampingRatio, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointSuspension;
		command.joint = joint;
		command.scalar = frequency;
		command.scalar2 = dampingRatio;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand DestroyJoint(JointId joint, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .DestroyJoint;
		command.joint = joint;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetJointEnabled(JointId joint, bool enabled, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointEnabled;
		command.joint = joint;
		command.boolValue = enabled;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetJointBreakThresholds(JointId joint, float force, float torque, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointBreakThresholds;
		command.joint = joint;
		command.scalar = force;
		command.scalar2 = torque;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	// Motor/limit setters are part of the shared command surface. Distance
	// joints have neither, so they only wake the connected bodies; later types
	// consume the same payload.
	public static PhysicsCommand SetJointMotor(JointId joint, bool enabled, float speed, float maxMagnitude, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointMotor;
		command.joint = joint;
		command.boolValue = enabled;
		command.scalar = speed;
		command.scalar2 = maxMagnitude;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetJointLimits(JointId joint, bool enabled, float lower, float upper, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointLimits;
		command.joint = joint;
		command.boolValue = enabled;
		command.scalar = lower;
		command.scalar2 = upper;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand SetJointTarget(JointId joint, Vector2D target, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .SetJointTarget;
		command.joint = joint;
		command.vector = target;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}

	public static PhysicsCommand WakeJoint(JointId joint, uint64 targetTick = 0, uint32 sequenceId = 0)
	{
		PhysicsCommand command = .();
		command.type = .WakeJoint;
		command.joint = joint;
		command.targetTick = targetTick;
		command.sequenceId = sequenceId;
		return command;
	}
}

// Buffers external mutations until the tick they target. At the start of
// PhysicsWorld.Step() every due command is extracted, sorted by
// (targetTick, sequenceId) with an allocation-free stable insertion sort, and
// applied before any physics runs. Both lists keep their capacity across ticks,
// so draining a steady-state queue does not touch the heap.
public class CommandQueue
{
	private List<PhysicsCommand> pending = new .() ~ delete _;
	private List<PhysicsCommand> due = new .() ~ delete _;
	private uint32 nextSequenceId = 1;

	public int Count => pending.Count;

	// Sum of the reusable list capacities, used by the zero-allocation check.
	public int GetBufferCapacity()
	{
		return pending.Capacity + due.Capacity;
	}

	public uint32 NextSequenceId()
	{
		uint32 result = nextSequenceId;
		nextSequenceId++;
		if (nextSequenceId == 0)
			nextSequenceId = 1;
		return result;
	}

	public void Enqueue(PhysicsCommand command)
	{
		pending.Add(command);
	}

	// Removes every command whose targetTick has arrived and returns them sorted.
	// The returned list is owned by the queue and stays valid only until the next
	// ExtractDue call.
	public List<PhysicsCommand> ExtractDue(uint64 tickCount)
	{
		due.Clear();

		// Compact the pending list in place: due commands move to "due", the rest
		// shift down to stay buffered for a later tick. O(n), no allocation.
		int writeIndex = 0;
		for (int readIndex = 0; readIndex < pending.Count; readIndex++)
		{
			PhysicsCommand command = pending[readIndex];
			if (command.targetTick <= tickCount)
				due.Add(command);
			else
			{
				pending[writeIndex] = command;
				writeIndex++;
			}
		}
		if (writeIndex != pending.Count)
			pending.Resize(writeIndex);

		for (int i = 1; i < due.Count; i++)
		{
			PhysicsCommand value = due[i];
			int j = i - 1;
			while (j >= 0 && PhysicsCommand.CompareOrder(due[j], value) > 0)
			{
				due[j + 1] = due[j];
				j--;
			}
			due[j + 1] = value;
		}

		return due;
	}

	// Drops solver-generated break destroys (boolValue) still waiting in the queue.
	public void RemoveJointBreaks()
	{
		for (int i = pending.Count - 1; i >= 0; i--)
		{
			if (pending[i].type == .DestroyJoint && pending[i].boolValue)
				pending.RemoveAt(i);
		}
	}

	// Drops everything except solver-generated joint breaks, which restore re-derives.
	public void RemoveHostCommands()
	{
		for (int i = pending.Count - 1; i >= 0; i--)
		{
			if (pending[i].type != .DestroyJoint || !pending[i].boolValue)
				pending.RemoveAt(i);
		}
	}

	// Independent of arrival order. Break destroys skip sequenceId: its counter is
	// not rewound by restore.
	// shortcut: typed joint definitions and controls are not hashed, only the common
	// fields; add them if peers can disagree on a joint-creation payload.
	public uint64 ComputeHash()
	{
		uint64 sum = (uint64)pending.Count;
		for (let command in pending)
		{
			uint64 hash = PhysicsMath.FnvOffsetBasis;
			hash = PhysicsMath.Fnv1aHash(hash, (uint8)command.type);
			hash = PhysicsMath.Fnv1aHash(hash, command.targetTick);
			if (command.type != .DestroyJoint || !command.boolValue)
				hash = PhysicsMath.Fnv1aHash(hash, command.sequenceId);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.body.index);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.body.generation);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.shape.index);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.shape.generation);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.joint.index);
			hash = PhysicsMath.Fnv1aHash(hash, (uint32)command.joint.generation);
			hash = PhysicsMath.Fnv1aHash(hash, command.vector.x);
			hash = PhysicsMath.Fnv1aHash(hash, command.vector.y);
			hash = PhysicsMath.Fnv1aHash(hash, command.point.x);
			hash = PhysicsMath.Fnv1aHash(hash, command.point.y);
			hash = PhysicsMath.Fnv1aHash(hash, command.scalar);
			hash = PhysicsMath.Fnv1aHash(hash, command.scalar2);
			hash = PhysicsMath.Fnv1aHash(hash, command.boolValue ? (uint8)1 : (uint8)0);
			if (command.type == .Fracture)
			{
				hash = PhysicsMath.Fnv1aHash(hash, command.fractureBodySlots);
				hash = PhysicsMath.Fnv1aHash(hash, command.fractureShapeSlots);
			}
			sum &+= hash;
		}
		return sum;
	}

	public void Clear()
	{
		pending.Clear();
		due.Clear();
	}
}
