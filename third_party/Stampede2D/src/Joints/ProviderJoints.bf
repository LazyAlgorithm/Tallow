using System;
using Stampede2D.Bodies;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D.Joints
{
	// Live hinge (radians, rad/s, Nm) or slider (metres, m/s, N) controls. The motor
	// is force based: stiffness toward targetPosition plus damping toward
	// targetVelocity, capped by maxForce; both coefficients zero means no force.
	[System.Reflect(.NonStaticFields)]
	public struct JointControls
	{
		public bool limitEnabled;
		public bool motorEnabled;
		public float minimum;
		public float maximum;
		public float targetPosition;
		public float targetVelocity;
		public float stiffness;
		public float damping;
		public float maxForce;
	}

	public enum JointConfigError
	{
		None,
		InvalidJoint,
		UnsupportedKind,
		InvalidSettings
	}

	public enum JointStatusBits : uint8
	{
		None = 0,
		Enabled = 1,
		LimitActive = 2, // A hinge/slider limit pushed in the last solve, or the rope is taut
		MotorActive = 4  // The motor is on and able to apply force
	}
}

namespace Stampede2D
{
	// The provider-shaped joint surface: five kinds between two distinct bodies,
	// anchors and axes in body-local space. Every constructor is immediate, never
	// moves a body and returns JointId.Invalid on bad input or when neither body is
	// dynamic. A later motion change keeps the joint, even with no dynamic end left.
	extension PhysicsWorld
	{
		// World(bodyA)*frameA and world(bodyB)*frameB are driven to coincide, so the
		// relative rotation held is frameA.rotation - frameB.rotation.
		public JointId CreateFixedJoint(BodyId bodyA, BodyId bodyB, BodyTransform frameA, BodyTransform frameB, bool collideConnected = false)
		{
			using (syncMonitor.Enter())
			{
				if (!CanJoin(bodyA, bodyB, frameA.position, frameB.position) || !Finite(frameA.rotation) || !Finite(frameB.rotation))
					return Checked(.Invalid);
				WeldJointDef def = .Default();
				def.bodyA = bodyA;
				def.bodyB = bodyB;
				def.localAnchorA = frameA.position;
				def.localAnchorB = frameB.position;
				def.captureReferenceAngle = false;
				def.referenceAngle = NearestAngle(frameA.rotation - frameB.rotation, bodyA, bodyB);
				def.collideConnected = collideConnected;
				return FinishProviderJoint(joints.CreateWeldJoint(def), bodyA, bodyB);
			}
		}

		// The joint angle is rotationB - rotationA.
		public JointId CreateHingeJoint(BodyId bodyA, BodyId bodyB, Vector2D anchorA, Vector2D anchorB, bool collideConnected = false)
		{
			using (syncMonitor.Enter())
			{
				if (!CanJoin(bodyA, bodyB, anchorA, anchorB))
					return Checked(.Invalid);
				RevoluteJointDef def = .Default();
				def.bodyA = bodyA;
				def.bodyB = bodyB;
				def.localAnchorA = anchorA;
				def.localAnchorB = anchorB;
				def.captureReferenceAngle = false;
				def.referenceAngle = NearestAngle(0.0f, bodyA, bodyB);
				def.collideConnected = collideConnected;
				return FinishProviderJoint(joints.CreateRevoluteJoint(def), bodyA, bodyB);
			}
		}

		// Travel is the anchor separation along A's axis. Relative rotation is locked
		// where axisB is parallel to axisA. Axes may have any nonzero length.
		public JointId CreateSliderJoint(BodyId bodyA, BodyId bodyB, Vector2D anchorA, Vector2D anchorB,
			Vector2D axisA, Vector2D axisB, bool collideConnected = false)
		{
			using (syncMonitor.Enter())
			{
				Vector2D unitA = axisA;
				Vector2D unitB = axisB;
				if (!CanJoin(bodyA, bodyB, anchorA, anchorB) || !TryUnitAxis(ref unitA) || !TryUnitAxis(ref unitB))
					return Checked(.Invalid);
				PrismaticJointDef def = .Default();
				def.bodyA = bodyA;
				def.bodyB = bodyB;
				def.localAnchorA = anchorA;
				def.localAnchorB = anchorB;
				def.localAxisA = unitA;
				def.captureReferenceAngle = false;
				def.referenceAngle = NearestAngle(PhysicsMath.Atan2(unitA.y, unitA.x) - PhysicsMath.Atan2(unitB.y, unitB.x), bodyA, bodyB);
				def.collideConnected = collideConnected;
				return FinishProviderJoint(joints.CreatePrismaticJoint(def), bodyA, bodyB);
			}
		}

		public JointId CreateRopeJoint(BodyId bodyA, BodyId bodyB, Vector2D anchorA, Vector2D anchorB, float maxLength, bool collideConnected = false)
		{
			using (syncMonitor.Enter())
			{
				if (!CanJoin(bodyA, bodyB, anchorA, anchorB) || !NonNegative(maxLength))
					return Checked(.Invalid);
				DistanceJointDef def = .Rope(bodyA, bodyB, anchorA, anchorB, maxLength);
				def.collideConnected = collideConnected;
				return FinishProviderJoint(joints.CreateDistanceJoint(def), bodyA, bodyB);
			}
		}

