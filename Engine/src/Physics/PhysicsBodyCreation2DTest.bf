using System;

namespace Tallow;

static class PhysicsBodyCreation2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b body-creation: {what}"); }
	}

	public static int Run()
	{
		sFailed = 0;
		let scene = scope Scene(), peer = scope Scene(), stopped = scope Scene();
		let actor = scene.CreateGameObject("transactional mixed body");
		let foreign = peer.CreateGameObject("foreign body");
		let body = actor.AddComponent<Rigidbody2D>(); let collider = actor.AddComponent<Collider2D>();
		let spatial = actor.AddComponent<Rigidbody>(); spatial.useGravity = false; actor.AddComponent<BoxCollider>();
		body.mass = 4; collider.frictionCombine = .Maximum; collider.restitutionCombine = .Multiply;
		actor.Transform.Position = .(2,3,7);
		scene.StartPlay(); peer.StartPlay(); spatial.EnsureBody();
		if (scene.Physics2D == null || peer.Physics2D == null) { Check(false,"provider"); return sFailed; }
		let world = scene.Physics2D;
		Check(world.SetGravity(.Zero),"gravity setup");
		let version = actor.Transform.Version;
		PhysicsPreparedBody2D p = default;
		Check(PhysicsBodyPreparation2D.Prepare(actor.Transform,body.Data,collider.Data,out p) == .None,"prepare authored settings");
		PhysicsBodyReference2D reference = default; uint32 recovery = 123;
		Check(PhysicsBodyCreation2D.Create(null,actor,p,.Dynamic,out reference,out recovery) == .ProviderUnavailable &&
			reference == default && recovery == 0,"null scene clears outputs");
		Check(PhysicsBodyCreation2D.Create(stopped,actor,p,.Dynamic,out reference,out recovery) == .ProviderUnavailable,
			"missing provider");
		Check(PhysicsBodyCreation2D.Create(scene,null,p,.Dynamic,out reference,out recovery) == .InvalidObject &&
			PhysicsBodyCreation2D.Create(scene,foreign,p,.Dynamic,out reference,out recovery) == .InvalidObject,
			"null and foreign object rejected");
		let dead = scene.CreateGameObject("destroyed body"); scene.Destroy(dead);
		Check(PhysicsBodyCreation2D.Create(scene,dead,p,.Dynamic,out reference,out recovery) == .InvalidObject,"destroyed object rejected");
		scene.World.DeferBegin();
		Check(PhysicsBodyCreation2D.Create(scene,actor,p,.Dynamic,out reference,out recovery) == .DeferredWorld,"deferred publication refused");
		scene.World.DeferEnd();
		Check(PhysicsBodyCreation2D.Create(scene,actor,p,(.)99,out reference,out recovery) == .InvalidMotion &&
			reference == default && recovery == 0 && scene.Bodies2D.Count == 0,"invalid effective motion leaves no assignment");
		for (int fault < 3)
		{
			var invalid = p;
			if (fault == 0) invalid.settings.mass = float.NaN;
			if (fault == 1) invalid.frictionCombine = (.)99;
			if (fault == 2) invalid.restitutionCombine = (.)99;
			Check(PhysicsBodyCreation2D.Create(scene,actor,invalid,.Dynamic,out reference,out recovery) == .ProviderFailure &&
				reference == default && recovery == 0 && scene.Bodies2D.Count == 0 &&
				!scene.World.Has<PhysicsBodyBinding2D>(actor.Entity),"creation/configuration failure never publishes partial assignment");
			Check(!world.RaycastHit(.(2,10),.(0,-1),20,uint32.MaxValue,0,true,?),"failed transaction leaves no queryable body");
		}
		for (int motion < 3)
		{
			Entity entity = .Null;
			Check(PhysicsBodyCreation2D.Create(scene,actor,p,(.)motion,out reference,out recovery) == .None &&
				recovery == 0 && scene.Bodies2D.TryResolve(reference,out entity) && entity.id == actor.Entity.id &&
				scene.Bodies2D.Count == 1,"successful retry publishes complete same-entity assignment");
			let owned = reference;
			Check((world.BodyStatus(owned.body) & (motion == (int)PhysicsMotion.Dynamic ? 4 : motion == (int)PhysicsMotion.Kinematic ? 8 : 16)) != 0 &&
				p.body.motion == .Dynamic && body.bodyType == .Dynamic,"effective type overrides provider input without changing authored dynamic selection");
			Check(PhysicsBodyCreation2D.Create(scene,actor,p,.Dynamic,out reference,out recovery) == .ObjectAlreadyBound &&
				reference == default && recovery == 0 && scene.Bodies2D.TryResolve(owned,?),"duplicate refuses creation and preserves original assignment");
			PhysicsQueryHit2D hit = default;
			Check(world.RaycastHit(.(2,10),.(0,-1),20,uint32.MaxValue,0,true,out hit) && hit.body == owned.body &&
				Math.Abs(hit.distance-6.5f) < 0.001f && !peer.Bodies2D.TryResolve(owned,?),"query resolves only within owning dimension/run");
			PhysicsVelocity2D velocity = default;
			if (motion == (int)PhysicsMotion.Dynamic)
				Check(world.Push(owned.body,1,.(8,0)) && world.GetVelocity(owned.body,out velocity) &&
					Math.Abs(velocity.linear.x-2) < 0.001f,"created mass affects actual impulse");
			else Check(!world.Push(owned.body,1,.(8,0)),"effective follower/static rejects impulse");
			Check(world.DestroyBody(owned.body) && scene.Bodies2D.Unbind(actor.Entity,owned) &&
				!scene.Bodies2D.TryResolve(owned,?),"caller tears down exact assignment");
		}
		// Independent numerical checks ensure both combine rules reached creation.
		PhysicsBodyDesc2D floorDesc = .(); floorDesc.halfExtents = .(100,0.5f);
		PhysicsBodySettings2D floorSettings = .(); floorSettings.friction = 0.2f; floorSettings.restitution = 0.2f;
		let floor = world.CreateConfiguredBody(floorDesc,.Zero,floorSettings);
		p.body.pose.position = .(0,1); p.settings.freezeRotation = 1; p.settings.friction = 0.8f; p.settings.restitution = 0.8f;
		Check(PhysicsBodyCreation2D.Create(scene,actor,p,.Dynamic,out reference,out recovery) == .None,"create configured material body");
		Check(world.SetGravity(.(0,-10)),"material gravity");
		for (int tick < 180) Check(world.Step(1.0f/60),"material settle");
		Check(world.SetVelocity(reference.body,.() { linear = .(4,0) }),"material slide");
		for (int tick < 12) Check(world.Step(1.0f/60),"material slide solve");
		PhysicsVelocity2D actual = default;
		Check(world.GetVelocity(reference.body,out actual) && Math.Abs(actual.linear.x-(4-0.8f*2)) < 0.035f,
			"Maximum friction applied before publication");
		Check(world.SetGravity(.Zero) && world.SetPose(reference.body,.() { position = .(0,3) }) &&
			world.SetVelocity(reference.body,.() { linear = .(0,-5) }),"material impact");
		float peak = 0;
		for (int tick < 60)
		{
			Check(world.Step(1.0f/60) && world.GetVelocity(reference.body,out actual),"material rebound solve");
			peak = Math.Max(peak,actual.linear.y);
		}
		Check(Math.Abs(peak-0.16f*5) < 0.035f,"Multiply restitution applied independently before publication");
		Check(world.DestroyBody(floor) && world.DestroyBody(reference.body) && scene.Bodies2D.Unbind(actor.Entity,reference),"material teardown");
		Check(actor.Transform.Version == version && actor.Transform.Position == .(2,3,7) && spatial.HasBody &&
			body.SimulationStatus == .SynchronizationPending,"transaction never writes shared pose or claims authored synchronization");
		Check(PhysicsBodyCreation2D.Create(scene,actor,p,.Dynamic,out reference,out recovery) == .None,"assignment before world retirement");
		let retired = reference;
		scene.StopPlay(); scene.StartPlay();
		Check(!scene.Bodies2D.TryResolve(retired,?) && scene.Bodies2D.Count == 0 &&
			PhysicsBodyCreation2D.Create(scene,actor,p,.Dynamic,out reference,out recovery) == .None &&
			reference.worldGeneration != retired.worldGeneration,"restart retires references and permits fresh creation");
		Console.WriteLine(scope $"D3b body-creation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (synchronizer/coordinator not installed)");
		return sFailed;
	}
}
