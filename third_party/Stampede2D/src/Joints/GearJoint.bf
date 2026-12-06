namespace Stampede2D.Joints;

// Tuned data of one Gear joint. It references two existing Revolute or Prismatic
// joints and couples their measured coordinates with
// coordinateA + ratio * coordinateB = constant, where a revolute coordinate is
// its relative angle (rotationB - rotationA - referenceAngle, or body A's angle
// when world anchored) and a prismatic coordinate is its translation along the
// slider axis. The joint therefore carries no tuning of its own beyond the ratio
// and the captured constant; the referenced JointIds are stored generational
// handles so a snapshot can serialize them directly. Destroying a referenced
// joint destroys this gear (see JointStorage.Destroy), so the handles never
// outlive the joint they name.
[System.Reflect(.NonStaticFields)]
public struct GearJoint
{
	public JointId jointA;             // Referenced Revolute or Prismatic joint
	public JointId jointB;             // Referenced Revolute or Prismatic joint
	public float ratio;                // coordinateA + ratio * coordinateB = constant
	public float constant;             // Captured at creation

	public float impulse;              // Accumulated solver impulse (warm start)
	public float reactionImpulse;      // Accumulated impulse copied out at publish
}
