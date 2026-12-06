using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Joints;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	struct Joint
	{
		public JointId id;
		public PhysicsJointKind2D kind;
		public Body a, b;
	}

	Dictionary<uint32, Joint> mJoints = new .() ~ delete _;
	Dictionary<uint32, JointControls> mPendingJointControls = new .() ~ delete _;

	public override uint32 CreateJoint(uint32 a, uint32 b, PhysicsJointKind2D kind, Vector2 anchorA,
		Vector2 anchorB, float length, float stiffness, float damping, bool collide)
	{
		if (!NonNegative(length) || !NonNegative(stiffness) || !NonNegative(damping)) return 0;
		if (kind == .Fixed)
			return CreateFixedJoint(a, b, .() { position = anchorA }, .() { position = anchorB }, collide);
		if (kind == .Slider)
			return CreateSliderJoint(a, b, anchorA, anchorB, .(1, 0), .(1, 0), collide);
		if (!FindJointBodies(a, b, let foundA, let foundB)) return 0;

		let localA = ToStampede(anchorA);
		let localB = ToStampede(anchorB);
		JointId id;
		switch (kind)
		{
		case .Hinge: id = mWorld.CreateHingeJoint(foundA.id, foundB.id, localA, localB, collide);
		case .Rope: id = mWorld.CreateRopeJoint(foundA.id, foundB.id, localA, localB, length, collide);
		case .Spring: id = mWorld.CreateSpringJoint(foundA.id, foundB.id, localA, localB, length, stiffness, damping, collide);
		default: return 0;
		}
		return RegisterJoint(id, kind, foundA, foundB);
	}

	public override uint32 CreateFixedJoint(uint32 a, uint32 b, PhysicsPose2D frameA, PhysicsPose2D frameB, bool collide)
	{
		if (!FindJointBodies(a, b, let foundA, let foundB)) return 0;
		let id = mWorld.CreateFixedJoint(foundA.id, foundB.id,
			.(ToStampede(frameA.position), frameA.angle), .(ToStampede(frameB.position), frameB.angle), collide);
		return RegisterJoint(id, .Fixed, foundA, foundB);
	}

	public override uint32 CreateSliderJoint(uint32 a, uint32 b, Vector2 anchorA, Vector2 anchorB,
		Vector2 axisA, Vector2 axisB, bool collide)
	{
		if (!FindJointBodies(a, b, let foundA, let foundB)) return 0;
		let id = mWorld.CreateSliderJoint(foundA.id, foundB.id, ToStampede(anchorA), ToStampede(anchorB),
			ToStampede(axisA), ToStampede(axisB), collide);
		return RegisterJoint(id, .Slider, foundA, foundB);
	}

	bool FindJointBodies(uint32 a, uint32 b, out Body foundA, out Body foundB)
	{
		foundA = Find(a);
		foundB = Find(b);
		return a != b && foundA != null && foundB != null;
	}

	uint32 RegisterJoint(JointId id, PhysicsJointKind2D kind, Body a, Body b)
	{
		let token = mWorld.GetJointToken(id);
		if (token == 0)
		{
			// A native joint without a public token must not survive a failed creation.
			mWorld.TryDestroyJoint(id);
			return 0;
		}
		mJoints[token] = .() { id = id, kind = kind, a = a, b = b };
		a.joints.Add(token);
		b.joints.Add(token);
		mInsertPending = true;
		return token;
	}

	public override PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls)
	{
		if (!mJoints.TryGetValue(joint, let found)) return .InvalidJoint;
		if (found.kind != .Hinge && found.kind != .Slider) return .UnsupportedKind;
		if ((controls.limitEnabled != 0 && controls.limitEnabled != 1) ||
			(controls.motorEnabled != 0 && controls.motorEnabled != 1) ||
			!Finite(controls.minimum) || !Finite(controls.maximum) || controls.minimum > controls.maximum ||
			!Finite(controls.targetPosition) || !Finite(controls.targetVelocity) ||
			!NonNegative(controls.stiffness) || !NonNegative(controls.damping) || !NonNegative(controls.maxForce))
			return .InvalidSettings;
		if (mWorld.JointStatus(found.id, ?) != 1) return .ProviderFailure;

		// Stampede applies controls and wakes immediately. Publish the complete edit at the next solve.
		mPendingJointControls[joint] = .() {
			limitEnabled = controls.limitEnabled == 1, motorEnabled = controls.motorEnabled == 1,
			minimum = controls.minimum, maximum = controls.maximum, targetPosition = controls.targetPosition,
			targetVelocity = controls.targetVelocity, stiffness = controls.stiffness, damping = controls.damping,
			maxForce = controls.maxForce
		};
		return .None;
	}

	bool ApplyJointControls()
	{
		for (let entry in mPendingJointControls)
		{
			if (mWorld.ConfigureJoint(mJoints[entry.key].id, entry.value) != .None)
				return false;
		}
		mPendingJointControls.Clear();
		return true;
	}

	public override int JointStatus(uint32 joint) =>
		mJoints.TryGetValue(joint, let found) ? mWorld.JointStatus(found.id, ?) : 0;

	public override bool DestroyJoint(uint32 joint)
	{
		if (!mJoints.TryGetValue(joint, let found) || !mWorld.TryDestroyJoint(found.id)) return false;
		ForgetJoint(joint);
		return true;
	}

	void ForgetJoint(uint32 token)
	{
		let joint = mJoints[token];
		joint.a.joints.Remove(token);
		joint.b.joints.Remove(token);
		mPendingJointControls.Remove(token);
		mJoints.Remove(token);
	}
}
