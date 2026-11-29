using System;
using System.Collections;

namespace Tallow;

/// Actual composed Jolt listener and C ABI, independent of legacy collection.
static class PhysicsContactStreamTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b contact stream: {what}"); }
	}
	static PhysicsBodyDesc Desc(PhysicsMotion motion, bool sensor, uint64 userData) => .() {
		motion = motion, sensor = sensor, position = .Zero, rotation = .Identity,
		objectCode = PhysicsLayerTable.ObjectCode(motion == .Static ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass,0,0),
		allowSleeping = true, gravityFactor = 0, overrideMass = true, mass = 1, userData = userData, wantedId = uint32.MaxValue };

	static void Probe(PhysicsBackend provider, bool legacy)
	{
		PhysicsWorldSettings settings = .() { bodyCapacity = 64, bodyPairCapacity = 256, contactCapacity = 128,
			gravity = .Zero, lengthScale = 1, minimumShapeExtent = 0.001f, contactEvents = legacy };
		let world = provider.CreateWorld(settings);
		Check(world != null, "create Jolt world");
		if (world == null) return;
		defer delete world;
		PhysicsRigidPairEvent[4] events = .();
		Check(sizeof(PhysicsRigidPairEvent) == 32 && world.RigidPairEvents(events) == -1, "ABI and initially disabled");
		Check(world.EnableRigidPairEvents(true) && world.RigidPairEvents(events) == 0, "enable before solving");
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		let a = world.CreateBody(Desc(.Kinematic,false,0x1234567800000001),shape);
		let b = world.CreateBody(Desc(.Static,true,0x1234567800000002),shape);
		let old = scope List<PhysicsContactEvent>();
		Check(a != uint32.MaxValue && b != uint32.MaxValue, "create trigger pair");
		world.BeginContactStep(); world.Step(1.0f/60,var error,var ms);
		Check(error == 0 && world.RigidPairEvents(.()) == 1 && world.RigidPairEvents(events) == 1 &&
			events[0].started == 1 && events[0].sensor == 1 && events[0].bodyA == Math.Min(a,b) &&
			events[0].bodyB == Math.Max(a,b) && events[0].objectA == 0x1234567800000001 &&
			events[0].objectB == 0x1234567800000002, "ordered native identities and sensor/start fields");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 0),
			"stream does not consume or enable legacy enter");
		world.GetBodyPose(a,var before,var rotation);
		PhysicsBodyContact[2] endpoint = .();
		for (int i < 10)
			Check(world.ProbeBodyContacts(a,endpoint) == 1 && world.RigidPairEvents(events) == 1,
				"endpoint probe and repeated stream reads are nonconsuming");
		world.GetBodyPose(a,var after,var afterRotation);
		Check(before == after && world.GetLinearVelocity(a) == Vector3.Zero, "reads never integrate");
		world.EnableRigidPairEvents(true);
		Check(world.RigidPairEvents(events) == 1, "same enable is no-op");
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.RigidPairEvents(events) == 0, "persisted contact does not duplicate start");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 2), "legacy Stay preserved");
		let snapshot = world.SaveState(null);
		Check(snapshot != null, "save populated solver cache");
		defer world.FreeState(snapshot);
		world.SetBodyPose(a,.(5,0,0),.Identity,false);
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.RigidPairEvents(events) == 1 && events[0].started == 0 && events[0].sensor == 1,
			"raw solver removal available");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 1), "legacy exit preserved");
		Check(!world.RestoreState(null) && world.RigidPairEvents(events) == 1, "invalid restore preserves stream");
		Check(world.RestoreState(snapshot) && world.RigidPairEvents(events) == 0, "exact restore resets abandoned membership/events");
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.RigidPairEvents(events) == 1 && events[0].started == 1, "pair can reenter");
		world.DestroyBody(b);
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.RigidPairEvents(events) == 1 && events[0].started == 0 &&
			events[0].objectB == 0x1234567800000002, "removal retains destroyed object's full identity");
		world.Clear();
		Check(world.RigidPairEvents(events) == 0, "Clear drops stream history and retains enablement");
		let c = world.CreateBody(Desc(.Kinematic,false,3),shape);
		let d = world.CreateBody(Desc(.Static,true,4),shape);
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && c != uint32.MaxValue && d != uint32.MaxValue && world.RigidPairEvents(events) == 1 &&
			events[0].started == 1, "Clear permits clean world reuse");
		Check(world.EnableRigidPairEvents(false) && world.RigidPairEvents(events) == -1, "disable explicitly rejects reads");
	}

	static void Invalidate(PhysicsBackend provider, bool legacy)
	{
		PhysicsWorldSettings settings = .() { bodyCapacity = 64, bodyPairCapacity = 256, contactCapacity = 128,
			gravity = .Zero, lengthScale = 1, minimumShapeExtent = 0.001f, contactEvents = legacy };
		let world = provider.CreateWorld(settings);
		Check(world != null, "create invalidation world");
		if (world == null) return;
		defer delete world;
		world.EnableRigidPairEvents(true);
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		let a = world.CreateBody(Desc(.Kinematic,false,1),shape);
		let b = world.CreateBody(Desc(.Static,true,2),shape);
		Check(!world.InvalidateBodyContacts(uint32.MaxValue), "invalid body rejected");
		world.BeginContactStep(); world.Step(1.0f/60,var error,var ms);
		PhysicsRigidPairEvent[4] events = .();
		PhysicsBodyContact[2] endpoint = .();
		let old = scope List<PhysicsContactEvent>();
		Check(error == 0 && world.RigidPairEvents(events) == 1 && events[0].started == 1, "initial invalidation pair");
		world.GetBodyPose(a,var before,var rotation);
		for (int i < 20) Check(world.InvalidateBodyContacts(a) && world.InvalidateBodyContacts(b), "tracked rigid bodies accepted");
		world.GetBodyPose(a,var after,var afterRotation);
		Check(before == after && rotation == afterRotation && world.GetLinearVelocity(a) == Vector3.Zero &&
			world.RigidPairEvents(events) == 1 && events[0].started == 1 && world.ProbeBodyContacts(a,endpoint) == 1,
			"invalidation neither integrates nor publishes/consumes events");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 0), "pending legacy enter retained");
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.ProbeBodyContacts(a,endpoint) == 1, "next solve retains real endpoint");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 2), "legacy stay survives cache rebuild");
		world.SetBodyPose(a,.(5,0,0),.Identity,false);
		Check(world.InvalidateBodyContacts(a) && world.ProbeBodyContacts(a,endpoint) == 0, "post-solve follower endpoint immediately current");
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.RigidPairEvents(events) == 1 && events[0].started == 0, "next solve removes stale cache pair");
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 1), "legacy exit remains dimension local");
		world.SetSleeping(a,true);
		Check(world.InvalidateBodyContacts(a) && world.IsSleeping(a), "invalidation does not wake sleepers");
		world.DestroyBody(b);
		Check(!world.InvalidateBodyContacts(b), "destroyed generation rejected");
		let replacement = world.CreateBody(Desc(.Static,true,3),shape);
		Check(replacement != b && !world.InvalidateBodyContacts(b) && world.InvalidateBodyContacts(replacement), "reused slot requires current generation");
		world.Clear();
		Check(!world.InvalidateBodyContacts(a) && !world.InvalidateBodyContacts(replacement), "Clear rejects abandoned bodies");
		let fresh = world.CreateBody(Desc(.Dynamic,false,4),shape);
		Check(world.InvalidateBodyContacts(fresh), "Clear supports reuse");
	}

	public static int Run()
	{
		sFailed = 0;
		let provider = PhysicsBackends.Find("Jolt",.Three);
		Check(provider != null, "Jolt available");
		if (provider != null) { Probe(provider,true); Probe(provider,false); Invalidate(provider,true); Invalidate(provider,false); }
		Console.WriteLine(scope $"D3b contact-invalidation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (endpoint reconciliation/coordinator pending)");
		Console.WriteLine(scope $"D3b contact-stream RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (endpoint reconciliation/coordinator pending)");
		return sFailed == 0 ? 0 : 1;
	}
}
