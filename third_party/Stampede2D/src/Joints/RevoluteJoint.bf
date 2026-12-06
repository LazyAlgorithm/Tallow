namespace Stampede2D.Joints;

// Tuned data of one Revolute (hinge/pin) joint. The two point rows keep the
// body-local anchors coincident, the optional limit row clamps the relative
// angle, and the optional motor row drives the relative angular velocity. The
// accumulators are stored here (not in the solver) so snapshots, the state hash
// and warm starting all carry them naturally.
[System.Reflect(.NonStaticFields)]
public struct RevoluteJoint
{
	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid

	public float referenceAngle;       // Captured relative angle at creation
	public float lowerAngle;           // Lower angle limit (radians)
	public float upperAngle;           // Upper angle limit (radians)

	// Force-based motor (JointFlags.ForceBased): stiffness toward motorTarget plus
	// damping toward motorSpeed, capped by the motor force/torque.
	public float motorStiffness;
	public float motorDamping;
	public float motorTarget;
	public float motorSpeed;           // Target relative angular velocity
	public float maxMotorTorque;       // Motor torque cap

	public float frequency;            // Soft-limit frequency in Hz (0 = hard limit)
	public float dampingRatio;         // Soft-limit damping ratio

	public Vector2D pointImpulse;      // Accumulated point impulse (rows 0-1)
	public float lowerImpulse;         // Accumulated lower-limit impulse (>= 0)
	public float upperImpulse;         // Accumulated upper-limit impulse (<= 0)
	public float motorImpulse;         // Accumulated motor impulse

	public float reactionImpulse;      // Point impulse magnitude copied at publish
	public float reactionTorqueImpulse; // Limit/motor impulse magnitude at publish
}
