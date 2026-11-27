using System;

namespace Tallow;

static class PhysicsBodyOwnership2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b body-ownership: {what}"); }
	}

	static PhysicsPreparedBody2D Prepare(GameObject obj)
	{
		let body = obj.GetComponent<Rigidbody2D>(); let collider = obj.GetComponent<Collider2D>();
		PhysicsPreparedBody2D p = default;
		Check(PhysicsBodyPreparation2D.Prepare(obj.Transform,body.Data,collider.Data,out p) == .None,"prepare");
		return p;
	}

	// Real native world, deterministic failures only at the lifetime boundary.
	class FaultWorld : Rapier2DPhysicsWorld
	{
		public bool refuseDestroy, refuseCombine;
		public int destroyCalls, stepCalls;
		public this() : base(null,Rapier2DNative.tn_physics2d_new()) { }
		public override bool DestroyBody(uint32 body)
		{
			destroyCalls++;
			return !refuseDestroy && base.DestroyBody(body);
		}
		public override bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine rule) =>
			!refuseCombine && base.SetRestitutionCombine(body,rule);
		public override bool Step(float dt) { stepCalls++; return base.Step(dt); }
	}

	static GameObject Actor(Scene scene)
	{
		let obj = scene.CreateGameObject("owned mixed actor");
		obj.Transform.Position = .(2,3,7);
		obj.AddComponent<Rigidbody2D>(); obj.AddComponent<Collider2D>();
		let spatial = obj.AddComponent<Rigidbody>(); spatial.useGravity = false; obj.AddComponent<BoxCollider>();
		return obj;
	}

	static void Lifecycle()
	{
		let scene = scope Scene(), peer = scope Scene();
		let obj = Actor(scene), other = Actor(peer);
		let p = Prepare(obj);
		let owner = scene.OwnedBodies2D;
		PhysicsBodyReference2D reference = default;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .NotPlaying && reference == default,"creation requires play");
		scene.StartPlay(); peer.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false,"provider"); return; }
		Check(owner.Create(null,p,.Dynamic,out reference) == .InvalidComponents &&
			owner.Create(other,p,.Dynamic,out reference) == .InvalidComponents,"null/foreign refused");
		obj.GetComponent<Collider2D>().enabled = false;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .InvalidComponents,"disabled component refused");
		obj.GetComponent<Collider2D>().enabled = true; obj.SetActive(false);
		Check(owner.Create(obj,p,.Dynamic,out reference) == .InvalidComponents,"inactive object refused");
		obj.SetActive(true);
		obj.GetComponent<Rigidbody>().EnsureBody();
		let version = obj.Transform.Version;
		var invalid = p; invalid.frictionCombine = (.)99;
		Check(owner.Create(obj,invalid,.Dynamic,out reference) == .CreationFailed && reference == default &&
			owner.LastCreationError == .ProviderFailure && owner.Count == 0,"ordinary rollback retains no ownership");
		scene.World.DeferBegin();
		Check(owner.Create(obj,p,.Dynamic,out reference) == .DeferredWorld && owner.Sweep() == .DeferredWorld,"deferred ownership refused");
		scene.World.DeferEnd();
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None && owner.Count == 1 &&
			scene.World.Get<PhysicsOwnedBody2D>(obj.Entity).reference == reference,"owned state on same entity");
		let first = reference;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .AlreadyOwned && reference == default &&
			owner.Release(default) == .InvalidReference,"duplicate/stale request preserves ownership");
		scene.World.DeferBegin();
		Check(owner.Release(first) == .DeferredWorld && world.BodyStatus(first.body) >= 0,"deferred release preserves body");
		scene.World.DeferEnd();
		Check(scene.Bodies2D.Bind(obj,first.body,out reference) == .None && reference == first,"owned idempotent binding");
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		Check(!saved.Contains("PhysicsOwnedBody2D") && !saved.Contains("bindingGeneration") && saved.Contains("Rigidbody2D"),"ownership never serialized");
		Check(owner.Release(first) == .None && owner.Count == 0 && scene.Bodies2D.Count == 0 &&
			world.BodyStatus(first.body) < 0 && !obj.HasComponent<PhysicsOwnedBody2D>() &&
			owner.Release(first) == .InvalidReference,"exact release clears provider/registry/runtime state once");
		Check(obj.Transform.Version == version && obj.Transform.Position == .(2,3,7) && obj.GetComponent<Rigidbody>().HasBody,
			"creation/release preserve shared Transform and real 3D body");
		for (int reason < 9)
		{
			let actor = Actor(scene); let parent = scene.CreateGameObject("parent");
			actor.Transform.SetParent(parent.Transform,true);
			let prepared = Prepare(actor);
			Check(owner.Create(actor,prepared,.Dynamic,out reference) == .None,"lifecycle creation");
			let owned = reference;
			if (reason == 0) actor.GetComponent<Rigidbody2D>().enabled = false;
			if (reason == 1) actor.GetComponent<Collider2D>().enabled = false;
			if (reason == 2) actor.RemoveComponent<Rigidbody2D>();
			if (reason == 3) actor.RemoveComponent<Collider2D>();
			if (reason == 4) parent.SetActive(false);
			if (reason == 5) scene.Destroy(actor);
			if (reason == 6) scene.DestroyImmediate(actor);
			if (reason == 7) actor.RemoveComponent<PhysicsOwnedBody2D>();
			if (reason == 8) Check(world.DestroyBody(owned.body),"external provider removal");
			scene.FixedUpdate();
			Check(owner.Count == 0 && world.BodyStatus(owned.body) < 0 && !scene.Bodies2D.TryResolve(owned,?) &&
				owner.Release(owned) == .InvalidReference,"fixed pipeline releases removed/disabled/dead/missing state before solve");
			if (reason < 2)
			{
				actor.GetComponent<Rigidbody2D>().enabled = true; actor.GetComponent<Collider2D>().enabled = true;
				Check(owner.Create(actor,prepared,.Dynamic,out reference) == .None && reference != owned &&
					owner.Release(owned) == .InvalidReference && scene.Bodies2D.TryResolve(reference,?),"reenable explicit creation rejects old teardown");
				Check(owner.Release(reference) == .None,"reenabled teardown");
			}
		}
		// External unbind cannot transfer a native body still owned by the scene.
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None,"reserved creation");
		let reserved = reference; let replacement = scene.CreateGameObject("replacement");
		Check(scene.Bodies2D.Unbind(obj.Entity,reserved) &&
			scene.Bodies2D.Bind(replacement,reserved.body,out reference) == .BodyOwned && reference == default &&
			scene.Bodies2D.Bind(obj,reserved.body,out reference) == .BodyOwned,"reservation prevents reassignment after unbind");
		Check(owner.Sweep() == .None && world.BodyStatus(reserved.body) < 0,"unbound ownership cleaned without native leak");
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None,"stop creation");
		let retired = reference;
		scene.StopPlay();
		Check(owner.Count == 0 && scene.Physics2D == null && !obj.HasComponent<PhysicsOwnedBody2D>() &&
			owner.Release(retired) == .InvalidReference,"stop clears ownership before world retirement");
		scene.StartPlay();
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None && reference.worldGeneration != retired.worldGeneration &&
			owner.Release(retired) == .InvalidReference && scene.Bodies2D.TryResolve(reference,?),"restart assignment protected from retired teardown");
		scene.Clear();
		Check(scene.IsPlaying && scene.Physics2D != null && owner.Count == 0 && scene.World.Count<PhysicsOwnedBody2D>() == 0,
			"clear during play retires ownership and creates independent fresh world");
	}

	static void Recovery()
	{
		let scene = scope Scene(); let obj = Actor(scene); let p = Prepare(obj); scene.StartPlay();
		delete scene.Physics2D;
		let world = new FaultWorld(); scene.[Friend]Physics2D = world;
		let owner = scene.OwnedBodies2D;
		PhysicsBodyReference2D reference = default;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None,"fault world creation");
		let owned = reference;
		world.refuseDestroy = true;
		Check(owner.Release(owned) == .ProviderFailure && owner.Count == 1 && world.BodyStatus(owned.body) >= 0 &&
			scene.Bodies2D.TryResolve(owned,?) && obj.HasComponent<PhysicsOwnedBody2D>(),"provider failure retains complete ownership for retry");
		scene.FixedUpdate();
		Check(world.stepCalls == 0 && owner.Count == 1 && scene.Contacts2D.Tick == 0,
			"failed explicit release retries while enabled and withholds integration/contact publication");
		world.refuseDestroy = false;
		Check(owner.Release(owned) == .None && owner.Count == 0,"release retry succeeds");
		world.refuseCombine = true; world.refuseDestroy = true;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .RollbackPending && reference == default &&
			owner.LastCreationError == .RollbackFailed && owner.Count == 1 && scene.Bodies2D.Count == 0 &&
			!obj.HasComponent<PhysicsOwnedBody2D>(),"partial rollback retained privately, never published as active");
		PhysicsQueryHit2D hit = default;
		Check(world.RaycastHit(.(2,10),.(0,-1),20,uint32.MaxValue,0,true,out hit),"partial body still exists");
		Check(scene.Bodies2D.Bind(obj,hit.body,out reference) == .BodyOwned && owner.Sweep() == .ProviderFailure &&
			owner.Count == 1 && owner.Create(obj,p,.Dynamic,out reference) == .AlreadyOwned,"partial cannot be adopted or duplicated and failed retry retained");
		scene.FixedUpdate();
		Check(world.stepCalls == 0 && scene.Contacts2D.Tick == 0,"partial rollback failure never participates in another solve");
		world.refuseDestroy = false;
		scene.FixedUpdate();
		Check(world.stepCalls == 1 && scene.Contacts2D.Tick == 1 && owner.Count == 0 && world.BodyStatus(hit.body) < 0,
			"fixed pipeline destroys recovered partial and resumes exactly one solve");
		world.refuseCombine = false;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .None,"creation after recovery");
		let current = reference;
		// A borrowed-registry reset retires authority, even if the provider lives.
		scene.Bodies2D.Clear();
		let replacement = scene.CreateGameObject("new assignment after registry retirement");
		Check(scene.Bodies2D.Bind(replacement,current.body,out reference) == .None,"replacement in new registry scope");
		let calls = world.destroyCalls;
		Check(owner.Release(current) == .WorldChanged && owner.Sweep(true) == .WorldChanged &&
			world.destroyCalls == calls && world.BodyStatus(current.body) >= 0 && scene.Bodies2D.TryResolve(reference,?),
			"retired ownership never destroys replacement assignment or touches provider");
		scene.StopPlay(); // Reports WorldChanged, then whole-world disposal is authoritative.
		Check(owner.Count == 0 && scene.Physics2D == null && !obj.HasComponent<PhysicsOwnedBody2D>(),"failed cleanup retires safely with provider disposal");
	}

	static void ContactsAndBorrowedBodies()
	{
		let scene = scope Scene(); scene.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false,"contact provider"); return; }
		world.SetGravity(.Zero);
		let obj = Actor(scene); let p = Prepare(obj);
		let sensorObject = scene.CreateGameObject("borrowed sensor");
		PhysicsBodyDesc2D desc = .(); desc.pose.position = p.body.pose.position; desc.sensor = 1;
		let sensor = world.CreateBody(desc);
		PhysicsBodyReference2D borrowed = default, owned = default;
		Check(scene.Bodies2D.Bind(sensorObject,sensor,out borrowed) == .None &&
			scene.OwnedBodies2D.Create(obj,p,.Dynamic,out owned) == .None,"borrowed and owned endpoints");
		let joint = world.CreateJoint(sensor,owned.body,.Hinge,.Zero,.Zero,0,0,0,true);
		Check(joint != 0,"connected native joint");
		scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 1 && scene.Contacts2D.TransitionCount == 1,"owned Enter published");
		obj.GetComponent<Collider2D>().enabled = false;
		scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 0 && scene.Contacts2D.TransitionCount == 1,"owned teardown publishes one Exit");
		if (scene.Contacts2D.TransitionCount == 1)
		{
			let exit = scene.World.Get<PhysicsContactTransition2D>(scene.Contacts2D.TransitionAt(0));
			let reference = exit.contact.bodyA == owned.body ? exit.entities.referenceA : exit.entities.referenceB;
			Check(exit.phase == .Exit && exit.removed && reference == owned && !scene.Bodies2D.TryResolve(reference,?),
				"Exit retains historical complete owned assignment after release");
		}
		Check(world.ConfigureJoint(joint,.()) == .InvalidJoint && world.BodyStatus(sensor) >= 0 &&
			scene.Bodies2D.TryResolve(borrowed,?) && scene.Bodies2D.Count == 1 && scene.OwnedBodies2D.Count == 0,
			"owned endpoint releases its native joint without claiming borrowed peer");
		Check(scene.OwnedBodies2D.Sweep(true) == .None && world.BodyStatus(sensor) >= 0,"ownership sweep never destroys borrowed provider bodies");
	}

	public static int Run()
	{
		sFailed = 0; Lifecycle(); Recovery(); ContactsAndBorrowedBodies();
		Console.WriteLine(scope $"D3b body-ownership RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (automatic creation/coordinator pending)");
		return sFailed;
	}
}
