using System;

namespace Tallow;

static class PhysicsJointOwnership2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b joint-ownership: {what}"); }
	}

	static GameObject Actor(Scene scene)
	{
		let obj = scene.CreateGameObject("joint endpoint");
		obj.Transform.Position = .(2,3,7);
		obj.AddComponent<Rigidbody2D>(); obj.AddComponent<Collider2D>();
		return obj;
	}

	static PhysicsBodyReference2D Body(Scene scene, GameObject obj)
	{
		PhysicsPreparedBody2D p = default; PhysicsBodyReference2D reference = default;
		Check(PhysicsBodyPreparation2D.Prepare(obj.Transform,obj.GetComponent<Rigidbody2D>().Data,
			obj.GetComponent<Collider2D>().Data,out p) == .None &&
			scene.OwnedBodies2D.Create(obj,p,.Dynamic,out reference) == .None,"owned endpoint setup");
		return reference;
	}

	class FaultWorld : Rapier2DPhysicsWorld
	{
		public bool refuseDestroy, refuseConfigure, refuseStatus;
		public int steps, destroys;
		public uint32 configuredJoint;
		public this() : base(null,Rapier2DNative.tn_physics2d_new()) { }
		public override bool DestroyJoint(uint32 joint) { destroys++; return !refuseDestroy && base.DestroyJoint(joint); }
		public override int JointStatus(uint32 joint) => refuseStatus ? -1 : base.JointStatus(joint);
		public override PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls)
		{
			configuredJoint = joint;
			return refuseConfigure ? .ProviderFailure : base.ConfigureJoint(joint,controls);
		}
		public override bool Step(float dt) { steps++; return base.Step(dt); }
	}

	static void Lifecycle()
	{
		let scene = scope Scene(), peer = scope Scene();
		let a = Actor(scene), b = Actor(scene), foreign = Actor(peer);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		PhysicsJointReference2D reference = default;
		let owner = scene.OwnedJoints2D;
		Check(owner.Create(a,out reference) == .NotPlaying && reference == default,"requires play");
		scene.StartPlay(); spatial.EnsureBody();
		let world = scene.Physics2D;
		let ra = Body(scene,a), rb = Body(scene,b);
		let version = a.Transform.Version;
		Check(owner.Create(foreign,out reference) == .ResolutionFailed && owner.LastResolutionError == .InvalidOwner &&
			owner.Create(null,out reference) == .ResolutionFailed && reference == default,"invalid owner refused");
		scene.World.DeferBegin();
		Check(owner.Create(a,out reference) == .DeferredWorld && owner.Sweep() == .DeferredWorld,"deferred mutation refused");
		scene.World.DeferEnd();
		for (int kind < 5)
		{
			joint.kind = (.)kind;
			Check(owner.Create(a,out reference) == .None && owner.Count == 1 && world.JointStatus(reference.joint) == 1 &&
				scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).a == ra && scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).b == rb,
				"all kinds publish complete same-entity assignment");
			let first = reference;
			Check(owner.Create(a,out reference) == .AlreadyOwned && reference == default && owner.Release(default) == .InvalidReference,
				"duplicate and forged release preserve owned joint");
			scene.World.DeferBegin();
			Check(owner.Release(first) == .DeferredWorld,"deferred release refused");
			scene.World.DeferEnd();
			let text = scope String(); SceneSerializer.Save(scene,text);
			Check(text.Contains("Joint2D") && !text.Contains("PhysicsOwnedJoint2D") && !text.Contains("assignment"),"runtime ledger excluded from persistence");
			Check(owner.Release(first) == .None && owner.Count == 0 && world.JointStatus(first.joint) == 0 &&
				!a.HasComponent<PhysicsOwnedJoint2D>() && owner.Release(first) == .InvalidReference,"exact one-time release");
		}
		Check(a.Transform.Version == version && a.Transform.Position == .(2,3,7) && spatial.HasBody &&
			scene.Bodies2D.TryResolve(ra,?) && scene.Bodies2D.TryResolve(rb,?),"no shared pose writes or body teardown");
		for (int reason < 13)
		{
			let x = Actor(scene), y = Actor(scene), z = Actor(scene);
			let rx = Body(scene,x), ry = Body(scene,y); Body(scene,z);
			let j = x.AddComponent<Joint2D>(); j.ConnectedTo = y.GetComponent<Rigidbody2D>();
			Check(owner.Create(x,out reference) == .None,"lifecycle setup");
			let first = reference;
			if (reason == 0) j.enabled = false;
			if (reason == 1) x.RemoveComponent<Joint2D>();
			if (reason == 2) x.RemoveComponent<PhysicsOwnedJoint2D>();
			if (reason == 3) y.GetComponent<Rigidbody2D>().enabled = false;
			if (reason == 4) y.GetComponent<Collider2D>().enabled = false;
			if (reason == 5) scene.Destroy(y);
			if (reason == 6) scene.DestroyImmediate(x);
			if (reason == 7) j.ConnectedTo = z.GetComponent<Rigidbody2D>();
			if (reason == 8) j.distance = 2;
			if (reason == 9) Check(world.DestroyJoint(first.joint),"external joint removal");
			if (reason == 10) Check(scene.OwnedBodies2D.Release(ry) == .None,"native auto-removal with endpoint");
			if (reason == 11) { Check(scene.Bodies2D.Unbind(y.Entity,ry),"unbind old endpoint"); }
			if (reason == 12) { var state = *scene.World.Get<PhysicsOwnedJoint2D>(x.Entity); state.b = rx; scene.World.Set(x.Entity,state); }
			scene.FixedUpdate();
			Check(owner.Count == 0 && world.JointStatus(first.joint) == 0 && owner.Release(first) == .InvalidReference,
				"fixed cleanup retires invalid/removed/edited links before solve");
			Check(scene.OwnedBodies2D.Sweep(true) == .None,"trial endpoint cleanup");
			// Original bodies also retire here; they are not reused below.
		}
		let x = Actor(scene), y = Actor(scene); Body(scene,x); Body(scene,y);
		let j = x.AddComponent<Joint2D>(); j.ConnectedTo = y.GetComponent<Rigidbody2D>();
		Check(owner.Create(x,out reference) == .None,"stop setup"); let retired = reference;
		scene.StopPlay();
		Check(owner.Count == 0 && !x.HasComponent<PhysicsOwnedJoint2D>() && scene.Physics2D == null,"stop retires before world disposal");
		scene.StartPlay(); Body(scene,x); Body(scene,y);
		Check(owner.Create(x,out reference) == .None && reference.worldGeneration != retired.worldGeneration &&
			owner.Release(retired) == .InvalidReference && scene.Physics2D.JointStatus(reference.joint) == 1,"restart protects replacement");
		scene.Clear();
		Check(scene.IsPlaying && scene.Physics2D != null && owner.Count == 0 && scene.World.Count<PhysicsOwnedJoint2D>() == 0,"Clear retires joints");
	}

	static void Recovery()
	{
		let scene = scope Scene(); let a = Actor(scene), b = Actor(scene);
		let joint = a.AddComponent<Joint2D>(); joint.kind = .Hinge; joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		scene.StartPlay(); delete scene.Physics2D;
		let world = new FaultWorld(); scene.[Friend]Physics2D = world;
		let ra = Body(scene,a); Body(scene,b);
		let owner = scene.OwnedJoints2D; PhysicsJointReference2D reference = default;
		Check(owner.Create(a,out reference) == .None,"fault world setup"); let first = reference;
		world.refuseDestroy = true;
		Check(owner.Release(first) == .ProviderFailure && owner.Count == 1 && a.HasComponent<PhysicsOwnedJoint2D>(),"failed release retains ownership");
		scene.FixedUpdate();
		Check(world.steps == 0 && scene.Contacts2D.Tick == 0 && owner.Count == 1,"explicit failed release retries while enabled and withholds solve");
		world.refuseDestroy = false; scene.FixedUpdate();
		Check(world.steps == 1 && owner.Count == 0 && !a.HasComponent<PhysicsOwnedJoint2D>(),"recovered cleanup resumes one solve");
		world.refuseConfigure = true;
		Check(owner.Create(a,out reference) == .CreationFailed && reference == default && owner.Count == 0 &&
			owner.LastCreationError == .ProviderFailure && world.JointStatus(world.configuredJoint) == 0,
			"ordinary configuration rollback leaves no ledger or native joint");
		world.refuseDestroy = true;
		Check(owner.Create(a,out reference) == .RollbackPending && reference == default && owner.Count == 1 &&
			owner.LastCreationError == .RollbackFailed && !a.HasComponent<PhysicsOwnedJoint2D>(),"partial joint retained privately");
		let partial = world.configuredJoint;
		Check(world.JointStatus(partial) == 1,"private partial remains native until recovery");
		scene.FixedUpdate();
		Check(world.steps == 1 && owner.Create(a,out reference) == .AlreadyOwned,"partial never integrated or duplicated");
		world.refuseDestroy = false; world.refuseConfigure = false; scene.FixedUpdate();
		Check(world.steps == 2 && owner.Count == 0 && world.JointStatus(partial) == 0 && owner.Create(a,out reference) == .None,"private recovery then valid retry");
		world.refuseStatus = true; Check(owner.Release(reference) == .ProviderFailure,"unavailable status is not absence");
		scene.FixedUpdate(); Check(world.steps == 2 && owner.Count == 1,"status failure withholds solve");
		world.refuseStatus = false; scene.FixedUpdate(); Check(world.steps == 3 && owner.Count == 0,"status retry cleanup");
		Check(owner.Create(a,out reference) == .None,"ordered endpoint cleanup setup");
		world.refuseDestroy = true; b.GetComponent<Collider2D>().enabled = false;
		scene.FixedUpdate();
		Check(world.steps == 3 && owner.Count == 1 && scene.OwnedBodies2D.Count == 2,
			"failed joint release withholds endpoint teardown as well as solve");
		world.refuseDestroy = false; scene.FixedUpdate();
		Check(world.steps == 4 && owner.Count == 0 && scene.OwnedBodies2D.Count == 1,
			"joint release precedes disabled endpoint release and resumed solve");
		b.GetComponent<Collider2D>().enabled = true; Body(scene,b);
		Check(owner.Create(a,out reference) == .None,"retirement setup");
		scene.Bodies2D.Clear(); let calls = world.destroys;
		Check(owner.Release(reference) == .WorldChanged && owner.Sweep(true) == .WorldChanged && world.destroys == calls &&
			world.JointStatus(reference.joint) == 1 && world.BodyStatus(ra.body) >= 0,"retired scope never touches live provider");
		scene.StopPlay(); Check(owner.Count == 0 && scene.Physics2D == null,"world retirement clears failed ownership");
	}

	static void EffectiveMotion()
	{
		let scene = scope Scene(); let a = Actor(scene), b = Actor(scene);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		scene.StartPlay(); spatial.EnsureBody(); delete scene.Physics2D;
		let world = new FaultWorld(); scene.[Friend]Physics2D = world; world.SetGravity(.Zero);
		let ra = Body(scene,a), rb = Body(scene,b);
		let owner = scene.OwnedJoints2D;
		let version = a.Transform.Version;
		// Exercise every effective motion pair for every joint kind. Authored
		// bodies remain dynamic: follower eligibility comes from the provider.
		for (int kind < 5)
		{
			joint.kind = (.)kind;
			for (int ma < 3) for (int mb < 3)
			{
				Check(world.SetMotion(ra.body,.Dynamic) && world.SetMotion(rb.body,.Dynamic),"restore dynamic endpoints");
				PhysicsJointReference2D reference = default;
				Check(owner.Create(a,out reference) == .None,"motion trial creation");
				Check(world.SetMotion(ra.body,(.)ma) && world.SetMotion(rb.body,(.)mb),"apply effective motion pair");
				let dynamicPair = (world.BodyStatus(ra.body) & 4) != 0 || (world.BodyStatus(rb.body) & 4) != 0;
				let before = world.destroys;
				Check(owner.Sweep() == .None,"motion sweep succeeds");
				Check(owner.Count == (dynamicPair ? 1 : 0) && world.JointStatus(reference.joint) == (dynamicPair ? 1 : 0) &&
					a.HasComponent<PhysicsOwnedJoint2D>() == dynamicPair && world.destroys == before + (dynamicPair ? 0 : 1),
					"retain constraints with a dynamic endpoint; retire follower/static pairs");
				if (dynamicPair) Check(owner.Release(reference) == .None,"release retained trial");
				else
				{
					PhysicsJointReference2D refused = default;
					Check(owner.Create(a,out refused) == .CreationFailed && owner.LastCreationError == .NoDynamicEndpoint &&
						refused == default,"retired pair cannot recreate without effective dynamic motion");
				}
			}
		}
		Check(a.Transform.Version == version && a.Transform.Position == .(2,3,7) && spatial.HasBody,
			"creation and motion sweeps never write the shared pose");
		Check(world.SetMotion(ra.body,.Dynamic) && world.SetMotion(rb.body,.Dynamic),"recovery setup motion");
		PhysicsJointReference2D first = default;
		Check(owner.Create(a,out first) == .None && world.SetMotion(ra.body,.Kinematic) &&
			world.SetMotion(rb.body,.Static),"recovery setup constraint");
		world.refuseDestroy = true;
		scene.FixedUpdate();
		Check(owner.Count == 1 && world.steps == 0 && scene.Contacts2D.Tick == 0 && scene.OwnedBodies2D.Count == 2,
			"motion retirement failure withholds solve and retains endpoints");
		// A failed release is durable even if motion changes back before retry.
		Check(world.SetMotion(ra.body,.Dynamic),"restore authority during failed release");
		world.refuseDestroy = false; scene.FixedUpdate();
		Check(owner.Count == 0 && world.steps == 1 && world.JointStatus(first.joint) == 0 &&
			owner.Release(first) == .InvalidReference,"retry finishes retirement before one resumed solve");
		PhysicsJointReference2D replacement = default;
		Check(owner.Create(a,out replacement) == .None && replacement != first && owner.Release(first) == .InvalidReference &&
			world.JointStatus(replacement.joint) == 1,"fresh explicit assignment after authority recovery");
		Check(owner.Sweep() == .None && owner.Count == 1 && owner.Release(replacement) == .None,"stable dynamic follower pair retained");
		Check(a.Transform.Position == .(2,3,7) && spatial.HasBody &&
			scene.Bodies2D.TryResolve(ra,?) && scene.Bodies2D.TryResolve(rb,?) &&
			a.GetComponent<Rigidbody2D>().bodyType == .Dynamic && b.GetComponent<Rigidbody2D>().bodyType == .Dynamic,
			"motion policy preserves authored body types, assignments and shared 3D pose");
	}

	static void Geometry()
	{
		let beforeFailures = sFailed;
		let scene = scope Scene(); let a = Actor(scene), b = Actor(scene);
		let parent = scene.CreateGameObject("joint parent").Transform;
		a.Transform.SetParent(parent,false);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		joint.anchor = .(0.25f,-0.75f); joint.connectedAnchor = .(-0.5f,0.2f);
		joint.axis = .(3,4); joint.connectedAxis = .(-2,3);
		joint.angle = 37; joint.connectedAngle = -63;
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		scene.StartPlay(); spatial.EnsureBody(); delete scene.Physics2D;
		let world = new FaultWorld(); scene.[Friend]Physics2D = world; world.SetGravity(.Zero);
		let ra = Body(scene,a), rb = Body(scene,b); let owner = scene.OwnedJoints2D;
		for (int kind < 5) for (int edit < 5)
		{
			joint.kind = (.)kind;
			parent.LocalScale = .One; a.Transform.LocalScale = .One; b.Transform.LocalScale = .One;
			PhysicsJointReference2D reference = default;
			Check(owner.Create(a,out reference) == .None,"geometry trial creation");
			// Rigid planar movement, angle wrapping and depth changes do not alter
			// body-local anchors/directions. Repeated sweeps must keep the assignment.
			for (int move < 12)
			{
				parent.LocalPosition = .(move,-move,move+7);
				parent.LocalRotation = PhysicsPoseMath.PlanarRotation(move*0.7f);
				b.Transform.SetPositionAndRotation(.(move*2,3,9-move),PhysicsPoseMath.PlanarRotation(-move*0.8f));
				Check(owner.Sweep() == .None && owner.Count == 1 && world.JointStatus(reference.joint) == 1,
					"rigid motion and off-plane depth retain body-local joint geometry");
			}
			if (edit == 0) a.Transform.LocalScale = .(2,3,1);
			if (edit == 1) b.Transform.LocalScale = .(3,2,1);
			if (edit == 2) parent.LocalScale = .(2,2,1);
			if (edit == 3) b.Transform.LocalScale = .(-1,1,1);
			if (edit == 4) { parent.LocalScale = .(0,1,1); }
			let versionA = a.Transform.Version, versionB = b.Transform.Version;
			let calls = world.destroys;
			Check(owner.Sweep() == .None && owner.Count == 0 && world.JointStatus(reference.joint) == 0 &&
				world.destroys == calls+1 && !a.HasComponent<PhysicsOwnedJoint2D>(),
				"changed endpoint/ancestor geometry retires every joint kind exactly once");
			Check(owner.Sweep() == .None && world.destroys == calls+1 &&
				a.Transform.Version == versionA && b.Transform.Version == versionB && spatial.HasBody &&
				scene.Bodies2D.TryResolve(ra,?) && scene.Bodies2D.TryResolve(rb,?),
				"geometry cleanup preserves poses and both dimensions' bodies");
			// Keep pre-fix trials independent even if stale geometry was retained.
			if (owner.Count != 0) Check(owner.Release(reference) == .None,"trial cleanup");
		}
		// Zero anchors isolate fixed-frame/slider-axis changes from anchor scale.
		parent.LocalScale = .One; parent.LocalRotation = .Identity;
		a.Transform.LocalScale = .One; a.Transform.LocalRotation = .Identity;
		b.Transform.LocalScale = .One; b.Transform.LocalRotation = .Identity;
		joint.anchor = .Zero; joint.connectedAnchor = .Zero;
		for (int kind < 5) for (int endpoint < 2)
		{
			joint.kind = (.)kind;
			a.Transform.LocalScale = .One; b.Transform.LocalScale = .One;
			PhysicsJointReference2D reference = default;
			Check(owner.Create(a,out reference) == .None,"axis-only trial creation");
			let transform = endpoint == 0 ? a.Transform : b.Transform;
			transform.LocalScale = .(2,3,1);
			let oriented = kind == 0 || kind == 2;
			Check(owner.Sweep() == .None && owner.Count == (oriented ? 0 : 1) &&
				world.JointStatus(reference.joint) == (oriented ? 0 : 1),
				"orientation-only changes retire fixed/slider but preserve point constraints");
			if (owner.Count != 0) Check(owner.Release(reference) == .None,"axis-only cleanup");
		}
		parent.LocalScale = .One; a.Transform.LocalScale = .One; b.Transform.LocalScale = .One;
		joint.anchor = .(1,1); joint.connectedAnchor = .(1,1);
		PhysicsJointReference2D tolerance = default;
		Check(owner.Create(a,out tolerance) == .None,"roundoff trial creation");
		for (int edit < 20)
		{
			b.Transform.LocalScale = .(1+edit*1.0e-6f,1,1);
			Check(owner.Sweep() == .None,"small geometry edit sweep");
			if (edit < 5) Check(owner.Count == 1,"sub-tolerance roundoff retains assignment");
		}
		Check(owner.Count == 0 && world.JointStatus(tolerance.joint) == 0,
			"small edits compare to creation snapshot and cannot accumulate unlimited drift");
		parent.LocalScale = .One; a.Transform.LocalScale = .One; b.Transform.LocalScale = .One;
		PhysicsJointReference2D first = default;
		Check(owner.Create(a,out first) == .None,"geometry recovery creation");
		b.Transform.LocalScale = .(2,2,1); world.refuseDestroy = true;
		scene.FixedUpdate();
		Check(owner.Count == 1 && world.steps == 0 && scene.Contacts2D.Tick == 0 && scene.OwnedBodies2D.Count == 2,
			"geometry release failure retains endpoints and withholds solve/contact capture");
		// Reverting the edit cannot cancel a release already awaiting recovery.
		b.Transform.LocalScale = .One; world.refuseDestroy = false; scene.FixedUpdate();
		Check(owner.Count == 0 && world.steps == 1 && world.JointStatus(first.joint) == 0 &&
			owner.Release(first) == .InvalidReference,"geometry release retry survives edit reversal");
		PhysicsJointReference2D replacement = default;
		Check(owner.Create(a,out replacement) == .None && replacement != first && owner.Sweep() == .None && owner.Count == 1,
			"fresh explicit creation prepares current geometry and remains stable");
		Check(owner.Release(replacement) == .None,"geometry replacement cleanup");
		Console.WriteLine(sFailed == beforeFailures ? "D3b joint-geometry RESULT PASS" : "D3b joint-geometry RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0; Lifecycle(); Recovery(); EffectiveMotion(); Geometry();
		Console.WriteLine(scope $"D3b joint-ownership RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (automatic synchronization/pose coordinator pending)");
		return sFailed;
	}
}
