namespace Stampede2D.Joints;

// Per-degree-of-freedom behaviour of a Generic joint, Rapier-style. The two
// linear degrees of freedom run along body A's local X and Y axes and the
// angular degree of freedom is the relative rotation, so the three rows span
// every relative motion of a planar joint.
public enum JointDofMode : uint8
{
	Free = 0,      // No row: the degree of freedom is unconstrained.
	Locked = 1,    // Equality row at the zero coordinate.
	Limited = 2,   // Active-set row inside [lower, upper].
	Spring = 3,    // Soft row pulling the coordinate toward zero.
	Motor = 4      // Velocity row targeting motorSpeed with a force cap.
}

// One configurable degree of freedom. Linear axes use Newtons and metres per
// second; the angular axis uses Newton-metres and radians per second.
[System.Reflect(.NonStaticFields)]
public struct GenericAxis
{
	public JointDofMode mode;
	public float lower;
	public float upper;
	public float stiffness;            // Spring stiffness (0 = soft row is free)
	public float damping;              // Spring damping
	public float motorSpeed;           // Target relative velocity
	public float maxMotorForce;        // Force/torque cap for the motor row

	public static GenericAxis FreeAxis()
	{
		GenericAxis axis = .();
		axis.mode = .Free;
		return axis;
	}

	public static GenericAxis LockedAxis()
	{
		GenericAxis axis = .();
		axis.mode = .Locked;
		return axis;
	}

	public static GenericAxis LimitedAxis(float lower, float upper)
	{
		GenericAxis axis = .();
		axis.mode = .Limited;
		axis.lower = lower;
		axis.upper = upper;
		return axis;
	}

	public static GenericAxis SpringAxis(float stiffness, float damping)
	{
		GenericAxis axis = .();
		axis.mode = .Spring;
		axis.stiffness = stiffness;
		axis.damping = damping;
		return axis;
	}

	public static GenericAxis MotorAxis(float speed, float maxForce)
	{
		GenericAxis axis = .();
		axis.mode = .Motor;
		axis.motorSpeed = speed;
		axis.maxMotorForce = maxForce;
		return axis;
	}
}

// Tuned data of one Generic joint: two linear degrees of freedom along body A's
// local X/Y axes plus the relative angular degree of freedom, each configured
// independently as free, locked, limited, spring or motor. The joint composes
// the same point/limit/soft/motor row forms as the specialised joints, so a
// Generic with both linear axes locked and the angular axis free behaves like a
// hinge, and one with only linear Y and the angular axis locked behaves like a
// slider. The accumulators are stored here for warm starting, snapshots and the
// state hash.
[System.Reflect(.NonStaticFields)]
public struct GenericJoint
{
	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid

	public float referenceAngle;       // Captured relative angle at creation

	public GenericAxis linearX;
	public GenericAxis linearY;
	public GenericAxis angular;

	public Vector2D linearImpulse;     // Accumulated X/Y linear-row impulses
	public float angularImpulse;       // Accumulated angular-row impulse

	public float reactionImpulse;      // Combined linear impulse magnitude
	public float reactionTorqueImpulse; // |angular impulse|
}
