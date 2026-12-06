namespace Stampede2D.Joints;

// Tuned data of one Groove joint. Body A carries a straight groove segment in
// its local frame and body B's anchor must stay on that segment. The
// perpendicular row keeps the anchor on the groove line, while a single
// active-set axial row stops the anchor at either endpoint. The anchor may slide
// freely between the endpoints but can never leave the segment. The accumulators
// live here for warm starting, snapshots and the state hash.
[System.Reflect(.NonStaticFields)]
public struct GrooveJoint
{
	public Vector2D localAnchorA;      // Groove start (body A local)
	public Vector2D localGrooveB;      // Groove end (body A local)
	public Vector2D localAnchorB;      // Body B anchor (body B local)
	public Vector2D worldAnchorB;      // Fixed world point when bodyB is Invalid

	public float perpImpulse;          // Accumulated perpendicular-row impulse
	public float axialImpulse;         // Axial limit impulse (>= 0 lower, <= 0 upper)

	public float reactionImpulse;      // Combined linear impulse magnitude
}
