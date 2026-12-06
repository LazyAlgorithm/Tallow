namespace Stampede2D.Joints;

// Tuned data of one Pulley joint. Each body owns an anchor that is pulled toward
// its own fixed ground anchor; the two rope lengths are coupled by
// lengthA + ratio * lengthB = constant, so hauling one side in by d feeds the
// other side out by ratio * d. ratio > 1 is the block-and-tackle mechanical
// advantage: body B feels ratio times the rope tension applied to body A.
// groundAnchorA/B are world points (they never move); localAnchorA/B are body
// local. lengthA/lengthB are the current rope lengths, refreshed every assembly
// so queries, snapshots and the state hash see the solved state.
[System.Reflect(.NonStaticFields)]
public struct PulleyJoint
{
	public Vector2D groundAnchorA;
	public Vector2D groundAnchorB;
	public Vector2D localAnchorA;
	public Vector2D localAnchorB;

	public float lengthA;              // Current rope length from ground A
	public float lengthB;              // Current rope length from ground B
	public float ratio;                // lengthA + ratio * lengthB = constant
	public float constant;             // Captured at creation

	public float impulse;              // Accumulated solver impulse (warm start)
	public float reactionImpulse;      // Accumulated impulse copied out at publish
}
