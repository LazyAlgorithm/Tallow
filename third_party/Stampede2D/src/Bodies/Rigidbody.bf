using System;
using Stampede2D.Colliders;
using Stampede2D.Joints;

namespace Stampede2D.Bodies;

// Lightweight engine-style handle to a body. It stores no simulation state; all
// data lives in the PhysicsWorld SoA storage and is reached through BodyId.
public struct Rigidbody
{
	public PhysicsWorld world;
	public BodyId id;

	public this(PhysicsWorld world, BodyId id)
	{
		this.world = world;
		this.id = id;
	}

	public bool IsValid => world != null && world.IsBodyValid(id);

	public BodyId bodyId => id;

	public Vector2D position
	{
		get
		{
			Vector2D result;
			if (world != null && world.TryGetPosition(id, out result))
				return result;
			return .Zero;
		}
		set
		{
			if (world != null)
				world.SetPosition(id, value);
		}
	}

	public float rotation
	{
		get
		{
			float result;
			if (world != null && world.TryGetRotation(id, out result))
				return result;
			return 0.0f;
		}
		set
		{
			if (world != null)
				world.SetRotation(id, value);
		}
	}

	public Vector2D velocity
	{
		get
		{
			Vector2D result;
			if (world != null && world.TryGetVelocity(id, out result))
				return result;
			return .Zero;
		}
		set
		{
			if (world != null)
				world.SetVelocity(id, value);
		}
	}

	public float angularVelocity
	{
		get
		{
			float result;
			if (world != null && world.TryGetAngularVelocity(id, out result))
				return result;
			return 0.0f;
		}
		set
		{
			if (world != null)
				world.SetAngularVelocity(id, value);
		}
	}

	public float mass
	{
		get
		{
			float result;
			if (world != null && world.TryGetMass(id, out result))
				return result;
			return 0.0f;
		}
		set
		{
			if (world != null)
				world.SetMass(id, value);
		}
	}

	// True while the body derives its total mass from the attached shapes'
	// area * density. Assigning mass (the property above) switches it off.
	public bool usesDensityMass
	{
		get
		{
			MassMode mode;
			if (world != null && world.TryGetMassMode(id, out mode))
				return mode == .Density;
			return false;
		}
	}

	// Switches the body to density-derived mass and recalculates its mass,
	// center of mass and inertia from the attached shapes.
	public void SetMassFromDensity()
	{
		if (world != null)
			world.SetMassFromDensity(id);
	}

	// Compound rotational inertia about the body origin.
	public float inertia
	{
		get
		{
			float result;
			if (world != null && world.TryGetInertia(id, out result))
				return result;
			return 0.0f;
		}
	}

	// Compound body-local center of mass.
	public Vector2D centerOfMass
	{
		get
		{
			Vector2D result;
			if (world != null && world.TryGetCenterOfMass(id, out result))
				return result;
			return .Zero;
		}
	}

	// Explicit mass, centre of mass and inertia; authoritative until SetMassFromDensity.
	public void SetMassProperties(float mass, Vector2D centreOfMass, float inertia)
	{
		if (world != null)
			world.SetMassProperties(id, mass, centreOfMass, inertia);
	}

	public void SetMass(float value)
	{
		mass = value;
	}

	public void SetCentreOfMass(Vector2D centreOfMass)
	{
		if (world != null)
			world.SetCentreOfMass(id, centreOfMass);
	}

	public void SetAdditionalMass(float additionalMass)
	{
		if (world != null)
			world.SetAdditionalMass(id, additionalMass);
	}

	public float GetInertia() => inertia;

	public void SetGravityScale(float value)
	{
		gravityScale = value;
	}

	public void SetLinearDamping(float value)
	{
		linearDamping = value;
	}

	public void SetAngularDamping(float value)
	{
		angularDamping = value;
	}

	public void SetFreezeRotation(bool value)
	{
		freezeRotation = value;
	}

	public void SetPositionLocks(bool lockX, bool lockY)
	{
		if (world != null)
			world.SetPositionLocks(id, lockX, lockY);
	}

	// 0 disables a cap (default).
	public void SetSpeedLimits(float maxLinearSpeed, float maxAngularSpeed)
	{
		if (world != null)
			world.SetSpeedLimits(id, maxLinearSpeed, maxAngularSpeed);
	}

