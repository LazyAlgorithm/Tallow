namespace Stampede2D.Joints;

// Tuned data of one Mouse (drag) joint. Two soft rows pull a body-local anchor
// towards a world-space target, each row limited by maxForce. The anchor is
// converted at creation; the target is refreshed by SetTarget and may move
// every tick. Accumulated impulses live here for warm starting and rollback.
[System.Reflect(.NonStaticFields)]
public struct MouseJoint
{
	public Vector2D localAnchorA;      // Body-local grabbed point
	public Vector2D target;            // World-space target

	public float maxForce;             // Force clamp (N)
	public float frequency;            // Spring frequency in Hz
	public float dampingRatio;         // Spring damping ratio

	public Vector2D pointImpulse;      // Accumulated soft-row impulse (rows 0-1)
	public float reactionImpulse;      // Impulse magnitude copied at publish
}
