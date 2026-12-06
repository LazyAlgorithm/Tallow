using System;
using Stampede2D;
using Stampede2D.Bodies;
using Stampede2D.Colliders;

namespace Tallow;

/// Live edits. Upstream setters only report bad input, so everything is validated first;
/// equal values return early to preserve sleep. None of these clears events or queries.
extension Stampede2DPhysicsWorld
{
	public override bool SetColliderMass(uint32 body, uint32 collider, float mass)
	{
		if (!TryCollider(body, collider, let found, var c) || !Positive(mass)) return false;
		// The hidden disc is not a collider to the caller; SetMass owns its mass.
		return c.reserved || ApplyMass(found, (.)collider, mass);
	}

	public override bool SetMass(uint32 body, float mass)
	{
		let found = Find(body);
		return found != null && ApplyMass(found, 0, mass);
	}

	bool ApplyMass(Body body, int index, float mass)
	{
		var c = body.colliders[index];
		if (!ValidMass(mass, c.area, c.reach)) return false;
		if (c.mass == mass) return true;
		double total = mass;
		for (int i < body.colliders.Count)
			if (i != index) total += body.colliders[i].mass;
		if (!(total <= float.MaxValue)) return false;
		if (c.area > 0 && !mWorld.SetShapeDensity(c.shape, mass / c.area)) return false;
		c.mass = mass;
		body.colliders[index] = c;
		if (c.area == 0) UpdateChainMass(body);
		return true;
	}

	public override bool SetColliderFriction(uint32 body, uint32 collider, float coefficient)
	{
		if (!TryCollider(body, collider, let found, var c) || !NonNegative(coefficient)) return false;
		if (c.friction == coefficient) return true;
		if (!mWorld.SetShapeFriction(c.shape, coefficient)) return false;
		c.friction = coefficient;
		return Store(found, collider, c);
	}

	public override bool SetColliderRestitution(uint32 body, uint32 collider, float coefficient)
	{
		if (!TryCollider(body, collider, let found, var c) || !(coefficient >= 0 && coefficient <= 1)) return false;
		if (c.restitution == coefficient) return true;
		if (!mWorld.SetShapeRestitution(c.shape, coefficient)) return false;
		c.restitution = coefficient;
		return Store(found, collider, c);
	}