	public Vector2D GetVelocityAtPoint(Vector2D worldPoint)
	{
		Vector2D result = .Zero;
		if (world != null)
			world.TryGetVelocityAtPoint(id, worldPoint, out result);
		return result;
	}

	public float gravityScale
	{
		get
		{
			float result;
			if (world != null && world.TryGetGravityScale(id, out result))
				return result;
			return 1.0f;
		}
		set
		{
			if (world != null)
				world.SetGravityScale(id, value);
		}
	}

	// Alias for gravityScale: this body's multiplier on the world gravity vector.
	// Zero makes the body weightless; negative values flip it.
	public float gravityMultiplier
	{
		get
		{
			return gravityScale;
		}
		set
		{
			gravityScale = value;
		}
	}

	public float linearDamping
	{
		get
		{
			float result;
			if (world != null && world.TryGetLinearDamping(id, out result))
				return result;
			return 0.0f;
		}
		set
		{
			if (world != null)
				world.SetLinearDamping(id, value);
		}
	}

	public float angularDamping
	{
		get
		{
			float result;
			if (world != null && world.TryGetAngularDamping(id, out result))
				return result;
			return 0.0f;
		}
		set
		{
			if (world != null)
				world.SetAngularDamping(id, value);
		}
	}

	public BodyMotion motion
	{
		get
		{
			BodyMotion result = .Static;
			if (world != null)
				world.TryGetMotion(id, out result);
			return result;
		}
		set
		{
			if (world != null)
				world.SetMotion(id, value);
		}
	}

	public void SetKinematicTarget(Vector2D position, float rotation, int32 ticks = 1)
	{
		if (world != null)
			world.SetKinematicTarget(id, position, rotation, ticks);
	}

	public void SetStepTarget(Vector2D position, float rotation)
	{
		if (world != null)
			world.SetStepTarget(id, position, rotation);
	}

	public bool isStatic
	{
		get => world != null && world.IsStatic(id);
		set
		{
			if (world != null)
				world.SetStatic(id, value);
		}
	}

	public bool freezeRotation
	{
		get => world != null && world.IsRotationFrozen(id);
		set
		{
			if (world != null)
				world.SetFreezeRotation(id, value);
		}
	}

	// Rest on a kinematic platform as if it were still ground (see PlatformSnap.bf).
	public bool snapToPlatform
	{
		get => world != null && world.IsSnapToPlatform(id);
		set
		{
			if (world != null)
				world.SetSnapToPlatform(id, value);
		}
	}

	public int shapeCount => world != null ? world.GetShapeCount(id) : 0;

	public AABB GetAABB()
	{
		if (world != null)
			return world.GetBodyAABB(id);
		return .(.Zero, .Zero);
	}

	public void SetCircleShape(float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, float density = 1.0f)
	{
		if (world != null)
			world.SetCircleShape(id, radius, restitution, friction, offset, density);
	}

	public void SetBoxShape(float width, float height, float restitution = 0.5f, float friction = 0.4f, Vector2D offset = .Zero, float density = 1.0f)
	{
		if (world != null)
			world.SetBoxShape(id, width, height, restitution, friction, offset, density);
	}

	public ShapeId AddCircleShape(float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		if (world != null)
			return world.AddCircleShape(id, radius, restitution, friction, offset, filter, density);
		return ShapeId.Invalid;
	}

	public ShapeId AddBoxShape(float width, float height, float restitution = 0.5f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		if (world != null)
			return world.AddBoxShape(id, width, height, restitution, friction, offset, filter, density);
		return ShapeId.Invalid;
	}

	public ShapeId AddCapsuleShape(float halfLength, float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		if (world != null)
			return world.AddCapsuleShape(id, halfLength, radius, restitution, friction, offset, filter, density);
		return ShapeId.Invalid;
	}

	public ShapeId AddPolygonShape(PolygonShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		if (world != null)
			return world.AddPolygonShape(id, shape, filter, density);
		return ShapeId.Invalid;
	}

	public ShapeId AddPolygonShape(Span<Vector2D> vertices, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		if (world != null)
			return world.AddPolygonShape(id, vertices, restitution, friction, filter, density);
		return ShapeId.Invalid;
	}

	public ShapeId AddSegmentShape(Vector2D p1, Vector2D p2, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f, bool isTwoSided = false)
	{
		if (world != null)
			return world.AddSegmentShape(id, p1, p2, restitution, friction, filter, density, isTwoSided);
		return ShapeId.Invalid;
	}

