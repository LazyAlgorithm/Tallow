using System;

namespace Stampede2D.Joints;

// Numeric checks of joint definitions, applied by every creation path (direct,
// provider and queued). Finite: the value feeds the solver. Number: a cap or
// bound, where infinity means "no limit", so only NaN is rejected.
extension JointStorage
{
	private static bool Finite(float value) => Math.Abs(value) <= float.MaxValue;
	private static bool Finite(Vector2D value) => Finite(value.x) && Finite(value.y);
	private static bool Number(float value) => value == value;
	private static bool Damping(float value) => value >= 0.0f && value <= float.MaxValue;

	private static bool ValidNumbers(GenericAxis axis) => Number(axis.lower) && Number(axis.upper) && Finite(axis.stiffness)
		&& Finite(axis.damping) && Finite(axis.motorSpeed) && Number(axis.maxMotorForce);

	private static bool HasValidNumbers(DistanceJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.restLength)
			&& Finite(def.frequency) && Number(def.minLength) && Number(def.maxLength) && Damping(def.dampingRatio)
			&& Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(RevoluteJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.referenceAngle)
			&& Finite(def.motorSpeed) && Finite(def.frequency) && Number(def.lowerAngle) && Number(def.upperAngle)
			&& Number(def.maxMotorTorque) && Damping(def.dampingRatio) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(PrismaticJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.localAxisA)
			&& Finite(def.referenceAngle) && Finite(def.motorSpeed) && Number(def.lowerTranslation) && Number(def.upperTranslation)
			&& Number(def.maxMotorForce) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(WheelJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.localAxisA)
			&& Finite(def.motorSpeed) && Finite(def.frequency) && Number(def.maxMotorTorque) && Damping(def.dampingRatio)
			&& Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(MouseJointDef def)
	{
		return Finite(def.localAnchor) && Finite(def.target) && Finite(def.frequency) && Number(def.maxForce)
			&& Damping(def.dampingRatio) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(AuxJointDef def)
	{
		return Finite(def.referenceAngle) && Finite(def.restAngle) && Finite(def.motorSpeed) && Finite(def.frequency)
			&& Number(def.lowerAngle) && Number(def.upperAngle) && Number(def.maxMotorTorque) && Damping(def.dampingRatio)
			&& Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(WeldJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.referenceAngle)
			&& Finite(def.stiffness) && Finite(def.damping) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(FrictionJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Number(def.maxForce)
			&& Number(def.maxTorque) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(MotorJointDef def)
	{
		return Finite(def.linearOffset) && Finite(def.angularOffset) && Number(def.correctionFactor) && Number(def.maxForce)
			&& Number(def.maxTorque) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(PulleyJointDef def)
	{
		return Finite(def.groundAnchorA) && Finite(def.groundAnchorB) && Finite(def.localAnchorA) && Finite(def.localAnchorB)
			&& Finite(def.lengthA) && Finite(def.lengthB) && Finite(def.ratio) && Finite(def.constant)
			&& Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(GearJointDef def)
	{
		return Finite(def.ratio) && Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(GrooveJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localGrooveB) && Finite(def.localAnchorB) && Finite(def.worldAnchorB)
			&& Number(def.breakForce) && Number(def.breakTorque);
	}

	private static bool HasValidNumbers(RatchetJointDef def)
	{
		return Finite(def.referenceAngle) && Finite(def.pitch) && Finite(def.phase) && Number(def.breakForce)
			&& Number(def.breakTorque);
	}

	private static bool HasValidNumbers(GenericJointDef def)
	{
		return Finite(def.localAnchorA) && Finite(def.localAnchorB) && Finite(def.worldAnchorB) && Finite(def.referenceAngle)
			&& ValidNumbers(def.linearX) && ValidNumbers(def.linearY) && ValidNumbers(def.angular) && Number(def.breakForce)
			&& Number(def.breakTorque);
	}
}
