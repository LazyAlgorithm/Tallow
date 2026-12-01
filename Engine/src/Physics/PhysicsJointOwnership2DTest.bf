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
		public bool refuseDestroy, refuseConfigure, refuseStatus, failAfterConfigure, refuseCreate;
		public int steps, destroys, configurations;
		public uint32 configuredJoint;
		public this() : base(null,Rapier2DNative.tn_physics2d_new()) { }
		public override bool DestroyJoint(uint32 joint) { destroys++; return !refuseDestroy && base.DestroyJoint(joint); }
		public override uint32 CreateJoint(uint32 a, uint32 b, PhysicsJointKind2D kind, Vector2 anchorA,
			Vector2 anchorB, float length, float stiffness, float damping, bool collide) =>
			refuseCreate ? 0 : base.CreateJoint(a,b,kind,anchorA,anchorB,length,stiffness,damping,collide);
		public override uint32 CreateFixedJoint(uint32 a, uint32 b, PhysicsPose2D frameA,
			PhysicsPose2D frameB, bool collide) =>
			refuseCreate ? 0 : base.CreateFixedJoint(a,b,frameA,frameB,collide);
		public override uint32 CreateSliderJoint(uint32 a, uint32 b, Vector2 anchorA, Vector2 anchorB,
			Vector2 axisA, Vector2 axisB, bool collide) =>
			refuseCreate ? 0 : base.CreateSliderJoint(a,b,anchorA,anchorB,axisA,axisB,collide);
		public override int JointStatus(uint32 joint) => refuseStatus ? -1 : base.JointStatus(joint);
		public override PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls)
		{
			configuredJoint = joint; configurations++;
			if (refuseConfigure) return .ProviderFailure;
			let result = base.ConfigureJoint(joint,controls);
			return failAfterConfigure ? .ProviderFailure : result;
		}
		public override bool Step(float dt) { steps++; return base.Step(dt); }
	}

	static void Lifecycle()
	{
		let scene = scope Scene(), peer = scope Scene();
		let a = Actor(scene), b = Actor(scene), foreign = Actor(peer);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		// A coexisting 3D body must not take planar authority in these gates.
		a.Transform.physicsPoseOwner = .Physics2D;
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
		// This section's authored joint must not be recreated by later automatic passes.
		joint.enabled = false;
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
			// A still-eligible authored joint is recreated automatically once its
			// invalid/stale ledger entry is retired. Disabled/removed components, a
			// disabled/removed endpoint or a destroyed object retire without recreation.
			let recreated = reason == 2 || reason == 4 || reason >= 7;
			scene.FixedUpdate();
			let count = owner.Count; let status = world.JointStatus(first.joint);
			let release = owner.Release(first);
			let marker = !recreated || (x.HasComponent<PhysicsOwnedJoint2D>() &&
				scene.World.Get<PhysicsOwnedJoint2D>(x.Entity).reference != first);
			Check(count == (recreated ? 1 : 0) && status == 0 && release == .InvalidReference && marker,
				"fixed cleanup retires invalid/removed/edited links and recreates eligible authored joints");
			Check(scene.OwnedBodies2D.Sweep(true) == .None,"trial endpoint cleanup");
			// Destroy trial objects so later automatic passes cannot recreate them.
			// Reason 6 already freed x outright; reason 5 deferred y's destruction.
			if (reason != 6 && !x.IsDestroyed) scene.DestroyImmediate(x);
			if (reason != 5 && !y.IsDestroyed) scene.DestroyImmediate(y);
			if (!z.IsDestroyed) scene.DestroyImmediate(z);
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
		// Successful retirement is followed by automatic creation from current authoring.
		Check(world.steps == 1 && owner.Count == 1 && world.JointStatus(first.joint) == 0 &&
			owner.Release(first) == .InvalidReference,"recovered cleanup retires then recreates the eligible authored joint before one solve");
		Check(a.HasComponent<PhysicsOwnedJoint2D>(),"automatic recreation publishes same-entity state");
		let automatic = scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference;
		Check(owner.Release(automatic) == .None,"recovery automatic cleanup");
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
		Check(world.steps == 2 && owner.Count == 1 && a.HasComponent<PhysicsOwnedJoint2D>() &&
			world.JointStatus(partial) == 0,"private recovery destroys the partial and recreates from current authoring");
		let recovered = scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference;
		world.refuseStatus = true; Check(owner.Release(recovered) == .ProviderFailure,"unavailable status is not absence");
		scene.FixedUpdate(); Check(world.steps == 2 && owner.Count == 1,"status failure withholds solve");
		world.refuseStatus = false; scene.FixedUpdate();
		Check(world.steps == 3 && owner.Count == 1 && a.HasComponent<PhysicsOwnedJoint2D>(),
			"status retry retires then recreates the eligible authored joint before one resumed solve");
		Check(owner.Release(scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference) == .None,"status retry cleanup");
		Check(owner.Create(a,out reference) == .None,"ordered endpoint cleanup setup");
		world.refuseDestroy = true; b.GetComponent<Rigidbody2D>().enabled = false;
		scene.FixedUpdate();
		Check(world.steps == 3 && owner.Count == 1 && scene.OwnedBodies2D.Count == 2,
			"failed joint release withholds endpoint teardown as well as solve");
		world.refuseDestroy = false; scene.FixedUpdate();
		Check(world.steps == 4 && owner.Count == 0 && scene.OwnedBodies2D.Count == 1,
			"joint release precedes disabled endpoint release and resumed solve");
		b.GetComponent<Rigidbody2D>().enabled = true; Body(scene,b);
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
		// A coexisting 3D body must not take planar authority in these gates.
		a.Transform.physicsPoseOwner = .Physics2D;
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
		Check(owner.Count == 1 && world.steps == 1 && world.JointStatus(first.joint) == 0 &&
			owner.Release(first) == .InvalidReference,"retry finishes retirement and recreates with restored authority before one resumed solve");
		let automatic = scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference;
		Check(automatic != first && world.JointStatus(automatic.joint) == 1 &&
			scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).a == ra && scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).b == rb,
			"automatic recreation resolves current endpoint assignments");
		Check(owner.Sweep() == .None && owner.Count == 1 && owner.Release(automatic) == .None,"stable dynamic follower pair retained");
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
		// A coexisting 3D body must not take planar authority in these gates.
		a.Transform.physicsPoseOwner = .Physics2D;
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
		Check(owner.Count == 1 && world.steps == 1 && world.JointStatus(first.joint) == 0 &&
			owner.Release(first) == .InvalidReference,"geometry release retry survives edit reversal and recreates");
		let replacement = scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference;
		Check(replacement != first && owner.Sweep() == .None && owner.Count == 1 &&
			world.JointStatus(replacement.joint) == 1,"automatic recreation prepares current geometry and remains stable");
		Check(owner.Release(replacement) == .None,"geometry replacement cleanup");
		Console.WriteLine(sFailed == beforeFailures ? "D3b joint-geometry RESULT PASS" : "D3b joint-geometry RESULT FAIL");
	}

	static void LiveControls()
	{
		let before = sFailed;
		let scene = scope Scene(); let a = Actor(scene), b = Actor(scene);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		// A coexisting 3D body must not take planar authority in these gates.
		a.Transform.physicsPoseOwner = .Physics2D;
		scene.StartPlay(); spatial.EnsureBody(); delete scene.Physics2D;
		let world = new FaultWorld(); scene.[Friend]Physics2D = world; world.SetGravity(.Zero);
		let ra = Body(scene,a), rb = Body(scene,b); let owner = scene.OwnedJoints2D;
		Check(world.SetMotion(rb.body,.Static),"live controls static endpoint");
		let versionA = a.Transform.Version, versionB = b.Transform.Version;
		for (int kind = 1; kind <= 2; kind++)
		{
			joint.kind = (.)kind;
			joint.limitEnabled = false; joint.motorEnabled = false;
			joint.minimum = 0; joint.maximum = 0; joint.targetPosition = 0; joint.targetVelocity = 0;
			joint.motorStiffness = 0; joint.motorDamping = 0; joint.maxForce = 0;
			world.SetPose(ra.body,.() { position = .(2,3) }); world.SetVelocity(ra.body,.());
			PhysicsJointReference2D reference = default;
			Check(owner.Create(a,out reference) == .None,"live controls creation");
			var calls = world.configurations; let destroys = world.destroys;
			Check(owner.Sweep() == .None && owner.Sweep() == .None && world.configurations == calls,
				"unchanged controls do not reconfigure or wake");
			joint.limitEnabled = true; joint.motorEnabled = true;
			let unit = kind == 1 ? Mathf.Rad2Deg : 1.0f;
			joint.minimum = -0.3f*unit; joint.maximum = 0.4f*unit;
			joint.targetVelocity = 2*unit; joint.motorDamping = 20; joint.maxForce = 100;
			let saved = joint.Data;
			Check(owner.Sweep() == .None && owner.Count == 1 && world.configurations == calls+1 &&
				scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference == reference && world.destroys == destroys &&
				joint.Data == saved,"live controls preserve assignment and authored units");
			// The new controls must affect the retained native constraint, not just its ledger.
			if (owner.Count == 1)
			{
				for (int i < 120) Check(owner.Sweep() == .None && world.Step(1.0f/60),"live upper-limit solve");
				PhysicsPose2D pose = default;
				// A is the moving endpoint, so its relative joint coordinate is negated.
				Check(world.GetPose(ra.body,out pose) && Math.Abs((kind == 1 ? -pose.angle : 2-pose.position.x)-0.4f) < 0.02f,
					"retained authored motor reaches upper limit");
				joint.targetVelocity = -2*unit;
				Check(owner.Sweep() == .None,"live motor reversal");
				for (int i < 120) Check(world.Step(1.0f/60),"live lower-limit solve");
				Check(world.GetPose(ra.body,out pose) && Math.Abs((kind == 1 ? -pose.angle : 2-pose.position.x)+0.3f) < 0.02f,
					"retained authored motor reaches lower limit");
				joint.targetPosition = 0.1f*unit; joint.targetVelocity = 0;
				joint.motorStiffness = 50; joint.motorDamping = 10;
				Check(world.SleepOperation(ra.body,0) && owner.Sweep() == .None && world.Step(1.0f/60) &&
					!world.SleepOperation(ra.body,2),"changed controls wake sleeping retained endpoint");
				for (int i < 239) Check(world.Step(1.0f/60),"live position-motor solve");
				Check(world.GetPose(ra.body,out pose) && Math.Abs((kind == 1 ? -pose.angle : 2-pose.position.x)-0.1f) < 0.02f,
					"retained authored position motor uses correct units");
				joint.motorEnabled = false; joint.limitEnabled = false;
				Check(owner.Sweep() == .None,"live disable controls");
				calls = world.configurations;
				Check(world.SleepOperation(ra.body,0) && owner.Sweep() == .None && world.configurations == calls &&
					world.SleepOperation(ra.body,2),"unchanged disabled controls preserve sleep");
				Check(owner.Release(reference) == .None,"live trial cleanup");
			}
		}
		Check(a.Transform.Version == versionA && b.Transform.Version == versionB && spatial.HasBody &&
			scene.Bodies2D.TryResolve(ra,?) && scene.Bodies2D.TryResolve(rb,?),"live controls preserve shared poses and both bodies");
		// Provider failures may occur after mutation: a reversal must still configure
		// the current authored snapshot before any planar solve is permitted.
		joint.kind = .Hinge; PhysicsJointReference2D first = default;
		Check(owner.Create(a,out first) == .None,"live recovery setup");
		joint.motorEnabled = true; joint.targetVelocity = 90;
		world.failAfterConfigure = true; let tick = scene.Contacts2D.Tick; let failedSteps = world.steps;
		scene.FixedUpdate();
		Check(owner.Count == 1 && world.steps == failedSteps && world.JointStatus(first.joint) == 1 && scene.Contacts2D.Tick == tick,
			"failed live configure retains assignment and withholds contact capture");
		let steps = world.steps; let retryCalls = world.configurations;
		joint.motorEnabled = false; joint.targetVelocity = 0;
		scene.FixedUpdate();
		// Starts and the pre-solve sweep each retry the uncertain controls once.
		Check(world.steps == steps && world.configurations == retryCalls+2 && owner.Count == 1,
			"edit reversal still retries uncertain provider controls and withholds solve");
		world.failAfterConfigure = false; scene.FixedUpdate();
		Check(world.steps == steps+1 && scene.Contacts2D.Tick == tick+1 && owner.Count == 1 &&
			scene.World.Get<PhysicsOwnedJoint2D>(a.Entity).reference == first,
			"successful retry resumes exactly one planar solve with same assignment");
		joint.targetVelocity = 15;
		let deferredCalls = world.configurations;
		scene.World.DeferBegin();
		Check(owner.Sweep() == .DeferredWorld && world.configurations == deferredCalls,"deferred sweep cannot apply live controls");
		scene.World.DeferEnd();
		world.refuseConfigure = true;
		Check(owner.Sweep() == .ProviderFailure && owner.Count == 1,"pre-mutation failure also retains controls retry");
		joint.enabled = false; world.refuseDestroy = true;
		Check(owner.Sweep() == .ProviderFailure && owner.Count == 1,"removal during configure recovery retains failed release");
		world.refuseDestroy = false; world.refuseConfigure = false;
		Check(owner.Sweep() == .None && owner.Count == 0 && world.JointStatus(first.joint) == 0,"removal supersedes configure recovery");
		joint.enabled = true;
		Check(owner.Create(a,out first) == .None,"latest controls retry setup");
		joint.motorEnabled = true; joint.targetVelocity = 30; world.refuseConfigure = true;
		Check(owner.Sweep() == .ProviderFailure,"latest controls retry failure");
		joint.targetVelocity = -45; world.refuseConfigure = false;
		let latestCalls = world.configurations;
		Check(owner.Sweep() == .None && owner.Count == 1 && world.configurations == latestCalls+1 &&
			owner.Sweep() == .None && world.configurations == latestCalls+1,
			"recovery acknowledges latest authored controls once");
		Check(owner.Release(first) == .None,"latest controls cleanup");
		Check(owner.Create(a,out first) == .None,"invalid controls setup");
		joint.maximum = float.NaN;
		let invalidCalls = world.configurations;
		Check(owner.Sweep() == .None && owner.Count == 0 && world.configurations == invalidCalls,
			"invalid controls retire without passing malformed data to provider");
		Console.WriteLine(sFailed == before ? "D3b joint-live-controls RESULT PASS" : "D3b joint-live-controls RESULT FAIL");
	}

	/// Authored joints consumed by the scene pipeline with no manual creation.
	static void Automatic()
	{
		let before = sFailed;
		let scene = scope Scene();
		let anchor = scene.CreateGameObject("automatic joint anchor");
		anchor.Transform.Position = .(0,3,0);
		anchor.AddComponent<Rigidbody2D>().bodyType = .Static;
		anchor.AddComponent<Collider2D>();
		let actor = scene.CreateGameObject("automatic joint actor");
		actor.Transform.Position = .(0,1,0);
		actor.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		actor.AddComponent<Collider2D>();
		let joint = actor.AddComponent<Joint2D>(); joint.kind = .Rope; joint.distance = 2;
		joint.ConnectedTo = anchor.GetComponent<Rigidbody2D>();
		scene.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false,"automatic joint provider"); return; }
		let owner = scene.OwnedJoints2D;
		Check(world.SetGravity(.(0,-9.81f)),"automatic joint gravity");
		Check(owner.Count == 0 && joint.SimulationStatus == .SynchronizationPending &&
			!actor.HasComponent<PhysicsOwnedJoint2D>(),"authored joints wait for the pipeline");
		scene.FixedUpdate();
		Check(owner.Count == 1 && actor.HasComponent<PhysicsOwnedJoint2D>() &&
			joint.SimulationStatus == .Synchronized,"authored joint appears automatically after Starts");
		let first = scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).reference;
		let actorBody = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		let anchorBody = scene.World.Get<PhysicsOwnedBody2D>(anchor.Entity).reference;
		Check(scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).a == actorBody &&
			scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).b == anchorBody &&
			world.JointStatus(first.joint) == 1,"automatic joint records complete endpoint assignments");
		PhysicsPose2D pose = default;
		for (int tick < 120) scene.FixedUpdate();
		Check(world.GetPose(actorBody.body,out pose) && Math.Abs(pose.position.y-1.0f) < 0.05f,
			"automatic joint constrains the dynamic endpoint in the fixed-step scene");
		// Construction edits replace the assignment from fresh authoring.
		joint.distance = 1.5f;
		scene.FixedUpdate();
		let edited = scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).reference;
		Check(owner.Count == 1 && edited != first && world.JointStatus(first.joint) == 0 &&
			world.JointStatus(edited.joint) == 1,"construction edit recreates the automatic joint");
		// Endpoint body replacement changes both assignments and is consumed in one pass.
		actor.GetComponent<Collider2D>().halfExtents = .(1.5f,0.75f);
		scene.FixedUpdate();
		let replacedBody = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference;
		let replaced = scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).reference;
		Check(replacedBody != actorBody && replaced != edited && owner.Count == 1 &&
			scene.World.Get<PhysicsOwnedJoint2D>(actor.Entity).a == replacedBody &&
			world.JointStatus(replaced.joint) == 1,
			"endpoint body replacement recreates the automatic joint from current assignments");
		// Invalid authoring retires without blocking the solve and recovers when corrected.
		joint.distance = float.NaN;
		var ticks = scene.Contacts2D.Tick;
		scene.FixedUpdate();
		Check(owner.Count == 0 && !actor.HasComponent<PhysicsOwnedJoint2D>() &&
			joint.SimulationStatus == .InvalidDistance && scene.Contacts2D.Tick == ticks+1,
			"invalid joint authoring retires without blocking the solve");
		joint.distance = 1.5f;
		scene.FixedUpdate();
		Check(owner.Count == 1 && joint.SimulationStatus == .Synchronized,
			"corrected joint authoring is consumed automatically");
		joint.enabled = false;
		scene.FixedUpdate();
		Check(owner.Count == 0 && !actor.HasComponent<PhysicsOwnedJoint2D>() &&
			joint.SimulationStatus == .SynchronizationPending,"disabled authored joint retires without recreation");
		joint.enabled = true;
		scene.FixedUpdate();
		Check(owner.Count == 1 && joint.SimulationStatus == .Synchronized,
			"re-enabled authored joint is recreated automatically");
		anchor.GetComponent<Rigidbody2D>().enabled = false;
		scene.FixedUpdate();
		Check(owner.Count == 0 && scene.OwnedBodies2D.Count == 1 && !anchor.HasComponent<PhysicsOwnedBody2D>(),
			"disabled endpoint retires the joint without recreation");
		anchor.GetComponent<Rigidbody2D>().enabled = true;
		scene.FixedUpdate();
		Check(owner.Count == 1 && scene.OwnedBodies2D.Count == 2 && joint.SimulationStatus == .Synchronized,
			"restored endpoint body and joint are recreated automatically");
		// A static pair cannot hold a constraint but must not withhold the solve.
		let staticA = scene.CreateGameObject("static joint a");
		staticA.Transform.Position = .(10,0,0);
		staticA.AddComponent<Rigidbody2D>().bodyType = .Static;
		staticA.AddComponent<Collider2D>();
		let staticB = scene.CreateGameObject("static joint b");
		staticB.Transform.Position = .(12,0,0);
		staticB.AddComponent<Rigidbody2D>().bodyType = .Static;
		staticB.AddComponent<Collider2D>();
		let staticJoint = staticA.AddComponent<Joint2D>();
		staticJoint.ConnectedTo = staticB.GetComponent<Rigidbody2D>();
		ticks = scene.Contacts2D.Tick;
		scene.FixedUpdate();
		Check(owner.Count == 1 && !staticA.HasComponent<PhysicsOwnedJoint2D>() &&
			staticJoint.SimulationStatus == .SynchronizationPending && scene.Contacts2D.Tick == ticks+1,
			"pair without dynamic motion stays pending without blocking the solve");
		scene.DestroyImmediate(anchor);
		scene.FixedUpdate();
		Check(owner.Count == 0 && scene.OwnedBodies2D.Count == 3,
			"destroyed endpoint retires the automatic joint");
		scene.StopPlay();
		// Provider creation failure withholds exactly the retried tick.
		let faulty = scope Scene();
		let faultAnchor = faulty.CreateGameObject("faulty joint anchor");
		faultAnchor.Transform.Position = .(0,3,0);
		faultAnchor.AddComponent<Rigidbody2D>().bodyType = .Static;
		faultAnchor.AddComponent<Collider2D>();
		let faultActor = faulty.CreateGameObject("faulty joint actor");
		faultActor.Transform.Position = .(0,1,0);
		faultActor.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		faultActor.AddComponent<Collider2D>();
		let faultJoint = faultActor.AddComponent<Joint2D>(); faultJoint.kind = .Rope; faultJoint.distance = 2;
		faultJoint.ConnectedTo = faultAnchor.GetComponent<Rigidbody2D>();
		faulty.StartPlay(); delete faulty.Physics2D;
		let faultWorld = new FaultWorld(); faulty.[Friend]Physics2D = faultWorld;
		faultWorld.refuseCreate = true;
		let faultTicks = faulty.Contacts2D.Tick;
		faulty.FixedUpdate();
		Check(faulty.OwnedJoints2D.Count == 0 && faultWorld.steps == 0 && faulty.Contacts2D.Tick == faultTicks &&
			faulty.OwnedBodies2D.Count == 2,"automatic joint creation failure withholds the planar step for retry");
		faultWorld.refuseCreate = false;
		faulty.FixedUpdate();
		Check(faulty.OwnedJoints2D.Count == 1 && faultWorld.steps == 1 && faulty.Contacts2D.Tick == faultTicks+1 &&
			faultJoint.SimulationStatus == .Synchronized,"automatic joint creation retry resumes exactly one solve");
		faulty.StopPlay();
		Console.WriteLine(sFailed == before ? "D3b joint-automatic RESULT PASS" : "D3b joint-automatic RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0; Lifecycle(); Recovery(); EffectiveMotion(); Geometry(); LiveControls(); Automatic();
		Console.WriteLine(scope $"D3b joint-ownership RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