	public ShapeId AddChainShape(Span<Vector2D> vertices, bool loop = false, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f, bool isTwoSided = false)
	{
		if (world != null)
			return world.AddChainShape(id, vertices, loop, restitution, friction, filter, density, isTwoSided);
		return ShapeId.Invalid;
	}

	public bool RemoveShape(ShapeId shapeId)
	{
		return world != null && world.RemoveShape(shapeId);
	}

	// Distance joint from this body to another body, anchored at two world points.
	public JointId AddDistanceJoint(Rigidbody other, Vector2D worldAnchorA, Vector2D worldAnchorB, float length = -1.0f, bool collideConnected = false)
	{
		if (world != null)
			return world.AddDistanceJoint(id, other.id, worldAnchorA, worldAnchorB, length, collideConnected);
		return JointId.Invalid;
	}

	// Distance joint from this body's center to a fixed world point.
	public JointId AddDistanceJointToWorld(Vector2D worldAnchor, float length = -1.0f, bool collideConnected = false)
	{
		if (world != null)
			return world.AddDistanceJoint(id, worldAnchor, length, collideConnected);
		return JointId.Invalid;
	}

	public JointId AddSpringJoint(Rigidbody other, Vector2D worldAnchorA, Vector2D worldAnchorB, float restLength, float frequency, float dampingRatio, bool collideConnected = false)
	{
		if (world != null)
			return world.AddSpringJoint(id, other.id, worldAnchorA, worldAnchorB, restLength, frequency, dampingRatio, collideConnected);
		return JointId.Invalid;
	}

	public JointId AddSpringJointToWorld(Vector2D worldAnchor, float restLength, float frequency, float dampingRatio, bool collideConnected = false)
	{
		if (world != null)
			return world.AddSpringJoint(id, worldAnchor, restLength, frequency, dampingRatio, collideConnected);
		return JointId.Invalid;
	}

	// Revolute hinge from this body to another, sharing one world anchor.
	public JointId AddRevoluteJoint(Rigidbody other, Vector2D worldAnchor, bool collideConnected = false)
	{
		if (world != null)
			return world.AddRevoluteJoint(id, other.id, worldAnchor, collideConnected);
		return JointId.Invalid;
	}

	// Revolute hinge pinned to a fixed world point.
	public JointId AddRevoluteJointToWorld(Vector2D worldAnchor, bool collideConnected = false)
	{
		if (world != null)
			return world.AddRevoluteJoint(id, worldAnchor, collideConnected);
		return JointId.Invalid;
	}

	// Slider between this body and another, sharing one world anchor.
	public JointId AddPrismaticJoint(Rigidbody other, Vector2D worldAnchor, Vector2D worldAxis, bool collideConnected = false)
	{
		if (world != null)
			return world.AddPrismaticJoint(id, other.id, worldAnchor, worldAxis, collideConnected);
		return JointId.Invalid;
	}

	// Slider pinned to a fixed world anchor.
	public JointId AddPrismaticJointToWorld(Vector2D worldAnchor, Vector2D worldAxis)
	{
		if (world != null)
			return world.AddPrismaticJoint(id, worldAnchor, worldAxis);
		return JointId.Invalid;
	}

	// Wheel joint between this body (chassis) and a wheel body.
	public JointId AddWheelJoint(Rigidbody other, Vector2D worldAnchor, Vector2D worldAxis, bool collideConnected = false)
	{
		if (world != null)
			return world.AddWheelJoint(id, other.id, worldAnchor, worldAxis, collideConnected);
		return JointId.Invalid;
	}

	// Wheel joint between this body and a fixed world anchor.
	public JointId AddWheelJointToWorld(Vector2D worldAnchor, Vector2D worldAxis)
	{
		if (world != null)
			return world.AddWheelJoint(id, worldAnchor, worldAxis);
		return JointId.Invalid;
	}

	// Rigid weld between this body and another, sharing one world anchor.
	public JointId AddWeldJoint(Rigidbody other, Vector2D worldAnchor, bool collideConnected = false)
	{
		if (world != null)
			return world.AddWeldJoint(id, other.id, worldAnchor, collideConnected);
		return JointId.Invalid;
	}

	// Rigid weld pinning this body to a fixed world point.
	public JointId AddWeldJointToWorld(Vector2D worldAnchor)
	{
		if (world != null)
			return world.AddWeldJoint(id, worldAnchor);
		return JointId.Invalid;
	}

