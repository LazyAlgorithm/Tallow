using System;

namespace Tallow;

/// Planar backend boundary: metres, seconds, XY, positive radians from +X to +Y.
/// Handles belong to exactly one world and are invalid after destruction/scene stop.
/// No Transform writes or managed callbacks here; ECS authoring is added by D3b/c.
[CRepr]
struct PhysicsPose2D
{
	public Vector2 position;
	public float angle;
}

enum PhysicsShape2D : int32 { Box, Circle }

[CRepr]
struct PhysicsBodyDesc2D
{
	public PhysicsPose2D pose;
	public Vector2 halfExtents = .(0.5f, 0.5f);
	public float radius = 0.5f;
	public PhysicsMotion motion = .Static;
	public PhysicsShape2D shape = .Box;
	public int32 sensor;
}

/// Only the planar world can be made by a planar provider. The inherited 3D factory is unavailable.
abstract class PhysicsBackend2D : PhysicsBackend
{
	public override PhysicsDimension Dimension => .Two;
	public override ModuleKind Kind => .Physics2D;
	// 3D component capabilities never describe planar support.
	public override PhysicsFeatures Features => .None;
	public override PhysicsBackendWorld CreateWorld(PhysicsWorldSettings settings) => null;
	public abstract PhysicsWorld2D CreateWorld2D();
}

abstract class PhysicsWorld2D
{
	public abstract PhysicsBackend2D BackendProvider { get; }
	/// Zero is invalid. IDs are not reused during the world's lifetime.
	public abstract uint32 CreateBody(PhysicsBodyDesc2D desc);
	public abstract bool DestroyBody(uint32 body);
	public abstract bool GetPose(uint32 body, out PhysicsPose2D pose);
	public abstract bool SetPose(uint32 body, PhysicsPose2D pose);
	public abstract bool SetGravity(Vector2 gravity);
	public abstract bool Step(float deltaTime);
	/// Query-only refresh preserves pending insertion/pose flags before a solve.
	public abstract bool PrepareQueries();
	/// Post-solve only: refresh followers' contacts without integrating a second time.
	public abstract bool RefreshContacts();
	/// Current overlap/contact state, consumed after fixed steps; no gameplay dispatch.
	public abstract bool PairTouching(uint32 a, uint32 b, bool sensor);
	/// Closest nonsensor hit. Direction must be normalized; zero means no hit.
	public abstract uint32 Raycast(Vector2 origin, Vector2 direction, float distance, out float hitDistance);
}