		// Force-based spring-damper: stiffness in N/m, damping in N s/m.
		public JointId CreateSpringJoint(BodyId bodyA, BodyId bodyB, Vector2D anchorA, Vector2D anchorB,
			float length, float stiffness, float damping, bool collideConnected = false)
		{
			using (syncMonitor.Enter())
			{
				if (!CanJoin(bodyA, bodyB, anchorA, anchorB) || !NonNegative(length) || !NonNegative(stiffness) || !NonNegative(damping))
					return Checked(.Invalid);
				DistanceJointDef def = .Hard(bodyA, bodyB, anchorA, anchorB, length);
				def.collideConnected = collideConnected;
				JointId id = FinishProviderJoint(joints.CreateDistanceJoint(def), bodyA, bodyB);
				ref JointMeta meta = ref joints.metas[(int)id.index];
				meta.flags |= .UseSpring | .ForceBased;
				var joint = ref joints.distanceJoints[meta.poolIndex];
				joint.stiffness = stiffness;
				joint.damping = damping;
				return id;
			}
		}

		// Hinge and slider only. All values are validated, enabled or not, before
		// anything changes; success clears cached impulses and wakes both bodies.
		public JointConfigError ConfigureJoint(JointId id, JointControls controls)
		{
			using (syncMonitor.Enter())
			{
				JointConfigError error = ValidateJointControls(id, controls);
				if (error == .None)
					QueueLocal(PhysicsCommand.ConfigureJoint(id, controls));
				return error;
			}
		}

		// 1 live, 0 absent, -1 unavailable (slot reserved, create command not applied yet).
		public int JointStatus(JointId id, out JointStatusBits bits)
		{
			bits = .None;
			using (syncMonitor.Enter())
			{
				int index;
				if (!joints.TryGetMeta(id, out index))
					return joints.IsPending(id) ? -1 : 0;

				JointMeta meta = joints.metas[index];
				if (!meta.flags.HasFlag(.Enabled))
					return 1;
				bits = .Enabled;

				bool limit = false;
				bool motor = false;
				bool forceBased = meta.flags.HasFlag(.ForceBased);
				if (meta.type == .Revolute)
				{
					var joint = ref joints.revoluteJoints[meta.poolIndex];
					limit = joint.lowerImpulse != 0.0f || joint.upperImpulse != 0.0f;
					motor = joint.maxMotorTorque > 0.0f && (!forceBased || joint.motorStiffness > 0.0f || joint.motorDamping > 0.0f);
				}
				else if (meta.type == .Prismatic)
				{
					var joint = ref joints.prismaticJoints[meta.poolIndex];
					limit = joint.lowerImpulse != 0.0f || joint.upperImpulse != 0.0f;
					motor = joint.maxMotorForce > 0.0f && (!forceBased || joint.motorStiffness > 0.0f || joint.motorDamping > 0.0f);
				}
				else if (meta.type == .Distance && !meta.flags.HasFlag(.UseSpring))
				{
					var joint = ref joints.distanceJoints[meta.poolIndex];
					// Geometric: a rope at rest sleeps and drops its impulse.
					Vector2D endA = storage.positions[(int)meta.bodyA.index] + joint.localAnchorA.Rotate(storage.rotations[(int)meta.bodyA.index]);
					Vector2D endB = storage.positions[(int)meta.bodyB.index] + joint.localAnchorB.Rotate(storage.rotations[(int)meta.bodyB.index]);
					limit = joint.maxLength > joint.minLength && (endB - endA).Length >= joint.maxLength - PhysicsSettings.JointLinearSlop;
				}
				else if (meta.type == .SimpleMotor || meta.type == .Wheel)
					motor = true;

				if (limit)
					bits |= .LimitActive;
				if (motor && meta.flags.HasFlag(.EnableMotor))
					bits |= .MotorActive;
				return 1;
			}
		}

		private JointConfigError ValidateJointControls(JointId id, JointControls c)
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return .InvalidJoint;
			if (joints.metas[index].type != .Revolute && joints.metas[index].type != .Prismatic)
				return .UnsupportedKind;
			if (!Finite(c.minimum) || !Finite(c.maximum) || !(c.minimum <= c.maximum)
				|| !Finite(c.targetPosition) || !Finite(c.targetVelocity)
				|| !NonNegative(c.stiffness) || !NonNegative(c.damping) || !NonNegative(c.maxForce))
				return .InvalidSettings;
			return .None;
		}

		private static bool Finite(float value) => Math.Abs(value) <= float.MaxValue;

		private static bool NonNegative(float value) => value >= 0.0f && value <= float.MaxValue;

		private static bool TryUnitAxis(ref Vector2D axis)
		{
			if (!Finite(axis.x) || !Finite(axis.y))
				return false;
			// Scale by the largest component first so tiny and huge axes survive.
			float scale = Math.Max(Math.Abs(axis.x), Math.Abs(axis.y));
			if (scale == 0.0f)
				return false;
			axis = Vector2D(axis.x / scale, axis.y / scale).Normalized;
			return true;
		}

		private bool CanJoin(BodyId bodyA, BodyId bodyB, Vector2D anchorA, Vector2D anchorB)
		{
			return bodyA != bodyB && storage.IsValid(bodyA) && storage.IsValid(bodyB)
				&& (joints.IsDynamic(bodyA) || joints.IsDynamic(bodyB))
				&& Finite(anchorA.x) && Finite(anchorA.y) && Finite(anchorB.x) && Finite(anchorB.y);
		}

		// The equivalent of 'angle' (mod 2 pi) closest to the current relative rotation,
		// so a body that has accumulated whole turns is not unwound.
		private float NearestAngle(float angle, BodyId bodyA, BodyId bodyB)
		{
			float current = storage.rotations[(int)bodyB.index] - storage.rotations[(int)bodyA.index];
			return angle + PhysicsMath.TwoPi * (float)Math.Round((current - angle) / PhysicsMath.TwoPi);
		}

		private JointId FinishProviderJoint(JointId id, BodyId bodyA, BodyId bodyB)
		{
			storage.WakeBody(bodyA);
			storage.WakeBody(bodyB);
			return id;
		}
	}
}
