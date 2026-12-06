using System;
using Stampede2D.Bodies;
using Stampede2D.Globals;

namespace Stampede2D.Joints;

// Authoring data for a Distance / Rope / Spring joint. Local anchors are stored
// directly; FromWorldAnchors() converts a pair of world-space anchors into the
// local form using the body transforms at creation time. bodyB == Invalid means
// the joint is anchored to the fixed world point worldAnchorB.
[System.Reflect(.NonStaticFields)]
public struct DistanceJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public float restLength;        // Negative = derive from the anchors
	public float minLength;         // Negative = 0
	public float maxLength;         // Negative = restLength
	public bool hasLengthBounds;    // false = hard equality at restLength

	public bool useSpring;
	public float frequency;
	public float dampingRatio;

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static DistanceJointDef Default()
	{
		DistanceJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.restLength = -1.0f;
		def.minLength = -1.0f;
		def.maxLength = -1.0f;
		def.hasLengthBounds = false;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Rigid distance joint: the anchor distance is held exactly at restLength
	// (derived from the current anchors when negative).
	public static DistanceJointDef Hard(BodyId bodyA, BodyId bodyB, Vector2D localAnchorA, Vector2D localAnchorB, float restLength = -1.0f)
	{
		DistanceJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.localAnchorA = localAnchorA;
		def.localAnchorB = localAnchorB;
		def.restLength = restLength;
		return def;
	}

	// Rope joint: free to compress, pulls only when the length exceeds maxLength.
	public static DistanceJointDef Rope(BodyId bodyA, BodyId bodyB, Vector2D localAnchorA, Vector2D localAnchorB, float maxLength)
	{
		DistanceJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.localAnchorA = localAnchorA;
		def.localAnchorB = localAnchorB;
		def.minLength = 0.0f;
		def.maxLength = maxLength;
		def.restLength = maxLength;
		def.hasLengthBounds = true;
		return def;
	}

	// Soft spring joint targeting restLength with a frequency (Hz) and damping
	// ratio. frequency 0 falls back to a rigid joint.
	public static DistanceJointDef Spring(BodyId bodyA, BodyId bodyB, Vector2D localAnchorA, Vector2D localAnchorB, float restLength, float frequency, float dampingRatio)
	{
		DistanceJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.localAnchorA = localAnchorA;
		def.localAnchorB = localAnchorB;
		def.restLength = restLength;
		def.useSpring = true;
		def.frequency = frequency;
		def.dampingRatio = dampingRatio;
		return def;
	}

	// Converts a pair of world-space anchors into the body-local form. A missing
	// (invalid/stale) body B turns the joint into a world-anchored joint whose
	// fixed point is worldAnchorB.
	public static DistanceJointDef FromWorldAnchors(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchorA, Vector2D worldAnchorB)
	{
		DistanceJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchorA - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchorA;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
		{
			def.localAnchorB = (worldAnchorB - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		}
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchorB;
		}

		def.restLength = (worldAnchorB - worldAnchorA).Length;
		return def;
	}
}

// Authoring data for a Revolute (hinge/pin) joint. The two body-local anchors
// become coincident; the relative angle may be limited and/or driven by a motor.
// bodyB == Invalid anchors the joint to worldAnchorB, in which case the joint
// angle follows body A's rotation relative to the captured reference angle.
[System.Reflect(.NonStaticFields)]
public struct RevoluteJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public float referenceAngle;    // Used when captureReferenceAngle is false
	public bool captureReferenceAngle; // true = derive from the body rotations

	public bool enableLimit;
	public float lowerAngle;
	public float upperAngle;

	public bool enableMotor;
	public float motorSpeed;
	public float maxMotorTorque;

	public float frequency;         // Soft-limit frequency (0 = hard limit)
	public float dampingRatio;

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static RevoluteJointDef Default()
	{
		RevoluteJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.lowerAngle = -PhysicsMath.Pi;
		def.upperAngle = PhysicsMath.Pi;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a single shared world anchor into the body-local form. A missing
	// (invalid/stale) body B turns the joint into a world-anchored hinge whose
	// fixed point is worldAnchorB.
	public static RevoluteJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor)
	{
		RevoluteJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchor;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}
}

