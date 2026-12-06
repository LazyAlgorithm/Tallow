namespace Stampede2D.Joints;

// Tuned data of one Wheel joint. The perpendicular row locks the wheel to its
// axle while the soft spring row along the axis provides the suspension, and the
// motor row drives the relative angular velocity. localAxisA is stored
// normalized in body A's local space; the suspension measures the relative
// displacement of the anchor points projected onto that axis (rest = 0), exactly
// like Box2D's b2WheelJoint. The accumulators live here for warm starting,
// snapshots and the state hash.
[System.Reflect(.NonStaticFields)]
public struct WheelJoint
{
	public Vector2D localAnchorA;      // Chassis-local anchor
	public Vector2D localAnchorB;      // Wheel-local anchor
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid
	public Vector2D localAxisA;        // Unit suspension axis in body A local space

	public float frequency;            // Suspension frequency in Hz (0 = rigid)
	public float dampingRatio;         // Suspension damping ratio

	public float motorSpeed;           // Target relative angular velocity (rad/s)
	public float maxMotorTorque;       // Motor torque cap (N m)

	public float perpImpulse;          // Accumulated perpendicular-row impulse
	public float springImpulse;        // Accumulated suspension spring impulse
	public float motorImpulse;         // Accumulated motor impulse

	public float reactionImpulse;      // Combined linear impulse magnitude
	public float reactionTorqueImpulse; // Motor impulse magnitude
}
