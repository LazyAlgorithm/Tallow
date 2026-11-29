using System;
using System.Collections;

namespace Tallow;

/// Explicit wake policy for changed follower endpoints, not a Scene coordinator.
static class PhysicsFollowerWakeTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b follower wake: {what}"); }
	}
	static PhysicsBodyDesc Desc(PhysicsMotion motion, Vector3 position) => .() {
		motion = motion, position = position, rotation = .Identity, gravityFactor = 1,
		objectCode = PhysicsLayerTable.ObjectCode(PhysicsLayerTable.MovingClass,0,0),
		allowSleeping = true, overrideMass = true, mass = 1, wantedId = uint32.MaxValue };
	static void Step(PhysicsBackendWorld world)
	{
		world.BeginContactStep(); world.Step(1.0f/60,var error,var ms);
		Check(error == 0,"successful real solve");
	}
	static void Wake(PhysicsBackend provider)
	{
		let world = provider.CreateWorld(.() { bodyCapacity = 64, bodyPairCapacity = 256, contactCapacity = 128,
			gravity = .(0,-9.81f,0), lengthScale = 1, minimumShapeExtent = 0.001f, contactEvents = true });
		Check(world != null,"Jolt world available"); if (world == null) return;
		defer delete world;
		world.EnableRigidPairEvents(true);
		let supportShape = ShapeDesc() { kind = .Box, halfExtents = .(2,0.5f,2) };
		let sphere = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		let follower = world.CreateBody(Desc(.Kinematic,.(0,-0.5f,0)),supportShape);
		let peer = world.CreateBody(Desc(.Dynamic,.(0,0.5f,0)),sphere);
		for (int i < 240) Step(world);
		Check(world.IsSleeping(peer),"supported peer reaches real sleep");
		PhysicsBodyContact[2] before = .();
		let count = world.ProbeBodyContacts(follower,before);
		Check(count == 1 && before[0].bodyB == peer && before[0].sensor == 0,"capture old supporting pair");
		if (count != 1) return;
		world.GetBodyPose(peer,var position,var rotation);
		world.SetBodyPose(follower,.(10,-0.5f,0),.Identity,false);
		Check(world.ProbeBodyContacts(follower,.()) == 0 && world.IsSleeping(peer),"support departure alone leaves sleeper stranded");
		PhysicsRigidPairEvent[4] events = .();
		let eventCount = world.RigidPairEvents(events);
		let velocity = world.GetLinearVelocity(peer);
		Check(world.WakeContactPeers(.(&before[0],1),.()) == 1 && !world.IsSleeping(peer),"old endpoint wakes departing support peer");
		world.GetBodyPose(peer,var after,var afterRotation);
		Check(after == position && afterRotation == rotation && world.GetLinearVelocity(peer) == velocity &&
			world.RigidPairEvents(events) == eventCount,"activation preserves pose velocity and ordered stream");
		Check(world.WakeContactPeers(.(&before[0],1),.(&before[0],1)) == 0,"duplicate reciprocal/boundary activation is idempotent");
		world.InvalidateBodyContacts(follower);
		for (int i < 30) Step(world);
		world.GetBodyPose(peer,out after,out afterRotation);
		Check(after.y < position.y-0.5f,"departing support responds on next ordinary solves");

		// New overlap wakes a peer too; sensor-only and filtered endpoints do not.
		world.SetGravity(.Zero); world.SetBodyPose(peer,.(0,0.5f,0),.Identity,false); world.SetSleeping(peer,true);
		world.SetBodyPose(follower,.(0,-0.5f,0),.Identity,false);
		Check(world.ProbeBodyContacts(follower,before) == 1 && world.IsSleeping(peer),"new endpoint read stays nonmutating");
		Check(world.WakeContactPeers(.(),.(&before[0],1)) == 1,"new endpoint wakes overlap peer");
		world.SetSleeping(peer,true);
		var sensor = before[0]; sensor.sensor = 1;
		PhysicsBodyContact[1] sensors = .(sensor);
		Check(world.WakeContactPeers(sensors,sensors) == 0 && world.IsSleeping(peer),"sensor-only contacts do not wake");
		world.SetObjectCode(follower,PhysicsLayerTable.ObjectCode(PhysicsLayerTable.DebrisClass,0,0));
		Check(world.ProbeBodyContacts(follower,.()) == 0 && world.WakeContactPeers(.(),.()) == 0 && world.IsSleeping(peer),
			"physical filter exclusion supplies no peers");
		uint32[2] invalid = .(peer,uint32.MaxValue);
		Check(world.WakeRigidBodies(invalid) == -1 && world.IsSleeping(peer),"batch failure does not partly activate");
		world.DestroyBody(follower);
		Check(world.WakeContactPeers(.(&before[0],1),.()) == -1 && world.IsSleeping(peer),"stale old membership fails transactionally");
		world.Clear();
		uint32[1] stale = .(peer);
		Check(world.WakeRigidBodies(stale) == -1 && world.WakeRigidBodies(.()) == 0,"Clear rejects old IDs and permits empty batch");
		let fresh = world.CreateBody(Desc(.Dynamic,.Zero),sphere); world.SetSleeping(fresh,true);
		uint32[1] valid = .(fresh);
		Check(world.WakeRigidBodies(valid) == 1,"Clear world can be reused");
	}
	public static int Run()
	{
		sFailed = 0;
		let provider = PhysicsBackends.Find("Jolt",.Three);
		Check(provider != null,"Jolt available"); if (provider != null) Wake(provider);
		Console.WriteLine(scope $"D3b follower-wake RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (coordinator not installed)");
		return sFailed == 0 ? 0 : 1;
	}
}