	public override bool SetColliderFrictionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule)
	{
		CombineRule engine = .Average;
		if (!TryCollider(body, collider, let found, var c) || !TryCombine(rule, ref engine)) return false;
		if (c.frictionCombine == engine) return true;
		if (!mWorld.SetShapeFrictionCombine(c.shape, engine)) return false;
		c.frictionCombine = engine;
		return Store(found, collider, c);
	}

	public override bool SetColliderRestitutionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule)
	{
		CombineRule engine = .Average;
		if (!TryCollider(body, collider, let found, var c) || !TryCombine(rule, ref engine)) return false;
		if (c.restitutionCombine == engine) return true;
		if (!mWorld.SetShapeRestitutionCombine(c.shape, engine)) return false;
		c.restitutionCombine = engine;
		return Store(found, collider, c);
	}

	public override bool SetColliderFilter(uint32 body, uint32 collider, uint32 membership, uint32 mask)
	{
		if (!TryCollider(body, collider, let found, var c)) return false;
		if (c.reserved || (c.membership == membership && c.mask == mask)) return true;
		// Peers lost by the edit are found before it, gained ones after (in Store).
		WakeContacts(found);
		WakeSleepingContacts(found);
		if (!mWorld.SetShapeCollisionFilter(c.shape, Filter(membership, mask))) return false;
		c.membership = membership;
		c.mask = mask;
		WakeSleepingContacts(found);
		return Store(found, collider, c);
	}

	public override bool SetColliderSensor(uint32 body, uint32 collider, bool enabled)
	{
		if (!TryCollider(body, collider, let found, var c)) return false;
		if (c.reserved || c.sensor == enabled) return true;
		WakeContacts(found);
		if (!mWorld.SetShapeSensor(c.shape, enabled)) return false;
		c.sensor = enabled;
		return Store(found, collider, c);
	}

	// Body-level material and filter edits address the creation collider only.
	public override bool SetCollisionFilter(uint32 body, uint32 membership, uint32 mask) => SetColliderFilter(body, 0, membership, mask);
	public override bool SetSensor(uint32 body, bool enabled) => SetColliderSensor(body, 0, enabled);
	public override bool SetFriction(uint32 body, float coefficient) => SetColliderFriction(body, 0, coefficient);
	public override bool SetRestitution(uint32 body, float coefficient) => SetColliderRestitution(body, 0, coefficient);
	public override bool SetFrictionCombine(uint32 body, PhysicsMaterialCombine rule) => SetColliderFrictionCombine(body, 0, rule);
	public override bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine rule) => SetColliderRestitutionCombine(body, 0, rule);

	public override bool SetGravityScale(uint32 body, float scale)
	{
		let found = Find(body);
		float current = 0;
		if (found == null || !Finite(scale) || !mWorld.TryGetGravityScale(found.id, out current)) return false;
		if (current != scale) mWorld.SetGravityScale(found.id, scale);
		return true;
	}

	public override bool SetLinearDamping(uint32 body, float coefficient)
	{
		let found = Find(body);
		float current = 0;
		if (found == null || !NonNegative(coefficient) || !mWorld.TryGetLinearDamping(found.id, out current)) return false;
		if (current != coefficient) mWorld.SetLinearDamping(found.id, coefficient);
		return true;
	}

	public override bool SetAngularDamping(uint32 body, float coefficient)
	{
		let found = Find(body);
		float current = 0;
		if (found == null || !NonNegative(coefficient) || !mWorld.TryGetAngularDamping(found.id, out current)) return false;
		if (current != coefficient) mWorld.SetAngularDamping(found.id, coefficient);
		return true;
	}

	public override bool SetContinuous(uint32 body, bool enabled)
	{
		let found = Find(body);
		if (found == null) return false;
		if (mWorld.IsContinuous(found.id) == enabled) return true;
		if (!mWorld.SetContinuous(found.id, enabled)) return false;
		return mWorld.WakeBody(found.id);
	}

	public override bool SetFreezeRotation(uint32 body, bool enabled)
	{
		let found = Find(body);
		if (found == null) return false;
		// Upstream drops the sleeping flag even for an unchanged value.
		if (mWorld.IsRotationFrozen(found.id) == enabled) return true;
		mWorld.SetFreezeRotation(found.id, enabled);
		// Upstream keeps the stored spin; the contract clears it.
		if (enabled && IsMotion(found, .Dynamic)) mWorld.SetAngularVelocity(found.id, 0);
		return true;
	}

	public override bool SetAllowSleep(uint32 body, bool enabled)
	{
		let found = Find(body);
		if (found == null) return false;
		mWorld.SetAllowSleep(found.id, enabled);
		return true;
	}

	public override bool SetMotion(uint32 body, PhysicsMotion motion)
	{
		let found = Find(body);
		BodyMotion engine;
		switch (motion)
		{
		case .Static: engine = .Static;
		case .Kinematic: engine = .Kinematic;
		case .Dynamic: engine = .Dynamic;
		default: return false;
		}
		if (found == null) return false;
		if (IsMotion(found, engine)) return true;
		mWorld.SetMotion(found.id, engine);
		mInsertPending = true;
		return true;
	}

	public override int32 BodyStatus(uint32 body)
	{
		let found = Find(body);
		BodyStatus2D status = 0;
		if (found == null || !mWorld.TryGetBodyStatus(found.id, out status)) return -1;
		int32 bits = 0;
		if (status.HasFlag(.Sleeping)) bits |= 1;
		if (status.HasFlag(.Continuous)) bits |= 2;
		if (status.HasFlag(.Dynamic)) bits |= 4;
		if (status.HasFlag(.Kinematic)) bits |= 8;
		if (status.HasFlag(.Static)) bits |= 16;
		return bits;
	}

	public override bool GetVelocity(uint32 body, out PhysicsVelocity2D velocity)
	{
		velocity = default;
		let found = Find(body);
		Vector2D linear = default;
		float angular = 0;
		if (found == null || !mWorld.TryGetVelocity(found.id, out linear) ||
			!mWorld.TryGetAngularVelocity(found.id, out angular)) return false;
		velocity.linear = .(linear.x, linear.y);
		velocity.angular = angular;
		return true;
	}

	public override bool SetVelocity(uint32 body, PhysicsVelocity2D velocity)
	{
		let found = Find(body);
		if (found == null || !IsMotion(found, .Dynamic) || !Finite(velocity.linear) || !Finite(velocity.angular)) return false;
		mWorld.SetVelocity(found.id, ToStampede(velocity.linear));
		mWorld.SetAngularVelocity(found.id, mWorld.IsRotationFrozen(found.id) ? 0 : velocity.angular);
		return true;
	}

	/// 0 force, 1 impulse, 2 torque (value.x), 3 angular impulse (value.x).
	public override bool Push(uint32 body, int32 operation, Vector2 value)
	{
		let found = Find(body);
		if (found == null || !IsMotion(found, .Dynamic) || !Finite(value)) return false;
		switch (operation)
		{
		case 0: mWorld.ApplyForce(found.id, ToStampede(value));
		case 1: mWorld.ApplyImpulse(found.id, ToStampede(value));
		case 2: mWorld.ApplyTorque(found.id, value.x);
		case 3: mWorld.ApplyAngularImpulse(found.id, value.x);
		default: return false;
		}
		return true;
	}

	/// 0 force, 1 impulse, applied at a world point about the current centre of mass.
	public override bool PushAtPoint(uint32 body, int32 operation, Vector2 value, Vector2 worldPoint)
	{
		let found = Find(body);
		if (found == null || !IsMotion(found, .Dynamic) || (operation != 0 && operation != 1) ||
			!Finite(value) || !Finite(worldPoint)) return false;
		Vector2D position = default, local = default;
		float angle = 0;
		if (!mWorld.TryGetPosition(found.id, out position) || !mWorld.TryGetRotation(found.id, out angle) ||
			!mWorld.TryGetCenterOfMass(found.id, out local)) return false;
		let com = position + local.Rotate(angle);
		let rx = worldPoint.x - com.x, ry = worldPoint.y - com.y;
		let a = rx * value.y, b = ry * value.x;
		if (!Finite(rx) || !Finite(ry) || !Finite(a) || !Finite(b) || !Finite(a - b)) return false;
		if (operation == 0) mWorld.ApplyForceAtPoint(found.id, ToStampede(value), ToStampede(worldPoint));
		else mWorld.ApplyImpulseAtPoint(found.id, ToStampede(value), ToStampede(worldPoint));
		return true;
	}

	/// 0 sleep (false when refused), 1 wake, 2 is sleeping. Dynamic bodies only.
	public override bool SleepOperation(uint32 body, int32 operation)
	{
		let found = Find(body);
		if (found == null || !IsMotion(found, .Dynamic)) return false;
		switch (operation)
		{
		case 0:
			mWorld.SleepBody(found.id);
			return mWorld.IsBodySleeping(found.id);
		case 1: return mWorld.WakeBody(found.id);
		case 2: return mWorld.IsBodySleeping(found.id);
		default: return false;
		}
	}

	public override bool WakeBody(uint32 body)
	{
		let found = Find(body);
		return found != null && mWorld.WakeBody(found.id);
	}

	/// Also serves as the step target: Stampede holds it until replaced.
	public override bool SetKinematicTarget(uint32 body, PhysicsPose2D pose)
	{
		let found = Find(body);
		if (found == null || !IsMotion(found, .Kinematic) || !Finite(pose.position) || !Finite(pose.angle)) return false;
		mWorld.SetKinematicTarget(found.id, ToStampede(pose.position), pose.angle);
		return true;
	}

	bool IsMotion(Body body, BodyMotion motion) => mWorld.TryGetMotion(body.id, let current) && current == motion;

	bool TryCollider(uint32 token, uint32 index, out Body body, out Collider collider)
	{
		collider = default;
		body = Find(token);
		if (body == null || index >= (uint32)body.colliders.Count) return false;
		collider = body.colliders[(int)index];
		return true;
	}

	static bool TryCombine(PhysicsMaterialCombine rule, ref CombineRule engine)
	{
		switch (rule)
		{
		case .Average: engine = .Average;
		case .Minimum: engine = .Minimum;
		case .Multiply: engine = .Multiply;
		case .Maximum: engine = .Maximum;
		default: return false;
		}
		return true;
	}

	/// Records an applied shape edit and wakes the bodies resting against it
	/// (upstream wakes only the owner, which does nothing for a static floor).
	bool Store(Body body, uint32 index, Collider collider)
	{
		body.colliders[(int)index] = collider;
		WakeContacts(body);
		return true;
	}

	void WakeContacts(Body body)
	{
		let token = mWorld.GetBodyToken(body.id);
		let total = mWorld.ProbeBodyContacts(token, default(Span<uint32>));
		if (total <= 0) return;
		let peers = new uint32[total];
		defer delete peers;
		let count = Math.Min(mWorld.ProbeBodyContacts(token, Span<uint32>(peers)), total);
		for (int i < count)
			if (let peer = Find(peers[i])) mWorld.WakeBody(peer.id);
	}
}
