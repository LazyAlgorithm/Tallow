namespace Stampede2D.Joints;

// Tuned data of one Ratchet joint. It is an angular-only one-way constraint: the
// relative angle may increase freely (the pawl climbs over teeth spaced `pitch`
// radians apart and offset by `phase`), but a unilateral row with a
// non-negative impulse blocks the relative angle from falling below the latched
// tooth. `toothAngle` is solver state: it is advanced forward as the ratchet
// climbs and serialized so snapshots and the state hash agree bit for bit.
[System.Reflect(.NonStaticFields)]
public struct RatchetJoint
{
	public float referenceAngle;       // Captured relative angle at creation
	public float pitch;                // Angular distance between teeth (rad)
	public float phase;                // Tooth offset in the relative-angle frame

	public float toothAngle;           // Latched engaged tooth (relative angle)
	public float impulse;              // Accumulated one-way angular impulse (>= 0)

	public float reactionTorqueImpulse; // |impulse| copied at publish
}