	// Relative velocity damper between this body and another, sharing one world
	// anchor; maxForce/maxTorque cap each linear row and the angular row.
	public JointId AddFrictionJoint(Rigidbody other, Vector2D worldAnchor, float maxForce, float maxTorque, bool collideConnected = false)
	{
		if (world != null)
			return world.AddFrictionJoint(id, other.id, worldAnchor, maxForce, maxTorque, collideConnected);
		return JointId.Invalid;
	}

	// Relative velocity damper between this body and a fixed world point.
	public JointId AddFrictionJointToWorld(Vector2D worldAnchor, float maxForce, float maxTorque)
	{
		if (world != null)
			return world.AddFrictionJoint(id, worldAnchor, maxForce, maxTorque);
		return JointId.Invalid;
	}

	// Box2D-style motor joint driving the other body toward this body's origin
	// plus linearOffset (this body's local frame) and the requested relative
	// angle.
	public JointId AddMotorJoint(Rigidbody other, Vector2D linearOffset, float angularOffset, float maxForce = 1.0f, float maxTorque = 1.0f)
	{
		if (world != null)
			return world.AddMotorJoint(id, other.id, linearOffset, angularOffset, maxForce, maxTorque);
		return JointId.Invalid;
	}

	// Drag joint pulling this body towards a world target.
	public JointId AddMouseJoint(Vector2D target, float maxForce = 1000.0f, float frequency = 5.0f, float dampingRatio = 0.7f)
	{
		if (world != null)
			return world.AddMouseJoint(id, target, maxForce, frequency, dampingRatio);
		return JointId.Invalid;
	}

	// Pulley joint between this body and another. Each body anchor is pulled
	// toward its own fixed ground anchor; ratio > 1 gives the other body the
	// mechanical advantage.
	public JointId AddPulleyJoint(Rigidbody other, Vector2D groundAnchorA, Vector2D groundAnchorB,
		Vector2D worldAnchorA, Vector2D worldAnchorB, float ratio = 1.0f, bool collideConnected = false)
	{
		if (world != null)
			return world.AddPulleyJoint(id, other.id, groundAnchorA, groundAnchorB, worldAnchorA, worldAnchorB, ratio, collideConnected);
		return JointId.Invalid;
	}

	// Soft angular spring between this body and another.
	public JointId AddDampedRotarySpring(Rigidbody other, float restAngle, float frequency, float dampingRatio, bool collideConnected = false)
	{
		if (world != null)
			return world.AddDampedRotarySpring(id, other.id, restAngle, frequency, dampingRatio, collideConnected);
		return JointId.Invalid;
	}

	// Soft angular spring between this body and the fixed world orientation.
	public JointId AddDampedRotarySpringToWorld(float restAngle, float frequency, float dampingRatio)
	{
		if (world != null)
			return world.AddDampedRotarySpring(id, restAngle, frequency, dampingRatio);
		return JointId.Invalid;
	}

	// Angle-range limit between this body and another, without anchoring.
	public JointId AddRotaryLimit(Rigidbody other, float lowerAngle, float upperAngle, bool collideConnected = false)
	{
		if (world != null)
			return world.AddRotaryLimit(id, other.id, lowerAngle, upperAngle, collideConnected);
		return JointId.Invalid;
	}

	// Angle-range limit between this body and the fixed world orientation.
	public JointId AddRotaryLimitToWorld(float lowerAngle, float upperAngle)
	{
		if (world != null)
			return world.AddRotaryLimit(id, lowerAngle, upperAngle);
		return JointId.Invalid;
	}

	// Constant relative angular velocity between this body and another.
	public JointId AddSimpleMotor(Rigidbody other, float motorSpeed, float maxMotorTorque, bool collideConnected = false)
	{
		if (world != null)
			return world.AddSimpleMotor(id, other.id, motorSpeed, maxMotorTorque, collideConnected);
		return JointId.Invalid;
	}

	// Constant angular velocity of this body relative to the fixed world.
	public JointId AddSimpleMotorToWorld(float motorSpeed, float maxMotorTorque)
	{
		if (world != null)
			return world.AddSimpleMotor(id, motorSpeed, maxMotorTorque);
		return JointId.Invalid;
	}