// Authoring data for a DampedRotarySpring: one soft angular row pulls the
// relative angle to restAngle (measured from the reference angle captured at
// creation) with a frequency in Hz and a damping ratio. There is no anchor row,
// so the bodies' relative position is untouched. bodyB == Invalid makes the
// spring act between body A and the fixed world orientation.
public struct DampedRotarySpringDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public float restAngle;            // Target relative angle offset (radians)
	public float frequency;            // Spring frequency in Hz (0 = no row)
	public float dampingRatio;         // 0 = undamped, 1 = critical

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static DampedRotarySpringDef Default()
	{
		DampedRotarySpringDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.frequency = 2.0f;
		def.dampingRatio = 0.5f;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a RotaryLimit: clamps the relative angle to
// [lowerAngle, upperAngle] without anchoring either body. bodyB == Invalid
// limits body A's rotation relative to its creation orientation.
public struct RotaryLimitDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public float lowerAngle;           // Lower bound (radians)
	public float upperAngle;           // Upper bound (radians)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static RotaryLimitDef Default()
	{
		RotaryLimitDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.lowerAngle = -PhysicsMath.Pi;
		def.upperAngle = PhysicsMath.Pi;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a SimpleMotor: drives the relative angular velocity to
// motorSpeed, with each tick's angular impulse capped at maxMotorTorque * dt.
// The motor adds no positional or angular constraint of its own.
public struct SimpleMotorDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public float motorSpeed;           // Target relative angular velocity (rad/s)
	public float maxMotorTorque;       // Torque cap (N m)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static SimpleMotorDef Default()
	{
		SimpleMotorDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.maxMotorTorque = 1.0f;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a Prismatic (slider) joint. The anchors are kept on the
// axis, the relative angle is held at referenceAngle, and the translation along
// the axis may be limited and/or driven by a motor. localAxisA is a direction in
// body A's local space; FromWorldAnchor() converts a world axis into it.
[System.Reflect(.NonStaticFields)]
public struct PrismaticJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public Vector2D localAxisA;        // Unit slider axis in body A local space

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public bool enableLimit;
	public float lowerTranslation;     // Lower limit along the axis (m)
	public float upperTranslation;     // Upper limit along the axis (m)

	public bool enableMotor;
	public float motorSpeed;           // Target axial speed (m/s)
	public float maxMotorForce;        // Axial force cap (N)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static PrismaticJointDef Default()
	{
		PrismaticJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.localAxisA = .(1.0f, 0.0f);
		def.captureReferenceAngle = true;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a single shared world anchor and a world-space axis into the
	// body-local form. A missing (invalid/stale) body B turns the joint into a
	// slider anchored to the fixed point worldAnchorB.
	public static PrismaticJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, Vector2D worldAxis)
	{
		PrismaticJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		Vector2D axis = worldAxis.Normalized;
		if (axis.LengthSquared <= 0.0f)
			axis = .(1.0f, 0.0f);

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
		{
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
			def.localAxisA = axis.InvRotate(storage.rotations[indexA]).Normalized;
		}
		else
		{
			def.localAnchorA = worldAnchor;
			def.localAxisA = axis;
		}

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}
}

// Authoring data for a Wheel joint. The perpendicular row locks the wheel to the
// axle, the spring row along the axis is the suspension, and the motor drives
// the relative angular velocity. localAxisA is the suspension direction in body
// A's local space; FromWorldAnchor() converts a world axis into it.
[System.Reflect(.NonStaticFields)]
public struct WheelJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public Vector2D localAxisA;        // Unit suspension axis in body A local space

	public float frequency;            // Suspension frequency in Hz (0 = rigid)
	public float dampingRatio;         // Suspension damping ratio

	public bool enableMotor;
	public float motorSpeed;           // Target relative angular velocity (rad/s)
	public float maxMotorTorque;       // Torque cap (N m)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static WheelJointDef Default()
	{
		WheelJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.localAxisA = .(0.0f, 1.0f);
		def.frequency = 4.0f;
		def.dampingRatio = 0.7f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a single shared world anchor and a world-space suspension axis
	// into the body-local form. A missing (invalid/stale) body B turns the joint
	// into a wheel anchored to the fixed point worldAnchorB.
	public static WheelJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, Vector2D worldAxis)
	{
		WheelJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		Vector2D axis = worldAxis.Normalized;
		if (axis.LengthSquared <= 0.0f)
			axis = .(0.0f, 1.0f);

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
		{
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
			def.localAxisA = axis.InvRotate(storage.rotations[indexA]).Normalized;
		}
		else
		{
			def.localAnchorA = worldAnchor;
			def.localAxisA = axis;
		}

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}
}

// Authoring data for a Weld (fixed) joint. Two body-local anchors become
// coincident and the relative angle is held at the captured reference angle, so
// the bodies move as one rigid body. A positive stiffness/damping pair turns
// every row soft (deflect-and-recover). bodyB == Invalid anchors the joint to
// the fixed world point worldAnchorB.
[System.Reflect(.NonStaticFields)]
public struct WeldJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public float stiffness;            // Soft-weld stiffness (0 = rigid)
	public float damping;              // Soft-weld damping

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static WeldJointDef Default()
	{
		WeldJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a single shared world anchor into the body-local form. A missing
	// (invalid/stale) body B turns the joint into a weld to the fixed point.
	public static WeldJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor)
	{
		WeldJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchor;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}
}

