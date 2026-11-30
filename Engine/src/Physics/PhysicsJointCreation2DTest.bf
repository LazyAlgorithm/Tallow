using System;

namespace Tallow;

static class PhysicsJointCreation2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b joint-creation: {what}"); }
	}

	public static int Run()
	{
		sFailed = 0;
		let scene = scope Scene(), peer = scope Scene();
		let a = scene.CreateGameObject("joint anchor"), b = scene.CreateGameObject("joint dynamic");
		let foreign = peer.CreateGameObject("foreign endpoint");
		a.AddComponent<Rigidbody2D>(); b.AddComponent<Rigidbody2D>();
		let spatial = b.AddComponent<Rigidbody>(); spatial.useGravity = false;
		b.AddComponent<BoxCollider>();
		// The coexisting 3D body is not the pose owner in this planar gate.
		b.Transform.physicsPoseOwner = .Physics2D;
		scene.StartPlay(); peer.StartPlay();
		if (scene.Physics2D == null || peer.Physics2D == null) { Check(false,"provider"); return sFailed; }
		spatial.EnsureBody();
		let world = scene.Physics2D;
		world.SetGravity(.Zero);
		PhysicsBodyDesc2D desc = .(); let ia = world.CreateBody(desc);
		desc.motion = .Dynamic; let ib = world.CreateBody(desc);
		let ip = peer.Physics2D.CreateBody(desc);
		PhysicsBodyReference2D ra = .(), rb = .(), rp = .();
		Check(scene.Bodies2D.Bind(a,ia,out ra) == .None && scene.Bodies2D.Bind(b,ib,out rb) == .None &&
			peer.Bodies2D.Bind(foreign,ip,out rp) == .None,"scoped endpoint setup");
		let va = a.Transform.Version, vb = b.Transform.Version;
		uint32 joint = 123;
		PhysicsPreparedJoint2D p = default;
		for (int kind < 5)
		{
			Check(world.SetPose(ib,.()) && world.SetVelocity(ib,.()),"reset independent trial");
			Joint2DData data = .(); data.kind = (.)kind;
			data.limitEnabled = kind == 1 || kind == 2; data.minimum = -0.25f; data.maximum = 0.5f;
			data.motorEnabled = data.limitEnabled; data.targetVelocity = 2; data.motorDamping = 20; data.maxForce = 100;
			if (kind == 1) { data.minimum = -15; data.maximum = 30; data.targetVelocity = 180; }
			Check(PhysicsJointPreparation2D.Prepare(a.Transform,b.Transform,data,out p) == .None &&
				PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .None && joint != 0,"all kinds create from prepared settings");
			for (int tick < 240) Check(world.Step(1.0f/60),"created joint solve");
			PhysicsPose2D solved = default;
			Check(world.GetPose(ib,out solved),"created joint readback");
			if (kind == 1) Check(Math.Abs(solved.angle-30*Mathf.Deg2Rad) < 0.02f,"creation applies hinge motor and degree-authored limit before returning");
			if (kind == 2) Check(Math.Abs(solved.position.x-0.5f) < 0.02f && Math.Abs(solved.position.y) < 0.01f,
				"creation applies slider motor and world-metre limit before returning");
			Check(world.DestroyJoint(joint) && !world.DestroyJoint(joint),"exact teardown");
		}
		Joint2DData hinge = .(); hinge.kind = .Hinge;
		Check(PhysicsJointPreparation2D.Prepare(a.Transform,b.Transform,hinge,out p) == .None,"hinge preparation");
		Check(PhysicsJointCreation2D.Create(null,ra,rb,p,out joint) == .ProviderUnavailable && joint == 0,"null scene clears output");
		let stopped = scope Scene();
		Check(PhysicsJointCreation2D.Create(stopped,ra,rb,p,out joint) == .ProviderUnavailable && joint == 0,"missing provider");
		Check(PhysicsJointCreation2D.Create(scene,ra,rp,p,out joint) == .InvalidEndpoint && joint == 0,"foreign scene reference rejected");
		Check(PhysicsJointCreation2D.Create(scene,ra,ra,p,out joint) == .SameEndpoint && joint == 0,"self constraint rejected");
		scene.World.DeferBegin();
		Check(PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .DeferredWorld && joint == 0,"deferred ECS mutation refused");
		scene.World.DeferEnd();
		Check(world.SetMotion(ib,.Kinematic) &&
			PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .NoDynamicEndpoint && joint == 0,
			"effective follower motion rejects constraint despite authored dynamic type");
		Check(world.SetMotion(ib,.Dynamic),"restore effective motion");
		var invalid = p; invalid.kind = .Spring; invalid.controls.motorEnabled = 1;
		Check(PhysicsJointCreation2D.Create(scene,ra,rb,invalid,out joint) == .InvalidSettings && joint == 0,"unsupported controls rejected before creation");
		invalid = p; invalid.kind = .Slider; invalid.axisA = .Zero;
		Check(PhysicsJointCreation2D.Create(scene,ra,rb,invalid,out joint) == .ProviderFailure && joint == 0,"provider creation refusal clears output");
		let stale = rb;
		Check(scene.Bodies2D.Unbind(b.Entity,rb) && scene.Bodies2D.Bind(b,ib,out rb) == .None &&
			PhysicsJointCreation2D.Create(scene,ra,stale,p,out joint) == .InvalidEndpoint && joint == 0,
			"same-body reassignment retires old endpoint");
		p.controls.minimum = float.NaN;
		Check(PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .InvalidSettings && joint == 0,
			"configuration failure rolls back newly created hinge");
		Check(world.SetPose(ib,.()) && world.SetVelocity(ib,.()) && world.Push(ib,1,.(10,0)),"rollback probe impulse");
		for (int tick < 30) Check(world.Step(1.0f/60),"rollback probe solve");
		PhysicsPose2D pose = default;
		Check(world.GetPose(ib,out pose) && pose.position.x > 1,"failed hinge leaves no constraint resisting free translation");
		Check(world.SetPose(ib,.()) && world.SetVelocity(ib,.()),"restore probe pose");
		Check(PhysicsJointPreparation2D.Prepare(a.Transform,b.Transform,hinge,out p) == .None &&
			PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .None && world.Push(ib,1,.(10,0)),"retry creates valid constraint");
		for (int tick < 30) Check(world.Step(1.0f/60),"valid hinge probe solve");
		Check(world.GetPose(ib,out pose) && Math.Abs(pose.position.x) < 0.01f,"successful retry constrains translation");
		Check(world.DestroyBody(ib) && !world.DestroyJoint(joint) &&
			PhysicsJointCreation2D.Create(scene,ra,rb,p,out joint) == .InvalidEndpoint && joint == 0,"destroyed endpoint retires joint and rejects recreation");
		Check(a.Transform.Version == va && b.Transform.Version == vb && spatial.HasBody &&
			b.GetComponent<Rigidbody2D>().SimulationStatus == .SynchronizationPending,"creation never commits shared pose or claims authored synchronization");
		let retired = ra;
		scene.StopPlay(); scene.StartPlay();
		Check(PhysicsJointCreation2D.Create(scene,retired,rb,p,out joint) == .InvalidEndpoint && joint == 0,"retired run rejected");
		Console.WriteLine(scope $"D3b joint-creation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (pose coordinator pending)");
		return sFailed;
	}
}
