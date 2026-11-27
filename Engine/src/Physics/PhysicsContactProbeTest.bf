using System;
using System.Collections;

namespace Tallow;

/// Endpoint probe ABI gate, not follower event reconciliation or ownership.
static class PhysicsContactProbeTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b contact probe: {what}"); }
	}
	static PhysicsBodyDesc Desc(PhysicsMotion motion, Vector3 position, uint32 group, uint64 userData) => .() {
		motion = motion, position = position, rotation = .Identity,
		objectCode = PhysicsLayerTable.ObjectCode(motion == .Static ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass, 3, group),
		allowSleeping = true, gravityFactor = 0, overrideMass = true, mass = 1, userData = userData, wantedId = uint32.MaxValue };

	static void Probe(PhysicsBackend provider, float scale)
	{
		PhysicsWorldSettings settings = .() { bodyCapacity = 64, bodyPairCapacity = 256, contactCapacity = 128,
			gravity = .Zero, lengthScale = scale, minimumShapeExtent = 0.001f, contactEvents = true, separateWorldStates = 2 };
		let world = provider.CreateWorld(settings);
		Check(world != null, "create actual Jolt world");
		if (world == null) return;
		defer delete world;
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f*scale };
		let a = world.CreateBody(Desc(.Kinematic,.Zero,1,0x1234567800000001),shape);
		let b = world.CreateBody(Desc(.Dynamic,.(0.75f*scale,0,0),1,0x1234567800000002),shape);
		let excluded = world.CreateBody(Desc(.Dynamic,.(0,0.75f*scale,0),2,0x1234567800000003),shape);
		Check(a != uint32.MaxValue && b != uint32.MaxValue && excluded != uint32.MaxValue, "probe bodies");
		if (a == uint32.MaxValue || b == uint32.MaxValue || excluded == uint32.MaxValue) return;
		PhysicsBodyContact[2] contacts = .();
		Check(sizeof(PhysicsBodyContact) == 64 && world.ProbeBodyContacts(a,.()) == 1 &&
			world.ProbeBodyContacts(a,contacts) == 1, "native layout/count and disjoint simulation world groups");
		let hit = contacts[0];
		Check(hit.bodyA == a && hit.bodyB == b && hit.objectA == 0x1234567800000001 && hit.objectB == 0x1234567800000002 &&
			Math.Abs(hit.depth-0.25f*scale) < 1.0e-4f*scale && hit.normal.x > 0.999f &&
			Math.Abs(hit.point.x-0.5f*scale) < 1.0e-4f*scale && hit.sensor == 0, "typed pair geometry and 64-bit object identity");
		world.PrepareQuery(2); // probe uses physical pairs, not the last query's world selection
		Check(world.ProbeBodyContacts(a,contacts) == 1 && contacts[0].bodyB == b, "query group selection cannot change physical probe");
		world.SetBodyVelocities(b,.(3,0,0),.(0,0,2));
		world.GetBodyPose(b, var position, var rotation);
		for (int read < 20)
		{
			Check(world.ProbeBodyContacts(a,contacts) == 1 && Math.Abs(contacts[0].speed-3) < 1.0e-4f, "repeat probe does not integrate");
			world.GetBodyPose(b,var after,var afterRotation);
			Check((after-position).Length < 1.0e-6f && world.GetLinearVelocity(b) == Vector3(3,0,0), "pose and velocity unchanged");
		}
		world.SetSleeping(b,true);
		Check(world.ProbeBodyContacts(a,contacts) == 1 && world.IsSleeping(b), "sleeping geometry remains available without waking");
		world.SetBodyPose(b,.(5*scale,0,0),.Identity,false);
		Check(world.ProbeBodyContacts(a,contacts) == 0, "late follower move immediately removes endpoint overlap");
		world.SetBodyPose(b,.(0.75f*scale,0,0),.Identity,false);
		Check(world.ProbeBodyContacts(a,contacts) == 1, "late follower move immediately adds endpoint overlap");
		world.DestroyBody(b);
		Check(world.ProbeBodyContacts(b,contacts) == -1 && world.ProbeBodyContacts(a,contacts) == 0, "destroyed body and pair rejected");
		world.Clear();
		Check(world.ProbeBodyContacts(a,contacts) == -1, "Clear forgets probe handles");
		// Probing before or after collection must not fabricate callbacks or
		// consume the integrated step's enter/stay/exit records.
		let first = world.CreateBody(Desc(.Kinematic,.Zero,1,1),shape);
		let secondDesc = Desc(.Static,.Zero,1,2);
		var sensorDesc = secondDesc; sensorDesc.sensor = true;
		let second = world.CreateBody(sensorDesc,shape);
		let events = scope List<PhysicsContactEvent>();
		world.BeginContactStep(); world.Step(1.0f/60,var error,var ms);
		Check(error == 0 && world.ProbeBodyContacts(first,contacts) == 1 && contacts[0].sensor == 1, "post-solve sensor endpoint");
		Check(world.CollectContacts(events) == 1 && events[0].kind == 0, "probe leaves real trigger enter for collection");
		world.SetBodyPose(first,.(5*scale,0,0),.Identity,false);
		Check(world.ProbeBodyContacts(first,contacts) == 0, "sensor exit endpoint available without another integration");
		world.BeginContactStep(); world.Step(1.0f/60,out error,out ms);
		Check(error == 0 && world.CollectContacts(events) == 1 && events[0].kind == 1, "next real step retains legacy exit dispatch");
		world.DestroyBody(second);
	}

	public static int Run()
	{
		sFailed = 0;
		let provider = PhysicsBackends.Find("Jolt",.Three);
		Check(provider != null, "Jolt available");
		if (provider != null) { Probe(provider,1); Probe(provider,0.01f); }
		Console.WriteLine(scope $"D3b contact-probe RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (event reconciliation/coordinator not installed)");
		return sFailed == 0 ? 0 : 1;
	}
}
