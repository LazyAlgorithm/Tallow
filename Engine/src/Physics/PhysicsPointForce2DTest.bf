using System;

namespace Tallow;

/// Internal planar action contract; authored bodies/authority/managed APIs remain pending.
static class PhysicsPointForce2DTest
{
	static int sFailed;
	const float Dt = 1.0f/60;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b point forces: {what}"); }
	}
	static bool Near(float a, float b) => a.IsFinite && Math.Abs(a-b) < 0.0002f;
	static uint32 Body(PhysicsWorld2D world, PhysicsMotion motion = .Dynamic)
	{
		PhysicsBodyDesc2D desc = .();
		desc.motion = motion; desc.shape = .Circle; desc.radius = 0.5f;
		desc.pose = .() { position = .(3,4), angle = Math.PI_f/2 };
		PhysicsBodySettings2D settings = .();
		settings.mass = 2; settings.linearDamping = 0; settings.angularDamping = 0;
		return world.CreateConfiguredBody(desc,.(2,0),settings);
	}
	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0;
		let world = provider.CreateWorld2D(), reference = provider.CreateWorld2D();
		if (world == null || reference == null)
		{
			delete world; delete reference; Check(false,"provider worlds"); return 1;
		}
		defer { delete world; delete reference; }
		Check(world.SetGravity(.Zero) && reference.SetGravity(.Zero),"independent gravity");
		let body = Body(world), other = Body(reference);
		Check(body != 0 && other != 0,"offset circle bodies");
		PhysicsVelocity2D velocity = default;
		Check(world.PushAtPoint(body,1,.(2,0),.(3,6)) && world.GetVelocity(body,out velocity) &&
			Near(velocity.linear.x,1) && Near(velocity.angular,0),"impulse at rotated COM has no torque");
		Check(world.SetVelocity(body,default) && world.PushAtPoint(body,1,.(2,0),.(3,7)) &&
			world.GetVelocity(body,out velocity) && Near(velocity.linear.x,1) && Near(velocity.angular,-8),
			"world lever arm and circle inertia set signed angular impulse");
		Check(world.SetMass(body,4) && world.SetVelocity(body,default) &&
			world.PushAtPoint(body,1,.(2,0),.(3,7)) && world.GetVelocity(body,out velocity) &&
			Near(velocity.linear.x,0.5f) && Near(velocity.angular,-4),"live mass updates point impulse response");
		Check(world.SetMass(body,2) && world.SetVelocity(body,default),"reset for force comparison");
		Check(world.PushAtPoint(body,0,.(2,0),.(3,7)) && reference.Push(other,0,.(2,0)) &&
			reference.Push(other,2,.(-2,0)),"point force equals central force plus signed torque");
		Check(!world.PushAtPoint(body,2,.(1,2),.(3,4)) &&
			!world.PushAtPoint(body,0,.(float.NaN,0),.(3,4)) &&
			!world.PushAtPoint(body,1,.(1,0),.(float.PositiveInfinity,0)) &&
			!world.PushAtPoint(other,0,.(1,2),.(3,4)) &&
			world.PrepareQueries(),"rejected calls and queries preserve queued force");
		for (int tick < 5)
		{
			Check(world.Step(Dt) && reference.Step(Dt),"integrate once");
			PhysicsVelocity2D expected = default;
			Check(world.GetVelocity(body,out velocity) && reference.GetVelocity(other,out expected) &&
				Near(velocity.linear.x,expected.linear.x) && Near(velocity.linear.y,expected.linear.y) &&
				Near(velocity.angular,expected.angular) && Near(velocity.linear.x,Dt) && Near(velocity.angular,-8*Dt),
				"force and torque reset after one tick and match independent reference");
		}
		Check(world.SetVelocity(body,default) && world.SleepOperation(body,0),"sleep before invalid action");
		Check(!world.PushAtPoint(body,-1,.Zero,.Zero) && world.SleepOperation(body,2),"rejected action preserves sleep");
		Check(world.PushAtPoint(body,1,.(2,0),.(3,7)) && !world.SleepOperation(body,2),"point impulse wakes body");
		Check(world.SetFreezeRotation(body,true) && world.PushAtPoint(body,1,.(2,0),.(3,7)) &&
			world.GetVelocity(body,out velocity) && Near(velocity.angular,0),"angular lock clamps point torque");
		let fixedBody = Body(world,.Static), kinematic = Body(world,.Kinematic);
		Check(!world.PushAtPoint(fixedBody,0,.(2,0),.(3,7)) &&
			!world.PushAtPoint(kinematic,1,.(2,0),.(3,7)),"nondynamic actions refused");
		Check(world.DestroyBody(body) && !world.PushAtPoint(body,1,.(2,0),.(3,7)) &&
			!world.PushAtPoint(0,0,.Zero,.Zero),"stale and invalid handles refused");
		Console.WriteLine(sFailed == 0 ? "D3b point-forces RESULT PASS" : "D3b point-forces RESULT FAIL");
		return sFailed == 0 ? 0 : 1;
	}
}
