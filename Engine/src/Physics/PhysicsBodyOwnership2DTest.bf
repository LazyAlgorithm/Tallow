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
	class FaultWorld : PhysicsFaultWorld2D
	{
		public bool refuseDestroy, refuseCombine, refuseJointDestroy;
		public int destroyCalls, stepCalls, settingsCalls;
		public int failSetting = -1;
		public bool failAfterSetting;
		public this(PhysicsWorld2D world) : base(world) { }
		public override bool DestroyBody(uint32 body)
		{
			destroyCalls++;
			return !refuseDestroy && base.DestroyBody(body);
		}
		
		public override bool SetMass(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 0 && !failAfterSetting) return false;
			let result = base.SetMass(body,value);
			return result && failSetting != 0;
		}
		public override bool SetGravityScale(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 1 && !failAfterSetting) return false;
			let result = base.SetGravityScale(body,value);
			return result && failSetting != 1;
		}
		public override bool SetLinearDamping(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 2 && !failAfterSetting) return false;
			let result = base.SetLinearDamping(body,value);
			return result && failSetting != 2;
		}
		public override bool SetAngularDamping(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 3 && !failAfterSetting) return false;
			let result = base.SetAngularDamping(body,value);
			return result && failSetting != 3;
		}
		public override bool SetAllowSleep(uint32 body, bool value)
		{
			settingsCalls++;
			if (failSetting == 4 && !failAfterSetting) return false;
			let result = base.SetAllowSleep(body,value);
			return result && failSetting != 4;
		}
		public override bool SetContinuous(uint32 body, bool value)
		{
			settingsCalls++;
			if (failSetting == 5 && !failAfterSetting) return false;
			let result = base.SetContinuous(body,value);
			return result && failSetting != 5;
		}
		public override bool SetFreezeRotation(uint32 body, bool value)
		{
			settingsCalls++;
			if (failSetting == 6 && !failAfterSetting) return false;
			let result = base.SetFreezeRotation(body,value);
			return result && failSetting != 6;
		}
		public override bool SetCollisionFilter(uint32 body, uint32 membership, uint32 mask)
		{
			settingsCalls++;
			if (failSetting == 7 && !failAfterSetting) return false;
			let result = base.SetCollisionFilter(body,membership,mask);
			return result && failSetting != 7;
		}
		public override bool SetFriction(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 8 && !failAfterSetting) return false;
			let result = base.SetFriction(body,value);
			return result && failSetting != 8;
		}
		public override bool SetRestitution(uint32 body, float value)
		{
			settingsCalls++;
			if (failSetting == 9 && !failAfterSetting) return false;
			let result = base.SetRestitution(body,value);
			return result && failSetting != 9;
		}
		public override bool SetFrictionCombine(uint32 body, PhysicsMaterialCombine value)
		{
			settingsCalls++;
			if (failSetting == 10 && !failAfterSetting) return false;
			let result = base.SetFrictionCombine(body,value);
			return result && failSetting != 10;
		}
		public override bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine value)
		{
			settingsCalls++;
			if (failSetting == 11 && !failAfterSetting) return false;
			if (refuseCombine) return false;
			let result = base.SetRestitutionCombine(body,value);
			return result && failSetting != 11;
		}
		public override bool SetSensor(uint32 body, bool value)
		{
			settingsCalls++;
			if (failSetting == 12 && !failAfterSetting) return false;
			let result = base.SetSensor(body,value);
			return result && failSetting != 12;
		}
		public override bool DestroyJoint(uint32 joint) => !refuseJointDestroy && base.DestroyJoint(joint);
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
		obj.GetComponent<Rigidbody2D>().enabled = false;
		Check(owner.Create(obj,p,.Dynamic,out reference) == .InvalidComponents,"disabled component refused");
		obj.GetComponent<Rigidbody2D>().enabled = true; obj.SetActive(false);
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
		// The outer mixed actor must not be picked up by automatic synchronization
		// while the explicit loop below asserts exact ledger counts.
		obj.GetComponent<Rigidbody2D>().enabled = false;
		for (int reason < 9)
		{
			let actor = Actor(scene); let parent = scene.CreateGameObject("parent");
			actor.Transform.SetParent(parent.Transform,true);
			let actorId = actor.Id, parentId = parent.Id;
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
			// Losing the collider, the runtime marker or the native body leaves a
			// valid authored body, so automatic synchronization creates a replacement.
			let automatic = reason == 1 || reason == 3 || reason == 7 || reason == 8;
			Check(owner.Count == (automatic ? 1 : 0) && world.BodyStatus(owned.body) < 0 && !scene.Bodies2D.TryResolve(owned,?) &&
				owner.Release(owned) == .InvalidReference,scope $"fixed pipeline releases removed/disabled/dead/missing state before solve (reason {reason}, owned {owner.Count})");
			if (automatic) Check(scene.Bodies2D.Count == 1,"automatic replacement registered once");
			if (reason == 0)
			{
				actor.GetComponent<Rigidbody2D>().enabled = true;
				Check(owner.Create(actor,prepared,.Dynamic,out reference) == .None && reference != owned &&
					owner.Release(owned) == .InvalidReference && scene.Bodies2D.TryResolve(reference,?),"reenable explicit creation rejects old teardown");
				Check(owner.Release(reference) == .None,"reenabled teardown");
			}
			// Automatic replacements and actors from this reason must not leak into
			// the next pass's exact counts.
			// By id: a reason above may already have deleted the object.
			if (let left = scene.FindById(actorId)) scene.DestroyImmediate(left);
			if (let left = scene.FindById(parentId)) scene.DestroyImmediate(left);
			Check(owner.Sweep(true) == .None && owner.Count == 0 && scene.Bodies2D.Count == 0,"lifecycle loop cleanup");
		}
		obj.GetComponent<Rigidbody2D>().enabled = true;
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
		let world = new FaultWorld(scene.Physics2D); scene.[Friend]Physics2D = world;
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
		// Material application still fails, so automatic creation rolls back and the
		// recovered partial is destroyed; the solve stays withheld for retry.
		Check(world.stepCalls == 0 && scene.Contacts2D.Tick == 0 && owner.Count == 0 && world.BodyStatus(hit.body) < 0,
			"fixed pipeline destroys recovered partial and withholds failed automatic creation");
		world.refuseCombine = false;
		scene.FixedUpdate();
		Check(world.stepCalls == 1 && scene.Contacts2D.Tick == 1 && owner.Count == 1 && world.BodyStatus(hit.body) < 0,
			"automatic creation retry resumes exactly one solve");
		Check(owner.Sweep(true) == .None && owner.Count == 0,"automatic replacement cleanup");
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
		for (int edit < 2)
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
			if (edit == 0) obj.GetComponent<Collider2D>().enabled = false;
			else obj.GetComponent<Collider2D>().center = .(2,0);
			scene.FixedUpdate();
			Check(scene.Contacts2D.PairCount == 0 && scene.Contacts2D.TransitionCount == 1,"owned teardown publishes one Exit");
			if (scene.Contacts2D.TransitionCount == 1)
			{
				let exit = scene.World.Get<PhysicsContactTransition2D>(scene.Contacts2D.TransitionAt(0));
				let reference = exit.contact.bodyA == owned.body ? exit.entities.referenceA : exit.entities.referenceB;
				// The provider reports the replaced body as removed; either path keeps
				// the historical assignment for the Exit.
				Check(exit.phase == .Exit && exit.removed && reference == owned && !scene.Bodies2D.TryResolve(reference,?),
					"Exit retains historical complete owned assignment after release");
			}
			Check(world.ConfigureJoint(joint,.()) == .InvalidJoint && world.BodyStatus(sensor) >= 0 &&
				scene.Bodies2D.TryResolve(borrowed,?) && scene.Bodies2D.Count == 2 && scene.OwnedBodies2D.Count == 1,
				"owned endpoint releases its native joint without claiming borrowed peer");
			Check(scene.OwnedBodies2D.Sweep(true) == .None && world.BodyStatus(sensor) >= 0,"ownership sweep never destroys borrowed provider bodies");
		}
	}

	static void Geometry()
	{
		let before = sFailed;
		let scene = scope Scene(); scene.StartPlay();
		let world = new FaultWorld(scene.Physics2D); scene.[Friend]Physics2D = world; world.SetGravity(.Zero);
		let owner = scene.OwnedBodies2D;
		// Every primitive must retire stale dimensions, offsets and invalid frames.
		for (int shape < 3) for (int edit < 10)
		{
			let obj = Actor(scene), parent = scene.CreateGameObject("geometry parent");
			obj.Transform.SetParent(parent.Transform,true);
			let collider = obj.GetComponent<Collider2D>(); collider.shape = (.)shape;
			collider.center = .(0.3f,0.2f);
			obj.GetComponent<Rigidbody>().EnsureBody();
			PhysicsBodyReference2D reference = default;
			Check(owner.Create(obj,Prepare(obj),.Dynamic,out reference) == .None,"geometry creation");
			for (int move < 12)
			{
				parent.Transform.LocalPosition = .(move,-move,move+7);
				parent.Transform.LocalRotation = PhysicsPoseMath.PlanarRotation(move*0.7f);
				Check(owner.Sweep() == .None && owner.Count == 1,"rigid world movement/depth retain geometry");
			}
			if (edit == 0) obj.Transform.LocalScale = .(2,2,1);
			if (edit == 1) parent.Transform.LocalScale = .(2,2,1);
			if (edit == 2) collider.center = .(0.7f,0.2f);
			if (edit == 3) { if (shape == 0) collider.halfExtents = .(2,3); else collider.radius = 2; }
			if (edit == 4) obj.Transform.LocalScale = .(-1,1,1);
			if (edit == 5) parent.Transform.LocalScale = .(0,1,1);
			if (edit == 6) collider.shape = (.)((shape+1)%3);
			if (edit == 7) obj.Transform.LocalRotation = Quaternion.Euler(20,0,0);
			if (edit == 8) { parent.Transform.LocalScale = .(2,3,1); obj.Transform.LocalRotation = PhysicsPoseMath.PlanarRotation(0.5f); }
			if (edit == 9) collider.center = .(float.NaN,0);
			let version = obj.Transform.Version, position = obj.Transform.Position;
			let calls = world.destroyCalls;
			Check(owner.Sweep() == .None && owner.Count == 0 && world.BodyStatus(reference.body) < 0 &&
				!scene.Bodies2D.TryResolve(reference,?) && !obj.HasComponent<PhysicsOwnedBody2D>(),
				"changed shape/scale/offset/reflection or invalid frame retires body");
			Check(owner.Sweep() == .None && world.destroyCalls == calls+1 && obj.Transform.Version == version &&
				obj.Transform.Position == position && obj.GetComponent<Rigidbody>().HasBody,"geometry retirement exactly once preserves shared pose/3D body");
			// Independent cleanup makes pre-fix failures diagnostic rather than cascading.
			if (owner.Count != 0) Check(owner.Release(reference) == .None,"geometry trial cleanup");
			scene.DestroyImmediate(obj); scene.DestroyImmediate(parent);
		}
		for (int shape < 3)
		{
			let obj = Actor(scene), parent = scene.CreateGameObject("reflected frame");
			parent.Transform.LocalScale = .(-1,1,1);
			obj.Transform.SetParent(parent.Transform,false); obj.Transform.LocalRotation = PhysicsPoseMath.PlanarRotation(0.5f);
			obj.GetComponent<Collider2D>().shape = (.)shape;
			PhysicsBodyReference2D reference = default;
			Check(owner.Create(obj,Prepare(obj),.Dynamic,out reference) == .None,"reflected local angle setup");
			obj.Transform.LocalRotation = PhysicsPoseMath.PlanarRotation(0.8f);
			Check(owner.Sweep() == .None && owner.Count == (shape == 1 ? 1 : 0),
				"collider-local direction change retires box/capsule but preserves circle");
			if (owner.Count != 0) Check(owner.Release(reference) == .None,"reflected trial cleanup");
			scene.DestroyImmediate(obj); scene.DestroyImmediate(parent);
		}
		let obj = Actor(scene); let collider = obj.GetComponent<Collider2D>();
		PhysicsBodyReference2D first = default;
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out first) == .None,"tolerance creation");
		for (int edit < 40)
		{
			obj.Transform.LocalScale = .(1+edit*1.0e-6f,1,1);
			Check(owner.Sweep() == .None,"tolerance sweep");
			if (edit < 5) Check(owner.Count == 1,"roundoff retains original body assignment");
		}
		Check(owner.Count == 0,"small geometry edits cannot accumulate unlimited drift");
		if (owner.Count != 0) Check(owner.Release(first) == .None,"tolerance cleanup");
		obj.Transform.LocalScale = .One;
		// Unconsumed shape fields and equivalent reflected centered boxes retain geometry.
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out first) == .None,"unused fields creation");
		collider.radius = 3; obj.Transform.LocalScale = .(-1,-1,2);
		Check(owner.Sweep() == .None && owner.Count == 1,"unused radius/Z scale and symmetric reflection retain box");
		Check(owner.Release(first) == .None,"unused fields cleanup");
		obj.Transform.LocalScale = .One; collider.shape = .Capsule;
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out first) == .None,"capsule segment creation");
		collider.halfExtents = .(collider.halfExtents.x,2);
		Check(owner.Sweep() == .None && owner.Count == 0,"capsule straight segment edit retires geometry");
		if (owner.Count != 0) Check(owner.Release(first) == .None,"capsule cleanup");
		collider.shape = .Box;
		let peer = Actor(scene); peer.Transform.Position = .(20,3,7); PhysicsBodyReference2D other = default;
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out first) == .None &&
			owner.Create(peer,Prepare(peer),.Dynamic,out other) == .None,"connected geometry setup");
		let joint = obj.AddComponent<Joint2D>(); joint.ConnectedTo = peer.GetComponent<Rigidbody2D>();
		PhysicsJointReference2D link = default;
		Check(scene.OwnedJoints2D.Create(obj,out link) == .None,"owned joint before geometry edit");
		collider.halfExtents = .(3,3); world.refuseDestroy = true;
		scene.FixedUpdate();
		Check(world.stepCalls == 0 && scene.Contacts2D.Tick == 0 && owner.Count == 2 &&
			scene.OwnedJoints2D.Count == 0 && world.JointStatus(link.joint) == 0,
			"body release failure retains endpoints after connected joint retirement and withholds solve");
		collider.halfExtents = .(0.5f,2); world.refuseDestroy = false;
		scene.FixedUpdate();
		// Automatic synchronization replaces the retired body from current geometry.
		Check(world.stepCalls == 1 && scene.Contacts2D.Tick == 1 && owner.Count == 2 &&
			owner.Release(first) == .InvalidReference && scene.Bodies2D.TryResolve(other,?),
			"pending geometry retirement survives edit reversal and preserves peer");
		PhysicsBodyReference2D replacement = scene.World.Get<PhysicsOwnedBody2D>(obj.Entity).reference;
		Check(replacement != first && scene.Bodies2D.TryResolve(replacement,?) &&
			owner.Sweep() == .None && owner.Count == 2,"automatic replacement uses current geometry");
		// The authored joint on the replaced endpoint is created automatically.
		Check(obj.HasComponent<PhysicsOwnedJoint2D>() && scene.OwnedJoints2D.Count == 1,"automatic replacement joint is owned");
		let automaticJoint = scene.World.Get<PhysicsOwnedJoint2D>(obj.Entity).reference;
		Check(automaticJoint.joint != link.joint && world.JointStatus(automaticJoint.joint) == 1,
			"replacement joint resolves the new endpoint assignment");
		// Direct endpoint release must honor the joint ledger too, including failures.
		world.refuseJointDestroy = true;
		let calls = world.destroyCalls;
		Check(owner.Release(replacement) == .ProviderFailure && world.destroyCalls == calls &&
			scene.OwnedJoints2D.Count == 1 && owner.Count == 2,"failed connected joint release prevents endpoint destruction");
		scene.FixedUpdate();
		Check(world.stepCalls == 1 && owner.Count == 2,"connected release failure withholds solve");
		world.refuseJointDestroy = false; scene.FixedUpdate();
		Check(world.stepCalls == 2 && owner.Count == 2 && scene.OwnedJoints2D.Count == 1 &&
			obj.HasComponent<PhysicsOwnedJoint2D>() &&
			scene.World.Get<PhysicsOwnedJoint2D>(obj.Entity).reference != automaticJoint &&
			world.BodyStatus(replacement.body) < 0,"joint retry precedes endpoint release and automatic recreation before one resumed solve");
		Console.WriteLine(sFailed == before ? "D3b body-geometry RESULT PASS" : "D3b body-geometry RESULT FAIL");
	}

	/// Authored components consumed by the scene pipeline with no manual creation.
	static void Automatic()
	{
		let before = sFailed;
		let scene = scope Scene();
		let floor = scene.CreateGameObject("automatic floor");
		floor.Transform.Position = .(0,-0.5f,0);
		let floorBody = floor.AddComponent<Rigidbody2D>(); floorBody.bodyType = .Static;
		let floorCollider = floor.AddComponent<Collider2D>(); floorCollider.halfExtents = .(20,0.5f);
		let actor = scene.CreateGameObject("automatic actor");
		actor.Transform.Position = .(0,2,0);
		let actorBody = actor.AddComponent<Rigidbody2D>(); actorBody.bodyType = .Dynamic;
		let actorCollider = actor.AddComponent<Collider2D>();
		let probe = scene.CreateGameObject("automatic probe");
		probe.Transform.Position = .(30,0,0);
		let probeBody = probe.AddComponent<Rigidbody2D>(); probeBody.bodyType = .Static;
		let probeCollider = probe.AddComponent<Collider2D>();
		let sensor = scene.CreateGameObject("automatic sensor");
		sensor.Transform.Position = .(0,2,0);
		let sensorBody = sensor.AddComponent<Rigidbody2D>(); sensorBody.bodyType = .Static;
		let sensorCollider = sensor.AddComponent<Collider2D>();
		sensorCollider.isTrigger = true; sensorCollider.halfExtents = .(1.5f,1.5f);
		scene.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false,"automatic provider"); return; }
		let owner = scene.OwnedBodies2D;
		Check(world.SetGravity(.(0,-9.81f)),"automatic test gravity");
		Check(owner.Count == 0 && actorBody.SimulationStatus == .SynchronizationPending &&
			!actor.HasComponent<PhysicsOwnedBody2D>(),"authored bodies wait for the pipeline");
		scene.FixedUpdate();
		Check(owner.Count == 4 && actor.HasComponent<PhysicsOwnedBody2D>() && probe.HasComponent<PhysicsOwnedBody2D>() &&
			actorBody.SimulationStatus == .Synchronized && actorCollider.SimulationStatus == .Synchronized,
			"authored bodies appear automatically after Starts");
		PhysicsBodyReference2D actorRef = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		PhysicsBodyReference2D probeRef = scene.World.Get<PhysicsOwnedBody2D>(probe.Entity).reference;
		Check(scene.Bodies2D.TryResolve(actorRef,?) && scene.Bodies2D.TryResolve(probeRef,?),"automatic assignments are registered");
		// Saved motion is the effective motion until the pose coordinator lands.
		PhysicsPose2D pose = default;
		for (int tick < 120) scene.FixedUpdate();
		Check(world.GetPose(actorRef.body,out pose) && Math.Abs(pose.position.y-0.5f) < 0.05f,
			"saved Dynamic motion falls onto the authored floor");
		Check(world.GetPose(scene.World.Get<PhysicsOwnedBody2D>(floor.Entity).reference.body,out pose) &&
			Math.Abs(pose.position.y+0.5f) < 0.001f,"saved Static motion never falls");
		// Authored live settings reach the retained body on the next fixed tick.
		probeCollider.isTrigger = true;
		scene.FixedUpdate();
		PhysicsQueryHit2D hit = default;
		Check(!world.RaycastHit(.(30,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) &&
			world.RaycastHit(.(30,10),.(0,-1),20,uint32.MaxValue,0,true,out hit) && hit.body == probeRef.body,
			"authored sensor edit reaches the retained body");
		probeCollider.isTrigger = false; scene.FixedUpdate();
		Check(world.RaycastHit(.(30,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) && hit.body == probeRef.body,
			"authored sensor reversal reaches the retained body");
		// Geometry edits replace the assignment automatically from current authoring.
		Check(!world.RaycastHit(.(31,10),.(0,-1),20,uint32.MaxValue,0,false,out hit),"old extents miss");
		probeCollider.halfExtents = .(2,0.5f);
		scene.FixedUpdate();
		let replaced = scene.World.Get<PhysicsOwnedBody2D>(probe.Entity).reference;
		Check(replaced.body != probeRef.body && replaced.bindingGeneration != probeRef.bindingGeneration &&
			world.BodyStatus(probeRef.body) < 0 && !scene.Bodies2D.TryResolve(probeRef,?) &&
			world.RaycastHit(.(31,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) && hit.body == replaced.body,
			"geometry edit replaces the automatic body with current geometry");
		Check(owner.Count == 4,"replacement keeps one body per authored object");
		// Invalid authored geometry stays editable and never blocks the solve.
		let invalid = scene.CreateGameObject("automatic invalid");
		invalid.Transform.Position = .(40,0,0);
		let invalidBody = invalid.AddComponent<Rigidbody2D>(); invalidBody.bodyType = .Static;
		let invalidCollider = invalid.AddComponent<Collider2D>(); invalidCollider.center = .(float.NaN,0);
		let ticks = scene.Contacts2D.Tick;
		scene.FixedUpdate();
		Check(owner.Count == 4 && !invalid.HasComponent<PhysicsOwnedBody2D>() &&
			invalidCollider.SimulationStatus == .InvalidGeometry && scene.Contacts2D.Tick == ticks+1,
			"invalid authored geometry stays editable and does not block the solve");
		invalidCollider.center = .Zero;
		scene.FixedUpdate();
		Check(owner.Count == 5 && invalidCollider.SimulationStatus == .Synchronized,
			"corrected authored geometry is consumed automatically");
		// Removal before the first capture leaves no phantom contact history.
		let early = scope Scene();
		let earlyGone = early.CreateGameObject("early removed");
		earlyGone.Transform.Position = .Zero;
		let earlyGoneBody = earlyGone.AddComponent<Rigidbody2D>(); earlyGoneBody.bodyType = .Static;
		earlyGone.AddComponent<Collider2D>();
		let earlyPeer = early.CreateGameObject("early peer");
		earlyPeer.Transform.Position = .Zero;
		let earlyPeerBody = earlyPeer.AddComponent<Rigidbody2D>(); earlyPeerBody.bodyType = .Static;
		let earlyPeerCollider = earlyPeer.AddComponent<Collider2D>(); earlyPeerCollider.isTrigger = true;
		early.StartPlay();
		earlyGone.RemoveComponent<Collider2D>();
		early.FixedUpdate();
		Check(early.OwnedBodies2D.Count == 2 && early.Contacts2D.PairCount == 0 && early.Contacts2D.TransitionCount == 0,
			"removal before the first capture has no phantom contact history");
		early.FixedUpdate();
		Check(early.Contacts2D.TransitionCount == 0,"no delayed removal transitions");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3b body-automatic RESULT PASS" : "D3b body-automatic RESULT FAIL");
	}

	// Authored components survive a project save/reload and the reloaded scene
	// recreates its provider bodies automatically on the first fixed tick.
	static void Persistence()
	{
		let before = sFailed;
		let scene = scope Scene();
		let floor = scene.CreateGameObject("persisted floor");
		floor.Transform.Position = .(0,-0.5f,0);
		let floorBody = floor.AddComponent<Rigidbody2D>(); floorBody.bodyType = .Static;
		floor.AddComponent<Collider2D>().halfExtents = .(20,0.5f);
		let actor = scene.CreateGameObject("persisted actor");
		actor.Transform.Position = .(0,2,0);
		let actorBody = actor.AddComponent<Rigidbody2D>(); actorBody.bodyType = .Dynamic;
		let actorCollider = actor.AddComponent<Collider2D>();
		scene.StartPlay();
		Check(scene.Physics2D != null,"persistence provider");
		scene.FixedUpdate();
		Check(scene.OwnedBodies2D.Count == 2 && actorBody.SimulationStatus == .Synchronized &&
			actorCollider.SimulationStatus == .Synchronized,"authored bodies simulate before save");
		for (int tick < 120) scene.FixedUpdate();
		PhysicsPose2D pose = default;
		Check(scene.Physics2D.GetPose(scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference.body,out pose) &&
			Math.Abs(pose.position.y-0.5f) < 0.05f,"authored body settles before save");
		let saved = scope String();
		SceneSerializer.Save(scene,saved);
		Check(saved.Contains("Tallow.Rigidbody2D") && !saved.Contains("PhysicsOwnedBody2D"),
			"project save keeps authoring and excludes runtime provider state");
		scene.StopPlay();
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored,saved),"reload saved project");
		let loaded = restored.Find("persisted actor");
		if (loaded == null) { Check(false,"reloaded actor"); return; }
		restored.StartPlay();
		restored.FixedUpdate();
		Check(restored.OwnedBodies2D.Count == 2 &&
			loaded.GetComponent<Rigidbody2D>().SimulationStatus == .Synchronized &&
			loaded.GetComponent<Collider2D>().SimulationStatus == .Synchronized,
			"reloaded scene recreates simulated bodies automatically");
		PhysicsBodyReference2D reference = restored.World.Get<PhysicsOwnedBody2D>(loaded.Entity).reference;
		PhysicsPose2D reloaded = default;
		Check(restored.Physics2D.GetPose(reference.body,out reloaded) &&
			Math.Abs(reloaded.position.y-0.5f) < 0.05f,"reloaded body keeps its simulated pose");
		restored.StopPlay();
		Console.WriteLine(sFailed == before ? "D3b automatic-persistence RESULT PASS" : "D3b automatic-persistence RESULT FAIL");
	}

	static GameObject CompoundPart(Scene scene, GameObject parent, StringView name, Vector2 local, Vector2 half)
	{
		let part = scene.CreateGameObject(name);
		part.Transform.SetParent(parent.Transform,false);
		part.Transform.LocalPosition = .(local.x,local.y,0);
		part.AddComponent<Collider2D>().halfExtents = half;
		return part;
	}

	/// Authored compound bodies: descendant Collider2Ds join the nearest ancestor
	/// Rigidbody2D, replacement follows current compound authoring and diagnostics
	/// are per collider.
	static void Compound()
	{
		let before = sFailed;
		let scene = scope Scene();
		let root = scene.CreateGameObject("compound root");
		let rootBody = root.AddComponent<Rigidbody2D>(); rootBody.bodyType = .Static;
		root.AddComponent<Collider2D>().halfExtents = .(1,1);
		let left = CompoundPart(scene,root,"compound left",.(-3,0),.(0.5f,0.5f));
		let right = CompoundPart(scene,root,"compound right",.(3,0),.(0.5f,0.5f));
		let nested = scene.CreateGameObject("compound nested");
		nested.Transform.SetParent(root.Transform,false);
		nested.Transform.LocalPosition = .(8,0,0);
		let nestedBody = nested.AddComponent<Rigidbody2D>(); nestedBody.bodyType = .Static;
		let nestedCollider = nested.AddComponent<Collider2D>(); nestedCollider.halfExtents = .(0.5f,0.5f);
		let orphan = scene.CreateGameObject("compound orphan");
		orphan.Transform.Position = .(20,0,0);
		let orphanCollider = orphan.AddComponent<Collider2D>();
		let leftCollider = left.GetComponent<Collider2D>();
		let rightCollider = right.GetComponent<Collider2D>();
		Check(rootBody.SimulationStatus == .SynchronizationPending && leftCollider.SimulationStatus == .SynchronizationPending &&
			orphanCollider.SimulationStatus == .SynchronizationPending,"compound authoring waits for the pipeline");
		scene.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false,"compound provider"); return; }
		let owner = scene.OwnedBodies2D;
		scene.FixedUpdate();
		Check(owner.Count == 2 && rootBody.SimulationStatus == .Synchronized &&
			leftCollider.SimulationStatus == .Synchronized && rightCollider.SimulationStatus == .Synchronized &&
			nestedCollider.SimulationStatus == .Synchronized && orphanCollider.SimulationStatus == .SynchronizationPending,
			"compound and descendant colliders appear automatically with per-collider diagnostics");
		let rootRef = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		let nestedRef = scene.World.Get<PhysicsOwnedBody2D>(nested.Entity).reference;
		Check(world.ColliderCount(rootRef.body) == 3 && world.ColliderCount(nestedRef.body) == 1 &&
			scene.Bodies2D.Count == 2,"nested bodies keep their own colliders out of the parent compound");
		PhysicsQueryHit2D hit = default;
		Check(world.RaycastHit(.(3,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) &&
			hit.body == rootRef.body && hit.collider == 2,"descendant collider is part of the parent body");
		let original = rootRef.body;
		rightCollider.halfExtents = .(1,0.5f);
		scene.FixedUpdate();
		let widened = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(owner.Count == 2 && widened.body != original && world.BodyStatus(original) < 0 &&
			world.ColliderCount(widened.body) == 3 && rightCollider.SimulationStatus == .Synchronized &&
			scene.Bodies2D.Count == 2,"additional-collider geometry replaces the compound body");
		Check(world.RaycastHit(.(3.8f,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) &&
			hit.body == widened.body && hit.collider == 2,"replacement consumes the current descendant geometry");
		let added = CompoundPart(scene,root,"compound added",.(0,3),.(0.5f,0.5f));
		let addedCollider = added.GetComponent<Collider2D>();
		scene.FixedUpdate();
		let withAdded = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(withAdded.body != widened.body && world.ColliderCount(withAdded.body) == 4 &&
			addedCollider.SimulationStatus == .Synchronized,"new descendant collider joins the compound automatically");
		leftCollider.enabled = false;
		scene.FixedUpdate();
		let withoutLeft = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(withoutLeft.body != withAdded.body && world.ColliderCount(withoutLeft.body) == 3 &&
			leftCollider.SimulationStatus == .SynchronizationPending,"disabling a descendant leaves the compound");
		leftCollider.enabled = true;
		scene.FixedUpdate();
		let restored = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(world.ColliderCount(restored.body) == 4 && leftCollider.SimulationStatus == .Synchronized,
			"re-enabling a descendant rejoins the compound");
		rightCollider.center = .(float.NaN,0);
		let ticks = scene.Contacts2D.Tick;
		scene.FixedUpdate();
		Check(owner.Count == 1 && !root.HasComponent<PhysicsOwnedBody2D>() && world.ColliderCount(restored.body) < 0 &&
			rightCollider.SimulationStatus == .InvalidGeometry && nestedCollider.SimulationStatus == .Synchronized &&
			scene.Contacts2D.Tick == ticks+1,"invalid descendant retires the compound without blocking the solve");
		rightCollider.center = .Zero;
		scene.FixedUpdate();
		let recovered = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(owner.Count == 2 && world.ColliderCount(recovered.body) == 4 &&
			rightCollider.SimulationStatus == .Synchronized,"corrected descendant recovers the compound automatically");
		let removedBody = recovered.body;
		scene.DestroyImmediate(added);
		scene.FixedUpdate();
		let withoutAdded = scene.World.Get<PhysicsOwnedBody2D>(root.Entity).reference;
		Check(world.ColliderCount(removedBody) < 0 && world.ColliderCount(withoutAdded.body) == 3 &&
			owner.Count == 2,"removing a descendant leaves the compound");
		scene.DestroyImmediate(root);
		scene.FixedUpdate();
		Check(owner.Count == 0 && scene.Bodies2D.Count == 0,"compound removal retires every body");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3b body-compound RESULT PASS" : "D3b body-compound RESULT FAIL");
	}

	static void EditSetting(GameObject obj, int field)
	{
		let body = obj.GetComponent<Rigidbody2D>(); let collider = obj.GetComponent<Collider2D>();
		switch (field)
		{
		case 0: body.mass = 2;
		case 1: body.gravityScale = -2;
		case 2: body.linearDamping = 3;
		case 3: body.angularDamping = 4;
		case 4: body.allowSleeping = false;
		case 5: body.continuousCollision = true;
		case 6: body.freezeRotation = true;
		case 7: collider.membership = 4; collider.mask = 8;
		case 8: collider.friction = 0.9f;
		case 9: collider.bounciness = 0.8f;
		case 10: collider.frictionCombine = .Maximum;
		case 11: collider.restitutionCombine = .Minimum;
		case 12: collider.isTrigger = true;
		}
	}

	static void LiveSettings()
	{
		let before = sFailed;
		// Every setter may fail either before or after changing native state.
		for (int field < 13) for (int after < 2)
		{
			let scene = scope Scene(); let obj = Actor(scene); scene.StartPlay();
			obj.GetComponent<Rigidbody>().EnsureBody();
			let world = new FaultWorld(scene.Physics2D); scene.[Friend]Physics2D = world;
			let owner = scene.OwnedBodies2D; PhysicsBodyReference2D reference = default;
			let originalBody = obj.GetComponent<Rigidbody2D>().Data, originalCollider = obj.GetComponent<Collider2D>().Data;
			Check(owner.Create(obj,Prepare(obj),.Dynamic,out reference) == .None,"live settings setup");
			let calls = world.settingsCalls;
			Check(world.SleepOperation(reference.body,0) && owner.Sweep() == .None && world.settingsCalls == calls &&
				world.SleepOperation(reference.body,2),"unchanged settings avoid provider calls and preserve sleep");
			EditSetting(obj,field); world.failSetting = field; world.failAfterSetting = after != 0;
			let tick = scene.Contacts2D.Tick;
			scene.FixedUpdate();
			Check(world.stepCalls == 0 && scene.Contacts2D.Tick == tick && owner.Count == 1 &&
				scene.Bodies2D.TryResolve(reference,?),"failed settings withhold solve/capture and retain assignment");
			// Reversing an edit must repair uncertain native state as well.
			scene.World.Set<Rigidbody2DData>(obj.Entity,originalBody); scene.World.Set<Collider2DData>(obj.Entity,originalCollider);
			let retryCalls = world.settingsCalls; scene.FixedUpdate();
			Check(world.stepCalls == 0 && world.settingsCalls > retryCalls,"reversal retries uncertain settings");
			world.failSetting = -1;
			Check(owner.Sweep() == .None && owner.Count == 1 && scene.Bodies2D.TryResolve(reference,?),"settings recovery retains assignment");
			let version = obj.Transform.Version;
			EditSetting(obj,field); let editedBody = obj.GetComponent<Rigidbody2D>().Data, editedCollider = obj.GetComponent<Collider2D>().Data;
			Check(owner.Sweep() == .None && world.settingsCalls > calls && owner.Count == 1,"latest live setting applied");
			let settledCalls = world.settingsCalls;
			Check(owner.Sweep() == .None && world.settingsCalls == settledCalls &&
				obj.GetComponent<Rigidbody2D>().Data == editedBody && obj.GetComponent<Collider2D>().Data == editedCollider &&
				obj.Transform.Version == version && obj.GetComponent<Rigidbody>().HasBody &&
				scene.World.Get<PhysicsOwnedBody2D>(obj.Entity).reference == reference,
				"acknowledged edit avoids calls and preserves authoring/shared pose/real 3D body");
			if (field == 0)
			{
				PhysicsVelocity2D velocity = default;
				Check(world.SetVelocity(reference.body,.()) && world.Push(reference.body,1,.(2,0)) &&
					world.GetVelocity(reference.body,out velocity) && Math.Abs(velocity.linear.x-1) < 0.001f,"live mass affects native impulse");
			}
			if (field == 1)
			{
				PhysicsVelocity2D velocity = default;
				Check(world.SetVelocity(reference.body,.()) && world.Step(1.0f/60) && world.GetVelocity(reference.body,out velocity) &&
					velocity.linear.y > 0.3f,"live signed gravity reverses native acceleration");
			}
			if (field == 2 || field == 3)
			{
				PhysicsVelocity2D velocity = default; world.SetGravity(.Zero);
				Check(world.SetVelocity(reference.body,.() { linear = .(6,0), angular = 6 }) && world.Step(1.0f/60) &&
					world.GetVelocity(reference.body,out velocity) &&
					(field == 2 ? velocity.linear.x < 5.9f && velocity.angular > 5.99f : velocity.angular < 5.9f && velocity.linear.x > 5.99f),
					"live damping affects only its native velocity channel");
			}
			if (field == 4) Check(!world.SleepOperation(reference.body,0),"live sleep prohibition reaches native world");
			if (field == 5) Check((world.BodyStatus(reference.body)&2) != 0,"live CCD reaches native world");
			if (field == 6)
			{
				PhysicsVelocity2D velocity = default;
				Check(world.SetVelocity(reference.body,.() { angular = 5 }) && world.GetVelocity(reference.body,out velocity) &&
					velocity.angular == 0,"live rotation lock clamps native spin");
			}
			if (field == 7 || field == 12)
			{
				PhysicsQueryHit2D hit = default;
				Check(!world.RaycastHit(.(2,10),.(0,-1),20,1,0,false,out hit),"live filter/trigger changes query visibility");
				Check(world.RaycastHit(.(2,10),.(0,-1),20,uint32.MaxValue,0,true,out hit) && hit.body == reference.body,"live settings preserve dimension-local query identity");
			}
			// A second edit is held while deferred, then superseded by removal.
			obj.GetComponent<Rigidbody2D>().mass = 3; let deferredCalls = world.settingsCalls;
			scene.World.DeferBegin();
			Check(owner.Sweep() == .DeferredWorld && world.settingsCalls == deferredCalls,"deferred settings refused");
			scene.World.DeferEnd(); world.failSetting = 0;
			Check(owner.Sweep() == .ProviderFailure,"second settings failure");
			obj.GetComponent<Collider2D>().enabled = false; world.refuseDestroy = true;
			Check(owner.Sweep() == .ProviderFailure && owner.Count == 1,"removal supersedes settings but retains failed release");
			world.refuseDestroy = false;
			Check(owner.Sweep() == .None && owner.Count == 0 && world.BodyStatus(reference.body) < 0,"removal recovery releases uncertain body");
		}
		// Acknowledging settings must not move the creation geometry baseline.
		let scene = scope Scene(); let obj = Actor(scene); scene.StartPlay();
		let world = scene.Physics2D; let owner = scene.OwnedBodies2D;
		PhysicsBodyReference2D reference = default;
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out reference) == .None,"combined settings setup");
		for (int i = 1; i <= 6; i++)
		{
			obj.GetComponent<Collider2D>().halfExtents = .(0.5f+i*0.000001f,0.5f);
			obj.GetComponent<Rigidbody2D>().mass = 1+i;
			Check(owner.Sweep() == .None && owner.Count == 1,"settings with geometry roundoff retain assignment");
		}
		obj.GetComponent<Collider2D>().halfExtents = .(0.500012f,0.5f);
		Check(owner.Sweep() == .None && owner.Count == 0,"settings acknowledgements do not conceal cumulative shape drift");
		obj.GetComponent<Collider2D>().halfExtents = .(0.5f,0.5f);
		Check(owner.Create(obj,Prepare(obj),.Dynamic,out reference) == .None,"combined fresh assignment");
		for (int field < 13) EditSetting(obj,field);
		Check(owner.Sweep() == .None && owner.Count == 1 && scene.Bodies2D.TryResolve(reference,?),"simultaneous valid settings retain assignment");
		obj.GetComponent<Rigidbody2D>().mass = float.NaN;
		Check(owner.Sweep() == .None && owner.Count == 0,"invalid settings retire through ordinary cleanup");
		Console.WriteLine(sFailed == before ? "D3b body-live-settings RESULT PASS" : "D3b body-live-settings RESULT FAIL");
	}

	// A Rigidbody2D simulates without any Collider2D; gaining or losing one
	// replaces the body, and joints can hold it.
	static void Colliderless()
	{
		let before = sFailed;
		let scene = scope Scene();
		let floor = scene.CreateGameObject("hollow floor");
		floor.Transform.Position = .(0,-0.5f,0);
		floor.AddComponent<Rigidbody2D>().bodyType = .Static;
		floor.AddComponent<Collider2D>().halfExtents = .(20,0.5f);
		let actor = scene.CreateGameObject("hollow actor");
		actor.Transform.Position = .(0,2,0);
		let body = actor.AddComponent<Rigidbody2D>(); body.mass = 3;
		let anchor = scene.CreateGameObject("hollow anchor");
		anchor.Transform.Position = .(5,4,0);
		anchor.AddComponent<Rigidbody2D>().bodyType = .Static;
		let bob = scene.CreateGameObject("hollow bob");
		bob.Transform.Position = .(7,4,0);
		bob.AddComponent<Rigidbody2D>();
		let joint = anchor.AddComponent<Joint2D>(); joint.kind = .Rope; joint.distance = 2;
		joint.ConnectedTo = bob.GetComponent<Rigidbody2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"hollow provider"); return; }
		for (int i < 60) scene.FixedUpdate();
		Check(scene.OwnedBodies2D.Count == 4 && body.SimulationStatus == .Synchronized &&
			scene.PoseCoordinator.Source(actor) == .Physics2D && actor.Transform.Position.y < -1,
			"a body without a collider owns the pose and falls through geometry");
		let hollow = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		Check(scene.Physics2D.ColliderCount(hollow.body) == 1,"only the placeholder slot exists");
		let offset = bob.Transform.Position - anchor.Transform.Position;
		Check(joint.SimulationStatus == .Synchronized && Math.Abs(offset.Length-2) < 0.2f && offset.y < -0.5f,
			"a joint holds a body without a collider");
		actor.Transform.Position = .(0,2,0);
		let collider = actor.AddComponent<Collider2D>();
		for (int i < 90) scene.FixedUpdate();
		let solid = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		Check(solid.body != hollow.body && scene.Physics2D.BodyStatus(hollow.body) < 0 &&
			Math.Abs(actor.Transform.Position.y-0.5f) < 0.05f,"adding a collider replaces the body and it lands");
		collider.enabled = false;
		for (int i < 30) scene.FixedUpdate();
		let again = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		Check(again.body != solid.body && body.SimulationStatus == .Synchronized &&
			actor.Transform.Position.y < 0,"disabling the collider leaves the body simulating");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3b body-colliderless RESULT PASS" : "D3b body-colliderless RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0; Colliderless(); Automatic(); Persistence(); Lifecycle(); Recovery(); ContactsAndBorrowedBodies(); Geometry(); Compound(); LiveSettings();
		Console.WriteLine(scope $"D3b body-ownership RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (pose coordinator pending)");
		return sFailed;
	}
}
