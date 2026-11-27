using System;

namespace Tallow;

class Rapier2DPhysicsBackend : PhysicsBackend2D
{
	public override StringView Id => "Rapier2D";
	public override StringView DisplayName => "Rapier2D";
	public override int32 IntegrationVersion => 1;
	public override StringView LibraryVersion => "Rapier 0.36.1+c.0 (C bindings, serial)";
	public override bool Available => Rapier2DNative.tn_physics2d_available() == 1;
	public override PhysicsWorld2D CreateWorld2D()
	{
		let raw = Rapier2DNative.tn_physics2d_new();
		if (raw == null)
		{
			Log.Error("Rapier2D world creation failed (ABI or allocation); no 2D simulation.");
			return null;
		}
		return new Rapier2DPhysicsWorld(this, raw);
	}
}

static class Rapier2DNative
{
	[CLink] public static extern int32 tn_physics2d_available();
	[CLink] public static extern void* tn_physics2d_new();
	[CLink] public static extern void tn_physics2d_free(void* world);
	[CLink] public static extern uint32 tn_physics2d_body(void* world, float x, float y, float angle,
		int32 motion, int32 shape, float hx, float hy, float radius, int32 sensor);
	[CLink] public static extern int32 tn_physics2d_destroy(void* world, uint32 body);
	[CLink] public static extern int32 tn_physics2d_pose(void* world, uint32 body, out PhysicsPose2D pose);
	[CLink] public static extern int32 tn_physics2d_set_pose(void* world, uint32 body, PhysicsPose2D* pose);
	[CLink] public static extern int32 tn_physics2d_gravity(void* world, float x, float y);
	[CLink] public static extern int32 tn_physics2d_step(void* world, float dt);
	[CLink] public static extern int32 tn_physics2d_refresh(void* world, int32 contacts);
	[CLink] public static extern int32 tn_physics2d_pair(void* world, uint32 a, uint32 b, int32 sensor);
	[CLink] public static extern uint32 tn_physics2d_ray(void* world, float x, float y, float dx, float dy,
		float distance, out float hitDistance);
}

class Rapier2DPhysicsWorld : PhysicsWorld2D
{
	PhysicsBackend2D mProvider;
	void* mWorld;
	public this(PhysicsBackend2D provider, void* world) { mProvider = provider; mWorld = world; }
	public ~this() { Rapier2DNative.tn_physics2d_free(mWorld); }
	public override PhysicsBackend2D BackendProvider => mProvider;
	public override uint32 CreateBody(PhysicsBodyDesc2D d) => Rapier2DNative.tn_physics2d_body(mWorld,
		d.pose.position.x, d.pose.position.y, d.pose.angle, (int32)d.motion, (int32)d.shape,
		d.halfExtents.x, d.halfExtents.y, d.radius, d.sensor);
	public override bool DestroyBody(uint32 body) => Rapier2DNative.tn_physics2d_destroy(mWorld, body) == 1;
	public override bool GetPose(uint32 body, out PhysicsPose2D pose) => Rapier2DNative.tn_physics2d_pose(mWorld, body, out pose) == 1;
	public override bool SetPose(uint32 body, PhysicsPose2D pose) { var p = pose; return Rapier2DNative.tn_physics2d_set_pose(mWorld, body, &p) == 1; }
	public override bool SetGravity(Vector2 gravity) => Rapier2DNative.tn_physics2d_gravity(mWorld, gravity.x, gravity.y) == 1;
	public override bool Step(float dt) => Rapier2DNative.tn_physics2d_step(mWorld, dt) == 1;
	public override bool PrepareQueries() => Rapier2DNative.tn_physics2d_refresh(mWorld, 0) == 1;
	public override bool RefreshContacts() => Rapier2DNative.tn_physics2d_refresh(mWorld, 1) == 1;
	public override bool PairTouching(uint32 a, uint32 b, bool sensor) => Rapier2DNative.tn_physics2d_pair(mWorld, a, b, sensor ? 1 : 0) == 1;
	public override uint32 Raycast(Vector2 o, Vector2 d, float distance, out float hitDistance) =>
		Rapier2DNative.tn_physics2d_ray(mWorld, o.x, o.y, d.x, d.y, distance, out hitDistance);
}
