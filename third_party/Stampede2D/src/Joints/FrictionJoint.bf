namespace Stampede2D.Joints;

// Tuned data of one Friction joint. Two linear rows drive the relative velocity
// of the body-local anchors to zero and one angular row drives the relative
// angular velocity to zero, each clamped per axis by maxForce * dt /
// maxTorque * dt. Unlike a weld, a friction joint adds no position constraint,
// so it resists sliding and spin without fixing the relative pose. The
// accumulated impulses live here for warm starting, snapshots and the state
// hash.
[System.Reflect(.NonStaticFields)]
public struct FrictionJoint
{
	public Vector2D localAnchorA;
	public Vector2D localAnchorB;
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid

	public float maxForce;             // Per-axis linear impulse cap (N)
	public float maxTorque;            // Angular impulse cap (N m)

	public Vector2D linearImpulse;     // Accumulated linear-row impulses (X/Y)
	public float angularImpulse;       // Accumulated angular-row impulse

	public float reactionImpulse;      // Linear-impulse magnitude
	public float reactionTorqueImpulse; // Angular-impulse magnitude
}
