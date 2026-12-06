namespace Stampede2D.Joints;

// Tuned data of one Prismatic (slider) joint. The perpendicular row keeps the
// body-local anchors on the axis, the angular row holds the relative angle at
// referenceAngle, and the optional limit/motor rows constrain the translation
// along the axis. localAxisA is stored normalized in body A's local space so a
// rotating body A drags its slider axis with it. The accumulators live here for
// warm starting, snapshots and the state hash.
[System.Reflect(.NonStaticFields)]
public struct PrismaticJoint
{
	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid
	public Vector2D localAxisA;        // Unit slider axis in body A local space

	public float referenceAngle;       // Captured relative angle at creation
	public float lowerTranslation;     // Lower translation limit (m)
	public float upperTranslation;     // Upper translation limit (m)

	// Force-based motor (JointFlags.ForceBased): stiffness toward motorTarget plus
	// damping toward motorSpeed, capped by the motor force/torque.
	public float motorStiffness;
	public float motorDamping;
	public float motorTarget;
	public float motorSpeed;           // Target relative axial speed (m/s)
	public float maxMotorForce;        // Motor force cap (N)

	public float perpImpulse;          // Accumulated perpendicular-row impulse
	public float angularImpulse;       // Accumulated angular-equality impulse
	public float lowerImpulse;         // Accumulated lower-limit impulse (>= 0)
	public float upperImpulse;         // Accumulated upper-limit impulse (<= 0)
	public float motorImpulse;         // Accumulated motor impulse

	public float reactionImpulse;      // Combined linear impulse magnitude
	public float reactionTorqueImpulse; // Angular impulse magnitude
}
