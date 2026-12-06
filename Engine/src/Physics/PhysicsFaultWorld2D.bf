using System;

namespace Tallow;

/// Owns a real world and forwards its contract. Fault fixtures override only their injection points.
class PhysicsFaultWorld2D : PhysicsWorld2D
{
	PhysicsWorld2D mWorld ~ delete _;

	public this(PhysicsWorld2D world) { mWorld = world; }

	public override PhysicsBackend2D BackendProvider => mWorld.BackendProvider;

	public override uint32 CreateBody(PhysicsBodyDesc2D desc) => mWorld.CreateBody(desc);
	public override uint32 CreateConfiguredBody(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings, float localAngle) =>
		mWorld.CreateConfiguredBody(desc, center, settings, localAngle);
	public override int32 AddCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center,
		PhysicsColliderSettings2D settings, float localAngle) =>
		mWorld.AddCollider(body, shape, center, settings, localAngle);
	public override uint32 CreateConfiguredPolygonBody(PhysicsBodyDesc2D desc, Vector2 center,
		PhysicsBodySettings2D settings, float localAngle) =>
		mWorld.CreateConfiguredPolygonBody(desc, center, settings, localAngle);
	public override uint32 CreateEmptyBody(PhysicsBodyDesc2D desc, PhysicsBodySettings2D settings) => mWorld.CreateEmptyBody(desc, settings);
	public override int32 AddPolygonCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center,
		PhysicsColliderSettings2D settings, float localAngle) =>
		mWorld.AddPolygonCollider(body, shape, center, settings, localAngle);
	public override int32 ColliderCount(uint32 body) => mWorld.ColliderCount(body);
	public override bool SetColliderMass(uint32 body, uint32 collider, float mass) => mWorld.SetColliderMass(body, collider, mass);
	public override bool SetColliderFriction(uint32 body, uint32 collider, float coefficient) => mWorld.SetColliderFriction(body, collider, coefficient);
	public override bool SetColliderRestitution(uint32 body, uint32 collider, float coefficient) =>
		mWorld.SetColliderRestitution(body, collider, coefficient);
	public override bool SetColliderFrictionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule) =>
		mWorld.SetColliderFrictionCombine(body, collider, rule);
	public override bool SetColliderRestitutionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule) =>
		mWorld.SetColliderRestitutionCombine(body, collider, rule);
	public override bool SetColliderFilter(uint32 body, uint32 collider, uint32 membership, uint32 mask) =>
		mWorld.SetColliderFilter(body, collider, membership, mask);
	public override bool SetColliderSensor(uint32 body, uint32 collider, bool enabled) => mWorld.SetColliderSensor(body, collider, enabled);
	public override bool SetCollisionFilter(uint32 body, uint32 membership, uint32 mask) => mWorld.SetCollisionFilter(body, membership, mask);
	public override bool SetSensor(uint32 body, bool enabled) => mWorld.SetSensor(body, enabled);
	public override bool SetFriction(uint32 body, float coefficient) => mWorld.SetFriction(body, coefficient);
	public override bool SetRestitution(uint32 body, float coefficient) => mWorld.SetRestitution(body, coefficient);
	public override bool SetFrictionCombine(uint32 body, PhysicsMaterialCombine rule) => mWorld.SetFrictionCombine(body, rule);
	public override bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine rule) => mWorld.SetRestitutionCombine(body, rule);
	public override bool SetGravityScale(uint32 body, float scale) => mWorld.SetGravityScale(body, scale);
	public override bool SetLinearDamping(uint32 body, float coefficient) => mWorld.SetLinearDamping(body, coefficient);
	public override bool SetAngularDamping(uint32 body, float coefficient) => mWorld.SetAngularDamping(body, coefficient);
	public override bool SetContinuous(uint32 body, bool enabled) => mWorld.SetContinuous(body, enabled);
	public override bool SetFreezeRotation(uint32 body, bool enabled) => mWorld.SetFreezeRotation(body, enabled);
	public override bool SetMass(uint32 body, float mass) => mWorld.SetMass(body, mass);
	public override bool SetAllowSleep(uint32 body, bool enabled) => mWorld.SetAllowSleep(body, enabled);
	public override bool SetMotion(uint32 body, PhysicsMotion motion) => mWorld.SetMotion(body, motion);
	public override int32 BodyStatus(uint32 body) => mWorld.BodyStatus(body);
	public override bool GetVelocity(uint32 body, out PhysicsVelocity2D velocity) => mWorld.GetVelocity(body, out velocity);
	public override bool SetVelocity(uint32 body, PhysicsVelocity2D velocity) => mWorld.SetVelocity(body, velocity);
	public override bool Push(uint32 body, int32 operation, Vector2 value) => mWorld.Push(body, operation, value);
	public override bool PushAtPoint(uint32 body, int32 operation, Vector2 value, Vector2 worldPoint) =>
		mWorld.PushAtPoint(body, operation, value, worldPoint);
	public override bool SleepOperation(uint32 body, int32 operation) => mWorld.SleepOperation(body, operation);
	public override bool SetKinematicTarget(uint32 body, PhysicsPose2D pose) => mWorld.SetKinematicTarget(body, pose);
	public override bool RaycastHit(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, out PhysicsQueryHit2D hit) =>
		mWorld.RaycastHit(origin, direction, distance, mask, exclude, sensors, out hit);
	public override int32 RaycastAll(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits) =>
		mWorld.RaycastAll(origin, direction, distance, mask, exclude, sensors, hits);
	public override int32 QueryShape(PhysicsBodyDesc2D shape, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits) =>
		mWorld.QueryShape(shape, direction, distance, mask, exclude, sensors, hits);
	public override int32 DebugLines(uint32 mode, Span<PhysicsDebugLine2D> lines) => mWorld.DebugLines(mode, lines);
	public override int32 Contacts(Span<PhysicsContact2D> contacts) => mWorld.Contacts(contacts);
	public override int32 PairEvents(Span<PhysicsPairEvent2D> events) => mWorld.PairEvents(events);
	public override uint32 CreateJoint(uint32 a, uint32 b, PhysicsJointKind2D kind, Vector2 anchorA,
		Vector2 anchorB, float length, float stiffness, float damping, bool collide) =>
		mWorld.CreateJoint(a, b, kind, anchorA, anchorB, length, stiffness, damping, collide);
	public override uint32 CreateFixedJoint(uint32 a, uint32 b, PhysicsPose2D frameA,
		PhysicsPose2D frameB, bool collide) =>
		mWorld.CreateFixedJoint(a, b, frameA, frameB, collide);
	public override uint32 CreateSliderJoint(uint32 a, uint32 b, Vector2 anchorA, Vector2 anchorB,
		Vector2 axisA, Vector2 axisB, bool collide) =>
		mWorld.CreateSliderJoint(a, b, anchorA, anchorB, axisA, axisB, collide);
	public override PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls) => mWorld.ConfigureJoint(joint, controls);
	public override int JointStatus(uint32 joint) => mWorld.JointStatus(joint);
	public override bool DestroyJoint(uint32 joint) => mWorld.DestroyJoint(joint);
	public override bool DestroyBody(uint32 body) => mWorld.DestroyBody(body);
	public override bool GetPose(uint32 body, out PhysicsPose2D pose) => mWorld.GetPose(body, out pose);
	public override bool SetPose(uint32 body, PhysicsPose2D pose) => mWorld.SetPose(body, pose);
	public override bool SetGravity(Vector2 gravity) => mWorld.SetGravity(gravity);
	public override bool Step(float deltaTime) => mWorld.Step(deltaTime);
	public override bool PrepareQueries() => mWorld.PrepareQueries();
	public override bool RefreshContacts() => mWorld.RefreshContacts();
	public override bool PairTouching(uint32 a, uint32 b, bool sensor) => mWorld.PairTouching(a, b, sensor);
	public override int32 ProbeBodyContacts(uint32 body, Span<PhysicsContactPeer2D> peers) => mWorld.ProbeBodyContacts(body, peers);
	public override bool WakeBody(uint32 body) => mWorld.WakeBody(body);
	public override uint32 Raycast(Vector2 origin, Vector2 direction, float distance, out float hitDistance) =>
		mWorld.Raycast(origin, direction, distance, out hitDistance);
}