	public bool SetShapeSensor(ShapeId shapeId, bool isSensor)
	{
		return world != null && world.SetShapeSensor(shapeId, isSensor);
	}

	public bool SetShapeFriction(ShapeId shapeId, float value) => world != null && world.SetShapeFriction(shapeId, value);

	// Sets every collider of this body.
	public bool SetFriction(float value) => world != null && world.SetBodyFriction(id, value);

	public bool SetShapeRestitution(ShapeId shapeId, float value) => world != null && world.SetShapeRestitution(shapeId, value);

	// Sets every collider of this body.
	public bool SetRestitution(float value) => world != null && world.SetBodyRestitution(id, value);

	public bool SetShapeCollisionFilter(ShapeId shapeId, CollisionFilter filter) => world != null && world.SetShapeCollisionFilter(shapeId, filter);

	// Sets every collider of this body.
	public bool SetCollisionFilter(CollisionFilter filter) => world != null && world.SetBodyCollisionFilter(id, filter);

	public bool SetShapeFrictionCombine(ShapeId shapeId, CombineRule rule) => world != null && world.SetShapeFrictionCombine(shapeId, rule);

	// Sets every collider of this body.
	public bool SetFrictionCombine(CombineRule rule) => world != null && world.SetBodyFrictionCombine(id, rule);

	public bool SetShapeRestitutionCombine(ShapeId shapeId, CombineRule rule) => world != null && world.SetShapeRestitutionCombine(shapeId, rule);

	// Sets every collider of this body.
	public bool SetRestitutionCombine(CombineRule rule) => world != null && world.SetBodyRestitutionCombine(id, rule);

	public bool SetSensor(bool isSensor) => world != null && world.SetBodySensor(id, isSensor);

	// Per-shape mass density. The change is queued and applied on the next step,
	// where the owning body's mass properties are recalculated.
	public bool SetShapeDensity(ShapeId shapeId, float density)
	{
		return world != null && world.SetShapeDensity(shapeId, density);
	}

	public bool TryGetShapeDensity(ShapeId shapeId, out float density)
	{
		if (world != null)
			return world.TryGetShapeDensity(shapeId, out density);

		density = 1.0f;
		return false;
	}

	public void ApplyForce(Vector2D force)
	{
		if (world != null)
			world.ApplyForce(id, force);
	}

	public void ApplyTorque(float torque)
	{
		if (world != null)
			world.ApplyTorque(id, torque);
	}

	public void ApplyForceAtPoint(Vector2D force, Vector2D worldPoint)
	{
		if (world != null)
			world.ApplyForceAtPoint(id, force, worldPoint);
	}

	public void ApplyImpulse(Vector2D impulse)
	{
		if (world != null)
			world.ApplyImpulse(id, impulse);
	}

	public void ApplyImpulseAtPoint(Vector2D impulse, Vector2D worldPoint)
	{
		if (world != null)
			world.ApplyImpulseAtPoint(id, impulse, worldPoint);
	}

	public void ApplyAngularImpulse(float angularImpulse)
	{
		if (world != null)
			world.ApplyAngularImpulse(id, angularImpulse);
	}

	public void Wake()
	{
		if (world != null)
			world.WakeBody(id);
	}

	public void Sleep()
	{
		if (world != null)
			world.SleepBody(id);
	}

	public void SetAllowSleep(bool allowSleep)
	{
		if (world != null)
			world.SetAllowSleep(id, allowSleep);
	}

	// 0 = default for each value.
	public void SetSleepThresholds(float linearSpeed, float angularSpeed, float timeToSleep)
	{
		if (world != null)
			world.SetSleepThresholds(id, linearSpeed, angularSpeed, timeToSleep);
	}

	public bool IsSleeping => world != null && world.IsBodySleeping(id);

	public void ClearForces()
	{
		if (world != null)
			world.ClearForces(id);
	}

	public bool TryGetRenderTransform(float alpha, out Vector2D outPos, out float outRotation)
	{
		if (world != null)
			return world.TryGetRenderTransform(id, alpha, out outPos, out outRotation);

		outPos = .Zero;
		outRotation = 0.0f;
		return false;
	}

	public bool GetInterpolatedPose(float alpha, out BodyTransform pose)
	{
		if (world != null)
			return world.GetInterpolatedPose(id, alpha, out pose);

		pose = default;
		return false;
	}

	public void Destroy()
	{
		if (world != null)
			world.DestroyBody(id);
	}
}
