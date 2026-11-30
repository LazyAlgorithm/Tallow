using System;

namespace Tallow;

/// Read-only managed diagnostics for authored planar bodies, colliders and joints,
/// reached by the typed C# handles in Managed/Tallow.API/Physics2DComponents.cs.
/// No provider handle, body id or native pointer crosses the boundary; -1 means the
/// object has no component of that kind.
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
}