// Authoring data for a Friction joint. Two linear rows damp the relative
// velocity of the body-local anchors and one angular row damps the relative
// angular velocity, each clamped by maxForce * dt / maxTorque * dt. The joint
// adds no position constraint. bodyB == Invalid anchors the linear rows to the
// fixed world point worldAnchorB.
[System.Reflect(.NonStaticFields)]
public struct FrictionJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public float maxForce;             // Per-axis linear impulse cap (N)
	public float maxTorque;            // Angular impulse cap (N m)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static FrictionJointDef Default()
	{
		FrictionJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.maxForce = 0.0f;
		def.maxTorque = 0.0f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a single shared world anchor into the body-local form. A missing
	// (invalid/stale) body B turns the joint into a damper against the fixed
	// world point worldAnchorB.
	public static FrictionJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor)
	{
		FrictionJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchor;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}
}

// Authoring data for a Mouse (drag) joint. The body-local anchor is pulled
// towards the world-space target by two soft rows; maxForce caps the impulse.
[System.Reflect(.NonStaticFields)]
public struct MouseJointDef
{
	public BodyId body;

	public Vector2D localAnchor;    // Body-local grabbed point (Zero = center)
	public Vector2D target;         // World-space target

	public float maxForce;
	public float frequency;
	public float dampingRatio;

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static MouseJointDef Default()
	{
		MouseJointDef def = .();
		def.body = BodyId.Invalid;
		def.maxForce = 1000.0f;
		def.frequency = 5.0f;
		def.dampingRatio = 0.7f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a Pulley joint. Each body has a body-local anchor pulled
// towards its own fixed ground anchor; the rope lengths obey
// lengthA + ratio * lengthB = constant. lengthA/lengthB may be supplied
// explicitly (a negative value derives them from the current anchor distances)
// and constant may be supplied explicitly (a negative value derives it from the
// two lengths). The pulley always connects two live bodies. FromWorldAnchors()
// converts the two world-space body anchor points into the local form.
[System.Reflect(.NonStaticFields)]
public struct PulleyJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D groundAnchorA;      // Fixed world point for body A's rope
	public Vector2D groundAnchorB;      // Fixed world point for body B's rope
	public Vector2D localAnchorA;       // Body-A-local anchor
	public Vector2D localAnchorB;       // Body-B-local anchor

	public float lengthA;               // Negative = derive from the anchors
	public float lengthB;               // Negative = derive from the anchors
	public float ratio;                 // lengthA + ratio * lengthB = constant
	public float constant;              // Negative = derive as lengthA + ratio * lengthB

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static PulleyJointDef Default()
	{
		PulleyJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.lengthA = -1.0f;
		def.lengthB = -1.0f;
		def.ratio = 1.0f;
		def.constant = -1.0f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a pair of world-space body anchors into the body-local form. The
	// ground anchors are already world points and are stored unchanged.
	public static PulleyJointDef FromWorldAnchors(BodyStorage storage, BodyId bodyA, BodyId bodyB,
		Vector2D groundAnchorA, Vector2D groundAnchorB, Vector2D worldAnchorA, Vector2D worldAnchorB, float ratio = 1.0f)
	{
		PulleyJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.groundAnchorA = groundAnchorA;
		def.groundAnchorB = groundAnchorB;
		def.ratio = ratio;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchorA - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchorA;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchorB - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
			def.localAnchorB = worldAnchorB;

		return def;
	}
}

// Authoring data for a Gear joint. It names two existing Revolute or Prismatic
// joints and couples their coordinates by ratio; the constant is captured from
// the current transforms at creation. Creation fails (returns JointId.Invalid)
// when either reference is missing, is not a Revolute/Prismatic joint, or names
// the same moving body twice.
[System.Reflect(.NonStaticFields)]
public struct GearJointDef
{
	public JointId jointA;
	public JointId jointB;
	public float ratio;                 // coordinateA + ratio * coordinateB = constant

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static GearJointDef Default()
	{
		GearJointDef def = .();
		def.jointA = JointId.Invalid;
		def.jointB = JointId.Invalid;
		def.ratio = 1.0f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a Groove joint. The groove is the segment from
// localAnchorA (start) to localGrooveB (end) in body A's local frame; body B's
// anchor is free to slide along it but cannot leave it. FromWorldAnchors()
// converts a world-space groove segment plus world anchor into the local form,
// and an invalid body B turns the moving anchor into the fixed world point
// worldAnchorB.
[System.Reflect(.NonStaticFields)]
public struct GrooveJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;      // Groove start (body A local)
	public Vector2D localGrooveB;      // Groove end (body A local)
	public Vector2D localAnchorB;      // Body B anchor (body B local)
	public Vector2D worldAnchorB;

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static GrooveJointDef Default()
	{
		GrooveJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.localGrooveB = .(1.0f, 0.0f);
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a world-space groove segment and a world-space body anchor into
	// the body-local form used by the solver.
	public static GrooveJointDef FromWorldAnchors(BodyStorage storage, BodyId bodyA, BodyId bodyB,
		Vector2D worldGrooveA, Vector2D worldGrooveB, Vector2D worldAnchorB)
	{
		GrooveJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
		{
			def.localAnchorA = (worldGrooveA - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
			def.localGrooveB = (worldGrooveB - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		}
		else
		{
			def.localAnchorA = worldGrooveA;
			def.localGrooveB = worldGrooveB;
		}

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchorB - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchorB;
		}

		return def;
	}
}

// Authoring data for a Ratchet joint. The relative angle may increase freely,
// while backward rotation is blocked at the current tooth. `pitch` is the tooth
// spacing in radians and `phase` shifts the tooth pattern; both are stored in
// the relative-angle frame defined by referenceAngle.
[System.Reflect(.NonStaticFields)]
public struct RatchetJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public float pitch;                // Tooth spacing (rad), must be positive
	public float phase;                // Tooth offset (rad)

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static RatchetJointDef Default()
	{
		RatchetJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.pitch = 0.1f;
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}
}

// Authoring data for a Generic joint. The three degrees of freedom are body A's
// local X and Y translation and the relative angle. The Default() leaves every
// degree of freedom free; Hinge() and Slider() build the two common
// compositions used by the tests.
[System.Reflect(.NonStaticFields)]
public struct GenericJointDef
{
	public BodyId bodyA;
	public BodyId bodyB;

	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;

	public float referenceAngle;       // Used when captureReferenceAngle is false
	public bool captureReferenceAngle;

	public GenericAxis linearX;
	public GenericAxis linearY;
	public GenericAxis angular;

	public bool collideConnected;
	public bool breakable;
	public float breakForce;
	public float breakTorque;
	public bool enabled;

	public static GenericJointDef Default()
	{
		GenericJointDef def = .();
		def.bodyA = BodyId.Invalid;
		def.bodyB = BodyId.Invalid;
		def.captureReferenceAngle = true;
		def.linearX = GenericAxis.FreeAxis();
		def.linearY = GenericAxis.FreeAxis();
		def.angular = GenericAxis.FreeAxis();
		def.collideConnected = false;
		def.breakable = false;
		def.breakForce = float.MaxValue;
		def.breakTorque = float.MaxValue;
		def.enabled = true;
		return def;
	}

	// Converts a shared world anchor into the body-local form. A missing body B
	// turns the joint into one anchored to the fixed world point.
	public static GenericJointDef FromWorldAnchor(BodyStorage storage, BodyId bodyA, BodyId bodyB, Vector2D worldAnchor)
	{
		GenericJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;

		int indexA;
		if (storage.TryGetIndex(bodyA, out indexA))
			def.localAnchorA = (worldAnchor - storage.positions[indexA]).InvRotate(storage.rotations[indexA]);
		else
			def.localAnchorA = worldAnchor;

		int indexB;
		if (storage.TryGetIndex(bodyB, out indexB))
			def.localAnchorB = (worldAnchor - storage.positions[indexB]).InvRotate(storage.rotations[indexB]);
		else
		{
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
		}

		return def;
	}

	// Hinge composition: both linear axes locked, rotation free.
	public static GenericJointDef Hinge(BodyId bodyA, BodyId bodyB, Vector2D localAnchorA, Vector2D localAnchorB)
	{
		GenericJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.localAnchorA = localAnchorA;
		def.localAnchorB = localAnchorB;
		def.linearX = GenericAxis.LockedAxis();
		def.linearY = GenericAxis.LockedAxis();
		return def;
	}

	// Slider composition: translation along body A's local X axis, with the
	// perpendicular translation and the relative rotation locked.
	public static GenericJointDef Slider(BodyId bodyA, BodyId bodyB, Vector2D localAnchorA, Vector2D localAnchorB)
	{
		GenericJointDef def = Default();
		def.bodyA = bodyA;
		def.bodyB = bodyB;
		def.localAnchorA = localAnchorA;
		def.localAnchorB = localAnchorB;
		def.linearY = GenericAxis.LockedAxis();
		def.angular = GenericAxis.LockedAxis();
		return def;
	}
}
