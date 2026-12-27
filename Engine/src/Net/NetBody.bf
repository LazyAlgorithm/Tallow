using System;

namespace Tallow;

/// The physics body a networked object moves by: its Rigidbody, or its Rigidbody2D when that one drives the shared
/// pose. Networking goes through this, so replication, prediction and replay treat both alike. A planar body's state
/// uses X and Y of the velocity and Z of the spin; its Z position and tilt are the Transform's.
struct NetBody
{
	GameObject mObject;
	bool mPlanar;

	public this(GameObject object)
	{
		mObject = object;
		mPlanar = Drives2D(object);
	}

	/// The same choice as PhysicsPoseMath.Resolve, from the authored components.
	static bool Drives2D(GameObject object)
	{
		if (!object.HasComponent<Rigidbody2D>())
			return false;
		switch (object.Transform.physicsPoseOwner)
		{
		case .Physics2D: return true;
		case .Auto:
			let body = object.GetComponent<Rigidbody>();
			let collider = object.GetComponent<Collider>();
			return !(body.IsValid && body.enabled && collider != null && collider.Enabled);
		default: return false;
		}
	}

	Rigidbody Spatial => mObject.GetComponent<Rigidbody>();
	uint32 Planar => Physics2D.BodyOf(mObject);
	PhysicsWorld2D World => mObject.Scene.Physics2D;

	/// Whether the object has a body component at all; HasBody says whether it is in the physics world.
	public bool IsValid => mPlanar || Spatial.IsValid;
	public bool IsDynamic
	{
		get
		{
			if (mPlanar)
				return mObject.GetComponent<Rigidbody2D>().Data.bodyType == .Dynamic;
			let body = Spatial;
			return body.IsValid && !body.isKinematic;
		}
	}
	/// Moved by a Rigidbody2D.
	public bool IsPlanar => mPlanar;
	public bool HasBody => mPlanar ? Planar != 0 : Spatial.HasBody;

	public bool IsSleeping
	{
		get
		{
			if (!mPlanar)
				return Spatial.IsSleeping;
			let body = Planar;
			return body != 0 && (World.BodyStatus(body) & 1) != 0;
		}
	}

	public void Sleep()
	{
		if (!mPlanar)
			Spatial.Sleep();
		else if (Planar != 0)
			World.SleepOperation(Planar, 0);
	}

	public BodyState State
	{
		get
		{
			if (!mPlanar)
				return Spatial.State;
			BodyState state = default;
			state.position = mObject.Transform.Position;
			state.rotation = mObject.Transform.Rotation;
			let body = Planar;
			PhysicsPose2D pose = default;
			PhysicsVelocity2D velocity = default;
			if (body == 0 || !World.GetPose(body, out pose) || !World.GetVelocity(body, out velocity))
				return state;
			// Straight from the solver: a Transform under a parent rounds, and lockstep hashes this.
			PhysicsPose merged = default;
			if (PhysicsPoseMath.Capture(.() { position = state.position, rotation = state.rotation, localScale = .One }, true, pose.angle, let snapshot) == .None &&
				PhysicsPoseMath.Merge(snapshot, .Physics2D, pose, default, out merged) == .None)
			{
				state.position = merged.position;
				state.rotation = merged.rotation;
			}
			state.linearVelocity = .(velocity.linear.x, velocity.linear.y, 0);
			state.angularVelocity = .(0, 0, velocity.angular);
			return state;
		}
	}

	/// Puts the body, and its Transform, in a state (waking it).
	public void SetState(BodyState state)
	{
		if (!mPlanar)
		{
			Spatial.SetState(state);
			return;
		}
		let transform = mObject.Transform;
		transform.SetPositionAndRotation(state.position, state.rotation);
		let body = Planar;
		PhysicsPose2D now = default;
		PhysicsPoseSnapshot snapshot = default;
		if (body == 0 || !World.GetPose(body, out now) ||
			PhysicsPoseMath.Capture(.() { position = state.position, rotation = state.rotation, localScale = .One }, true, now.angle, out snapshot) != .None ||
			!World.SetPose(body, .() { position = .(state.position.x, state.position.y), angle = snapshot.angle }))
			return; // The coordinator sees the Transform change and tries again before the next step.
		if (!IsDynamic)
			return; // Left to the coordinator too, which wakes what a moved platform carried.
		World.SetVelocity(body, .() { linear = .(state.linearVelocity.x, state.linearVelocity.y), angular = state.angularVelocity.z });
		mObject.Scene.PoseCoordinator.AcknowledgePlanar(mObject);
		mObject.Scene.Bodies2D.Teleports++;
	}
}
