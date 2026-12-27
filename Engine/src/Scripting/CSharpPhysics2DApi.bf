using System;

namespace Tallow;

/// Managed access to authored planar bodies, colliders and joints (diagnostics, body
/// actions), planar ray queries and the shared pose policy, reached by
/// Managed/Tallow.API/Physics2DComponents.cs. No provider handle, body id or native
/// pointer crosses the boundary; -1 from a diagnostic means the object has no
/// component of that kind. Public angles are degrees.
[CSharpExpose]
static class Physics2D
{
	static GameObject Live(uint64 session, uint64 entity) => CSharpRuntime.PhysicsObject(session, entity);

	[CSharpExpose]
	public static int32 RigidbodyValidationError(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Rigidbody2D>()) return -1;
		return (int32)obj.GetComponent<Rigidbody2D>().ValidationError;
	}

	[CSharpExpose]
	public static int32 RigidbodySimulationStatus(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Rigidbody2D>()) return -1;
		return (int32)obj.GetComponent<Rigidbody2D>().SimulationStatus;
	}

	/// PhysicsNetworkSupport2D: 0 no session, 1 not part of the running session (no Network Identity), 2 shared.
	[CSharpExpose]
	public static int32 RigidbodyNetworkSupport(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Rigidbody2D>()) return -1;
		return (int32)obj.GetComponent<Rigidbody2D>().NetworkSupport;
	}

	[CSharpExpose]
	public static int32 ColliderValidationError(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Collider2D>()) return -1;
		return (int32)obj.GetComponent<Collider2D>().ValidationError;
	}

	[CSharpExpose]
	public static int32 ColliderSimulationStatus(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Collider2D>()) return -1;
		return (int32)obj.GetComponent<Collider2D>().SimulationStatus;
	}

	[CSharpExpose]
	public static int32 JointValidationError(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Joint2D>()) return -1;
		return (int32)obj.GetComponent<Joint2D>().ValidationError;
	}

	[CSharpExpose]
	public static int32 JointSimulationStatus(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		if (obj == null || !obj.HasComponent<Joint2D>()) return -1;
		return (int32)obj.GetComponent<Joint2D>().SimulationStatus;
	}

	/// The live planar body bound to this object in the current run, or 0.
	public static uint32 BodyOf(GameObject obj)
	{
		if (obj == null || !obj.HasComponent<Rigidbody2D>() || obj.Scene.Physics2D == null) return 0;
		let binding = obj.Scene.World.Get<PhysicsBodyBinding2D>(obj.Entity);
		if (binding == null || !obj.Scene.Bodies2D.TryResolve(binding.reference, ?)) return 0;
		return binding.reference.body;
	}

	static bool Finite(Vector2 value) => value.x.IsFinite && value.y.IsFinite;

	/// 0 force (N, one tick), 1 impulse (Ns), 2 set velocity (m/s, degrees/s).
	/// Returns None, NotAuthoritative, UnknownBody or Refused (PhysicsActionError2D).
	[CSharpExpose]
	public static int32 BodyAction(uint64 session, uint64 entity, int32 operation, Vector2 value, float angular)
	{
		let obj = Live(session, entity);
		let body = BodyOf(obj);
		if (body == 0) return 2;
		if (obj.Scene.PoseCoordinator.IsPlanarFollower(obj)) return 1;
		if (operation < 0 || operation > 2 || !Finite(value) || !angular.IsFinite) return 3;
		let world = obj.Scene.Physics2D;
		if (operation == 2)
			return world.SetVelocity(body, .() { linear = value, angular = angular * (Math.PI_f / 180.0f) }) ? 0 : 3;
		return world.Push(body, operation, value) ? 0 : 3;
	}

	/// Linear velocity (m/s); zero without a live body.
	[CSharpExpose]
	public static Vector2 LinearVelocity(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		let body = BodyOf(obj);
		PhysicsVelocity2D velocity = default;
		if (body == 0 || !obj.Scene.Physics2D.GetVelocity(body, out velocity)) return .Zero;
		return velocity.linear;
	}

	/// Angular velocity in degrees/s, +X toward +Y positive; zero without a live body.
	[CSharpExpose]
	public static float AngularVelocity(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		let body = BodyOf(obj);
		PhysicsVelocity2D velocity = default;
		if (body == 0 || !obj.Scene.Physics2D.GetVelocity(body, out velocity)) return 0;
		return velocity.angular * (180.0f / Math.PI_f);
	}

	/// Closest solid (nonsensor) planar collider along a ray in world XY. The 3D hit
	/// record is reused with z = 0 and no body id; flags 0 means no hit or bad input.
	[CSharpExpose]
	public static PhysicsQueryHit RaycastDetails(uint64 session, Vector2 origin, Vector2 direction,
		float maxDistance, uint32 layerMask)
	{
		PhysicsQueryHit output = default;
		let scene = CSharpRuntime.PhysicsScene(session);
		if (scene == null || scene.Physics2D == null || !Finite(origin) || !Finite(direction) ||
			!maxDistance.IsFinite || maxDistance <= 0) return output;
		let length = Math.Sqrt(direction.x * direction.x + direction.y * direction.y);
		if (!length.IsFinite || length <= 1.0e-6f) return output;
		let unit = Vector2(direction.x / length, direction.y / length);
		if (!scene.Physics2D.RaycastHit(origin, unit, maxDistance, layerMask, 0, false, let hit)) return output;
		output.flags = (hit.normal.x * hit.normal.x + hit.normal.y * hit.normal.y) > 0.5f ? 3 : 1;
		output.pointX = hit.point.x;
		output.pointY = hit.point.y;
		output.normalX = hit.normal.x;
		output.normalY = hit.normal.y;
		output.distance = hit.distance;
		output.part = (int32)hit.collider;
		output.triangle = -1;
		if (scene.Bodies2D.TryResolve(hit.body, let target))
		{
			let gameObject = scene.World.Get<ObjectLink>(target).gameObject;
			output.entityId = (uint64)gameObject.Id;
			output.flags |= 4;
		}
		return output;
	}

	/// Sets the running scene's planar gravity (m/s^2); the 3D world's is untouched.
	/// False without a live planar world or for a nonfinite value.
	[CSharpExpose]
	public static bool SetGravity(uint64 session, Vector2 gravity)
	{
		let scene = CSharpRuntime.PhysicsScene(session);
		if (scene == null || scene.Physics2D == null || !Finite(gravity)) return false;
		return scene.Physics2D.SetGravity(gravity);
	}

	/// The saved shared pose policy (PhysicsPosePolicy), or -1 for a dead object.
	[CSharpExpose]
	public static int32 PoseOwner(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		return obj == null ? -1 : (int32)obj.Transform.physicsPoseOwner;
	}

	/// Changes the policy; the next fixed tick resolves it.
	[CSharpExpose]
	public static bool SetPoseOwner(uint64 session, uint64 entity, int32 policy)
	{
		let obj = Live(session, entity);
		if (obj == null || policy < 0 || policy > (int32)PhysicsPosePolicy.Physics3D) return false;
		obj.Transform.physicsPoseOwner = (PhysicsPosePolicy)policy;
		return true;
	}

	/// Who drove the object's pose on the last fixed tick (PhysicsPoseSource):
	/// Transform for objects the coordinator does not handle. -1 for a dead object.
	[CSharpExpose]
	public static int32 ResolvedPoseOwner(uint64 session, uint64 entity)
	{
		let obj = Live(session, entity);
		return obj == null ? -1 : (int32)obj.Scene.PoseCoordinator.Source(obj);
	}
}
