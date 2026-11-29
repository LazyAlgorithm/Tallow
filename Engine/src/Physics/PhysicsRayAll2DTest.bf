using System;

namespace Tallow;

/// Provider/query ABI conformance, not authored component or managed exposure.
static class PhysicsRayAll2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b ray-all: {what}"); }
	}
	static uint32 Body(PhysicsWorld2D world, float x, PhysicsShape2D shape, PhysicsMotion motion,
		bool sensor, uint32 layer)
	{
		PhysicsBodyDesc2D desc = .();
		desc.pose.position = .(x,0); desc.shape = shape; desc.motion = motion; desc.sensor = sensor ? 1 : 0;
		PhysicsBodySettings2D settings = .();
		settings.gravityScale = 0; settings.membership = layer; settings.mask = 0;
		return world.CreateConfiguredBody(desc,.Zero,settings);
	}
	static bool Near(float a, float b) => a.IsFinite && Math.Abs(a-b) < 0.0001f;
	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0;
		let world = provider.CreateWorld2D(), other = provider.CreateWorld2D();
		if (world == null || other == null)
		{
			delete world; delete other; Check(false,"provider worlds"); return 1;
		}
		defer { delete world; delete other; }
		Check(world.SetGravity(.Zero) && other.SetGravity(.Zero),"world gravity");
		let far = Body(world,7,.Capsule,.Dynamic,false,0x80000000);
		let sensor = Body(world,4,.Circle,.Kinematic,true,2);
		let first = Body(world,2,.Box,.Static,false,1), tied = Body(world,2,.Box,.Static,false,1);
		let foreign = Body(other,1,.Box,.Static,false,1);
		Check(far != 0 && sensor != 0 && first != 0 && tied != 0 && foreign != 0,"body creation");
		PhysicsQueryHit2D[6] hits = default;
		Span<PhysicsQueryHit2D> empty = default;
		Check(world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,empty) == 4,"count-only query");
		Check(world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,.(&hits[0],1)) == 4 &&
			hits[0].body == first && hits[1].body == 0,"truncation retains nearest prefix");
		Check(world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,hits) == 4 &&
			hits[0].body == first && hits[1].body == tied && hits[2].body == sensor && hits[3].body == far,
			"distance ordering and stable ties");
		for (int i < 4)
		{
			let distance = i < 2 ? 1.5f : i == 2 ? 3.5f : 6.5f;
			Check(Near(hits[i].distance,distance) && Near(hits[i].point.x,distance) &&
				Near(hits[i].point.y,0) && Near(hits[i].normal.x,-1) && Near(hits[i].normal.y,0),"hit geometry");
		}
		Check(world.RaycastAll(.Zero,.(1,0),10,1,0,true,hits) == 2 && hits[0].body == first && hits[1].body == tied &&
			world.RaycastAll(.Zero,.(1,0),10,0x80000000,0,true,hits) == 1 && hits[0].body == far &&
			world.RaycastAll(.Zero,.(1,0),10,0,0,true,hits) == 0,"membership independent of physical masks");
		Check(world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,first,true,hits) == 3 && hits[0].body == tied &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,false,hits) == 3 && hits[2].body == far,"exclude and sensors");
		Check(other.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,hits) == 1 && hits[0].body == foreign,
			"world isolation");
		Check(world.RaycastAll(.Zero,.(1,0),1.5f,1,0,true,hits) == 2 &&
			world.RaycastAll(.(2,0),.(1,0),1,1,0,true,hits) == 2 && Near(hits[0].distance,0),"endpoint and interior origin");
		hits[0].body = 123;
		Check(world.RaycastAll(.Zero,.Zero,10,uint32.MaxValue,0,true,hits) == -1 && hits[0].body == 123 &&
			world.RaycastAll(.Zero,.(2,0),10,uint32.MaxValue,0,true,hits) == -1 && hits[0].body == 123 &&
			world.RaycastAll(.Zero,.(1,0),0,uint32.MaxValue,0,true,hits) == -1 && hits[0].body == 123 &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,foreign,true,hits) == -1 && hits[0].body == 123,
			"invalid queries retain caller buffer");
		Check(world.SetPose(far,.() { position = .(3,0), angle = 0 }) &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,hits) == 4 && hits[2].body == far &&
			world.SetCollisionFilter(first,8,0) && world.RaycastAll(.Zero,.(1,0),10,1,0,true,hits) == 1 &&
			hits[0].body == tied && world.SetSensor(sensor,false) &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,false,hits) == 4,"live pose/filter/sensor changes");
		Check(world.Step(1.0f/60) && world.SleepOperation(far,0),"sleep setup");
		let eventCount = world.PairEvents(default);
		Check(world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,hits) == 4 &&
			world.SleepOperation(far,2) && world.PairEvents(default) == eventCount,"queries preserve sleep/events");
		Check(world.DestroyBody(first) && world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,hits) == 3 &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,first,true,hits) == -1,"destroyed exclusion rejected");
		Check(world.DestroyBody(tied) && world.DestroyBody(sensor) && world.DestroyBody(far) &&
			world.RaycastAll(.Zero,.(1,0),10,uint32.MaxValue,0,true,empty) == 0,"empty teardown query");
		Console.WriteLine(scope $"D3b ray-all RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
