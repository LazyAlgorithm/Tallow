using System;
using System.Collections;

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
	[CLink] public static extern uint8* tn_physics2d_state_save(void* world, int32 shared, out int64 size);
	[CLink] public static extern int32 tn_physics2d_state_restore(void* world, uint8* data, int64 size,
		uint32* from, uint32* to, int32 count);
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
	[CLink] public static extern uint32 tn_physics2d_create_rotated(void* world, PhysicsPose2D* pose, int32 motion, int32 shape,
		float hx, float hy, float radius, int32 sensor, float cx, float cy, PhysicsBodySettings2D* settings, float localAngle);
	[CLink] public static extern uint32 tn_physics2d_create_empty(void* world, PhysicsPose2D* pose, int32 motion, PhysicsBodySettings2D* settings);
	[CLink] public static extern int32 tn_physics2d_add_collider(void* world, uint32 body, int32 shape,
		float hx, float hy, float radius, int32 sensor, float cx, float cy, float localAngle, PhysicsColliderSettings2D* settings);
	[CLink] public static extern uint32 tn_physics2d_create_polygon(void* world, PhysicsPose2D* pose, int32 motion, int32 shape,
		Vector2* xy, int32 count, int32 sensor, float cx, float cy, PhysicsBodySettings2D* settings, float localAngle);
	[CLink] public static extern int32 tn_physics2d_add_collider_polygon(void* world, uint32 body, int32 shape,
		Vector2* xy, int32 count, int32 sensor, float cx, float cy, float localAngle, PhysicsColliderSettings2D* settings);
	[CLink] public static extern int32 tn_physics2d_collider_count(void* world, uint32 body);
	[CLink] public static extern int32 tn_physics2d_collider_mass(void* world, uint32 body, uint32 collider, float mass);
	[CLink] public static extern int32 tn_physics2d_collider_friction(void* world, uint32 body, uint32 collider, float coefficient);
	[CLink] public static extern int32 tn_physics2d_collider_restitution(void* world, uint32 body, uint32 collider, float coefficient);
	[CLink] public static extern int32 tn_physics2d_collider_friction_combine(void* world, uint32 body, uint32 collider, int32 rule);
	[CLink] public static extern int32 tn_physics2d_collider_restitution_combine(void* world, uint32 body, uint32 collider, int32 rule);
	[CLink] public static extern int32 tn_physics2d_collider_filter(void* world, uint32 body, uint32 collider, uint32 membership, uint32 mask);
	[CLink] public static extern int32 tn_physics2d_collider_sensor(void* world, uint32 body, uint32 collider, int32 enabled);
	[CLink] public static extern int32 tn_physics2d_filter(void* world, uint32 body, uint32 membership, uint32 mask);
	[CLink] public static extern int32 tn_physics2d_sensor(void* world, uint32 body, int32 enabled);
	[CLink] public static extern int32 tn_physics2d_friction(void* world, uint32 body, float coefficient);
	[CLink] public static extern int32 tn_physics2d_restitution(void* world, uint32 body, float coefficient);
	[CLink] public static extern int32 tn_physics2d_friction_combine(void* world, uint32 body, int32 rule);
	[CLink] public static extern int32 tn_physics2d_restitution_combine(void* world, uint32 body, int32 rule);
	[CLink] public static extern int32 tn_physics2d_gravity_scale(void* world, uint32 body, float scale);
	[CLink] public static extern int32 tn_physics2d_linear_damping(void* world, uint32 body, float coefficient);
	[CLink] public static extern int32 tn_physics2d_angular_damping(void* world, uint32 body, float coefficient);
	[CLink] public static extern int32 tn_physics2d_continuous(void* world, uint32 body, int32 enabled);
	[CLink] public static extern int32 tn_physics2d_allow_sleep(void* world, uint32 body, int32 enabled);
	[CLink] public static extern int32 tn_physics2d_mass(void* world, uint32 body, float mass);
	[CLink] public static extern int32 tn_physics2d_freeze_rotation(void* world, uint32 body, int32 enabled);
	[CLink] public static extern int32 tn_physics2d_motion(void* world, uint32 body, int32 motion);
	[CLink] public static extern int32 tn_physics2d_status(void* world, uint32 body);
	[CLink] public static extern int32 tn_physics2d_velocity(void* world, uint32 body, out PhysicsVelocity2D velocity);
	[CLink] public static extern int32 tn_physics2d_set_velocity(void* world, uint32 body, PhysicsVelocity2D* velocity);
	[CLink] public static extern int32 tn_physics2d_push(void* world, uint32 body, int32 operation, float x, float y);
	[CLink] public static extern int32 tn_physics2d_push_at_point(void* world, uint32 body, int32 operation,
		float x, float y, float pointX, float pointY);
	[CLink] public static extern int32 tn_physics2d_sleep(void* world, uint32 body, int32 operation);
	[CLink] public static extern int32 tn_physics2d_target(void* world, uint32 body, PhysicsPose2D* pose);
	[CLink] public static extern int32 tn_physics2d_ray_hit(void* world, float x, float y, float dx, float dy,
		float distance, uint32 mask, uint32 exclude, int32 sensors, out PhysicsQueryHit2D hit);
	[CLink] public static extern int32 tn_physics2d_ray_all(void* world, float x, float y, float dx, float dy,
		float distance, uint32 mask, uint32 exclude, int32 sensors, PhysicsQueryHit2D* hits, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_query_shape(void* world, PhysicsPose2D* pose, int32 shape,
		float hx, float hy, float radius, float dx, float dy, float distance, uint32 mask, uint32 exclude,
		int32 sensors, PhysicsQueryHit2D* hits, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_debug_lines(void* world, uint32 mode, PhysicsDebugLine2D* lines, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_contacts(void* world, PhysicsContact2D* contacts, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_pair_events(void* world, PhysicsPairEvent2D* events, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_body_contacts(void* world, uint32 body, PhysicsContactPeer2D* peers, int32 capacity);
	[CLink] public static extern int32 tn_physics2d_wake(void* world, uint32 body);
	[CLink] public static extern uint32 tn_physics2d_joint(void* world, uint32 a, uint32 b, int32 kind,
		float ax, float ay, float bx, float by, float length, float stiffness, float damping, int32 collide);
	[CLink] public static extern uint32 tn_physics2d_slider(void* world, uint32 a, uint32 b,
		float ax, float ay, float bx, float by, float axisAx, float axisAy, float axisBx, float axisBy, int32 collide);
	[CLink] public static extern PhysicsJointError2D tn_physics2d_joint_controls(void* world, uint32 joint, PhysicsJointControls2D* controls);
	[CLink] public static extern uint32 tn_physics2d_fixed(void* world, uint32 a, uint32 b,
		PhysicsPose2D* frameA, PhysicsPose2D* frameB, int32 collide);
	[CLink] public static extern int32 tn_physics2d_joint_status(void* world, uint32 joint);
	[CLink] public static extern int32 tn_physics2d_destroy_joint(void* world, uint32 joint);

}

class Rapier2DPhysicsWorld : PhysicsWorld2D
{
	PhysicsBackend2D mProvider;
	void* mWorld;
	public this(PhysicsBackend2D provider, void* world) { mProvider = provider; mWorld = world; }
	public ~this() { Rapier2DNative.tn_physics2d_free(mWorld); }
	public override PhysicsBackend2D BackendProvider => mProvider;
	public override bool CanLockstep => true;
	public override bool SaveState(List<uint8> into, bool shared)
	{
		into.Clear();
		let data = Rapier2DNative.tn_physics2d_state_save(mWorld, shared ? 1 : 0, let size);
		if (data == null) return false;
		into.AddRange(Span<uint8>(data, (int)size));
		return true;
	}
	public override bool RestoreState(Span<uint8> state, Dictionary<uint32, uint32> handles)
	{
		if (handles == null) return Rapier2DNative.tn_physics2d_state_restore(mWorld, state.Ptr, state.Length, null, null, -1) == 1;
		let from = scope List<uint32>(), to = scope List<uint32>();
		for (let (theirs, ours) in handles) { from.Add(theirs); to.Add(ours); }
		return Rapier2DNative.tn_physics2d_state_restore(mWorld, state.Ptr, state.Length, from.Ptr, to.Ptr, (int32)from.Count) == 1;
	}
	public override uint32 CreateBody(PhysicsBodyDesc2D d) => Rapier2DNative.tn_physics2d_body(mWorld,
		d.pose.position.x, d.pose.position.y, d.pose.angle, (int32)d.motion, (int32)d.shape,
		d.halfExtents.x, d.halfExtents.y, d.radius, d.sensor);
	public override uint32 CreateConfiguredBody(PhysicsBodyDesc2D d, Vector2 center, PhysicsBodySettings2D settings, float localAngle)
	{
		var p = d.pose; var config = settings;
		return Rapier2DNative.tn_physics2d_create_rotated(mWorld, &p, (int32)d.motion, (int32)d.shape,
			d.halfExtents.x, d.halfExtents.y, d.radius, d.sensor, center.x, center.y, &config, localAngle);
	}
	public override uint32 CreateEmptyBody(PhysicsBodyDesc2D d, PhysicsBodySettings2D settings)
	{
		var p = d.pose; var config = settings;
		return Rapier2DNative.tn_physics2d_create_empty(mWorld, &p, (int32)d.motion, &config);
	}
	public override int32 AddCollider(uint32 body, PhysicsBodyDesc2D d, Vector2 center, PhysicsColliderSettings2D settings, float localAngle)
	{
		var config = settings;
		return Rapier2DNative.tn_physics2d_add_collider(mWorld, body, (int32)d.shape,
			d.halfExtents.x, d.halfExtents.y, d.radius, d.sensor, center.x, center.y, localAngle, &config);
	}
	public override uint32 CreateConfiguredPolygonBody(PhysicsBodyDesc2D d, Vector2 center, PhysicsBodySettings2D settings, float localAngle)
	{
		var p = d.pose; var config = settings; var points = d.points;
		return Rapier2DNative.tn_physics2d_create_polygon(mWorld, &p, (int32)d.motion, (int32)d.shape,
			&points.points[0], points.count, d.sensor, center.x, center.y, &config, localAngle);
	}
	public override int32 AddPolygonCollider(uint32 body, PhysicsBodyDesc2D d, Vector2 center, PhysicsColliderSettings2D settings, float localAngle)
	{
		var config = settings; var points = d.points;
		return Rapier2DNative.tn_physics2d_add_collider_polygon(mWorld, body, (int32)d.shape,
			&points.points[0], points.count, d.sensor, center.x, center.y, localAngle, &config);
	}
	public override int32 ColliderCount(uint32 body) => Rapier2DNative.tn_physics2d_collider_count(mWorld, body);
	public override bool SetColliderMass(uint32 body, uint32 collider, float mass) =>
		Rapier2DNative.tn_physics2d_collider_mass(mWorld, body, collider, mass) == 1;
	public override bool SetColliderFriction(uint32 body, uint32 collider, float coefficient) =>
		Rapier2DNative.tn_physics2d_collider_friction(mWorld, body, collider, coefficient) == 1;
	public override bool SetColliderRestitution(uint32 body, uint32 collider, float coefficient) =>
		Rapier2DNative.tn_physics2d_collider_restitution(mWorld, body, collider, coefficient) == 1;
	public override bool SetColliderFrictionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule) =>
		Rapier2DNative.tn_physics2d_collider_friction_combine(mWorld, body, collider, (int32)rule) == 1;
	public override bool SetColliderRestitutionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule) =>
		Rapier2DNative.tn_physics2d_collider_restitution_combine(mWorld, body, collider, (int32)rule) == 1;
	public override bool SetColliderFilter(uint32 body, uint32 collider, uint32 membership, uint32 mask) =>
		Rapier2DNative.tn_physics2d_collider_filter(mWorld, body, collider, membership, mask) == 1;
	public override bool SetColliderSensor(uint32 body, uint32 collider, bool enabled) =>
		Rapier2DNative.tn_physics2d_collider_sensor(mWorld, body, collider, enabled ? 1 : 0) == 1;
	public override bool SetCollisionFilter(uint32 body, uint32 membership, uint32 mask) =>
		Rapier2DNative.tn_physics2d_filter(mWorld, body, membership, mask) == 1;
	public override bool SetSensor(uint32 body, bool enabled) => Rapier2DNative.tn_physics2d_sensor(mWorld, body, enabled ? 1 : 0) == 1;
	public override bool SetFriction(uint32 body, float coefficient) => Rapier2DNative.tn_physics2d_friction(mWorld, body, coefficient) == 1;
	public override bool SetRestitution(uint32 body, float coefficient) => Rapier2DNative.tn_physics2d_restitution(mWorld, body, coefficient) == 1;
	public override bool SetFrictionCombine(uint32 body, PhysicsMaterialCombine rule) => Rapier2DNative.tn_physics2d_friction_combine(mWorld, body, (int32)rule) == 1;
	public override bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine rule) => Rapier2DNative.tn_physics2d_restitution_combine(mWorld, body, (int32)rule) == 1;
	public override bool SetGravityScale(uint32 body, float scale) => Rapier2DNative.tn_physics2d_gravity_scale(mWorld, body, scale) == 1;
	public override bool SetLinearDamping(uint32 body, float coefficient) => Rapier2DNative.tn_physics2d_linear_damping(mWorld, body, coefficient) == 1;
	public override bool SetAngularDamping(uint32 body, float coefficient) => Rapier2DNative.tn_physics2d_angular_damping(mWorld, body, coefficient) == 1;
	public override bool SetContinuous(uint32 body, bool enabled) => Rapier2DNative.tn_physics2d_continuous(mWorld, body, enabled ? 1 : 0) == 1;
	public override bool SetAllowSleep(uint32 body, bool enabled) => Rapier2DNative.tn_physics2d_allow_sleep(mWorld, body, enabled ? 1 : 0) == 1;
	public override bool SetMass(uint32 body, float mass) => Rapier2DNative.tn_physics2d_mass(mWorld, body, mass) == 1;
	public override bool SetFreezeRotation(uint32 body, bool enabled) => Rapier2DNative.tn_physics2d_freeze_rotation(mWorld, body, enabled ? 1 : 0) == 1;
	public override bool SetMotion(uint32 body, PhysicsMotion motion) => Rapier2DNative.tn_physics2d_motion(mWorld, body, (int32)motion) == 1;
	public override int32 BodyStatus(uint32 body) => Rapier2DNative.tn_physics2d_status(mWorld, body);
	public override bool GetVelocity(uint32 body, out PhysicsVelocity2D velocity) => Rapier2DNative.tn_physics2d_velocity(mWorld, body, out velocity) == 1;
	public override bool SetVelocity(uint32 body, PhysicsVelocity2D velocity)
	{
		var v = velocity; return Rapier2DNative.tn_physics2d_set_velocity(mWorld, body, &v) == 1;
	}
	public override bool Push(uint32 body, int32 operation, Vector2 value) => Rapier2DNative.tn_physics2d_push(mWorld, body, operation, value.x, value.y) == 1;
	public override bool PushAtPoint(uint32 body, int32 operation, Vector2 value, Vector2 worldPoint) =>
		Rapier2DNative.tn_physics2d_push_at_point(mWorld,body,operation,value.x,value.y,worldPoint.x,worldPoint.y) == 1;
	public override bool SleepOperation(uint32 body, int32 operation) => Rapier2DNative.tn_physics2d_sleep(mWorld, body, operation) == 1;
	public override bool SetKinematicTarget(uint32 body, PhysicsPose2D pose)
	{
		var p = pose; return Rapier2DNative.tn_physics2d_target(mWorld, body, &p) == 1;
	}
	public override bool RaycastHit(Vector2 o, Vector2 d, float distance, uint32 mask, uint32 exclude, bool sensors,
		out PhysicsQueryHit2D hit) => Rapier2DNative.tn_physics2d_ray_hit(mWorld, o.x, o.y, d.x, d.y, distance, mask, exclude, sensors ? 1 : 0, out hit) == 1;
	public override int32 RaycastAll(Vector2 o, Vector2 d, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits) =>
		Rapier2DNative.tn_physics2d_ray_all(mWorld,o.x,o.y,d.x,d.y,distance,mask,exclude,sensors ? 1 : 0,hits.Ptr,(int32)hits.Length);
	public override int32 QueryShape(PhysicsBodyDesc2D d, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits)
	{
		var p = d.pose;
		return Rapier2DNative.tn_physics2d_query_shape(mWorld, &p, (int32)d.shape, d.halfExtents.x, d.halfExtents.y,
			d.radius, direction.x, direction.y, distance, mask, exclude, sensors ? 1 : 0, hits.Ptr, (int32)hits.Length);
	}
	public override int32 DebugLines(uint32 mode, Span<PhysicsDebugLine2D> lines) => Rapier2DNative.tn_physics2d_debug_lines(mWorld, mode, lines.Ptr, (int32)lines.Length);
	public override int32 Contacts(Span<PhysicsContact2D> contacts) => Rapier2DNative.tn_physics2d_contacts(mWorld, contacts.Ptr, (int32)contacts.Length);
	public override int32 PairEvents(Span<PhysicsPairEvent2D> events) => Rapier2DNative.tn_physics2d_pair_events(mWorld, events.Ptr, (int32)events.Length);
	public override uint32 CreateJoint(uint32 a, uint32 b, PhysicsJointKind2D kind, Vector2 anchorA,
		Vector2 anchorB, float length, float stiffness, float damping, bool collide) =>
		Rapier2DNative.tn_physics2d_joint(mWorld, a, b, (int32)kind, anchorA.x, anchorA.y, anchorB.x, anchorB.y, length, stiffness, damping, collide ? 1 : 0);
	public override uint32 CreateSliderJoint(uint32 a, uint32 b, Vector2 anchorA, Vector2 anchorB,
		Vector2 axisA, Vector2 axisB, bool collide) =>
		Rapier2DNative.tn_physics2d_slider(mWorld, a, b, anchorA.x, anchorA.y, anchorB.x, anchorB.y,
			axisA.x, axisA.y, axisB.x, axisB.y, collide ? 1 : 0);
	public override PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls)
	{
		var c = controls; return Rapier2DNative.tn_physics2d_joint_controls(mWorld, joint, &c);
	}
	public override uint32 CreateFixedJoint(uint32 a, uint32 b, PhysicsPose2D frameA,
		PhysicsPose2D frameB, bool collide)
	{
		var fa = frameA; var fb = frameB;
		return Rapier2DNative.tn_physics2d_fixed(mWorld, a, b, &fa, &fb, collide ? 1 : 0);
	}
	public override int JointStatus(uint32 joint) => Rapier2DNative.tn_physics2d_joint_status(mWorld, joint);
	public override bool DestroyJoint(uint32 joint) => Rapier2DNative.tn_physics2d_destroy_joint(mWorld, joint) == 1;

	public override bool DestroyBody(uint32 body) => Rapier2DNative.tn_physics2d_destroy(mWorld, body) == 1;
	public override bool GetPose(uint32 body, out PhysicsPose2D pose) => Rapier2DNative.tn_physics2d_pose(mWorld, body, out pose) == 1;
	public override bool SetPose(uint32 body, PhysicsPose2D pose) { var p = pose; return Rapier2DNative.tn_physics2d_set_pose(mWorld, body, &p) == 1; }
	public override bool SetGravity(Vector2 gravity) => Rapier2DNative.tn_physics2d_gravity(mWorld, gravity.x, gravity.y) == 1;
	public override bool Step(float dt) => Rapier2DNative.tn_physics2d_step(mWorld, dt) == 1;
	public override bool PrepareQueries() => Rapier2DNative.tn_physics2d_refresh(mWorld, 0) == 1;
	public override bool RefreshContacts() => Rapier2DNative.tn_physics2d_refresh(mWorld, 1) == 1;
	public override bool PairTouching(uint32 a, uint32 b, bool sensor) => Rapier2DNative.tn_physics2d_pair(mWorld, a, b, sensor ? 1 : 0) == 1;
	public override int32 ProbeBodyContacts(uint32 body, Span<PhysicsContactPeer2D> peers) =>
		Rapier2DNative.tn_physics2d_body_contacts(mWorld, body, peers.Ptr, (int32)peers.Length);
	public override bool WakeBody(uint32 body) => Rapier2DNative.tn_physics2d_wake(mWorld, body) == 1;
	public override uint32 Raycast(Vector2 o, Vector2 d, float distance, out float hitDistance) =>
		Rapier2DNative.tn_physics2d_ray(mWorld, o.x, o.y, d.x, d.y, distance, out hitDistance);
}
