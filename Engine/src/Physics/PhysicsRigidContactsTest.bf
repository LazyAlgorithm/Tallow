using System;
using System.Collections;

namespace Tallow;

static class PhysicsRigidContactsTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b rigid reconciliation: {what}"); }
	}
	static PhysicsBodyContact Endpoint(uint32 a, uint32 b, int32 sensor = 0) => .() {
		bodyA = a, bodyB = b, objectA = 0x1234567800000000 + a, objectB = 0x1234567800000000 + b,
		sensor = sensor, point = .(1,2,3), normal = .(0,1,0), speed = 4 };
	static PhysicsRigidPairEvent Event(uint32 a, uint32 b, bool started, int32 sensor = 0) => .() {
		bodyA = a, bodyB = b, objectA = 0x1234567800000000 + a, objectB = 0x1234567800000000 + b,
		sensor = sensor, started = started ? 1 : 0 };
	static void Kinds(PhysicsRigidContacts state, StringView kinds, StringView what)
	{
		Check(state.RecordCount == kinds.Length,what);
		for (int i < Math.Min(state.RecordCount,kinds.Length)) Check(state.RecordAt(i).contact.kind == kinds[i] - '0',what);
	}

	static void Snapshots()
	{
		let state = scope PhysicsRigidContacts(null);
		PhysicsBodyContact[2] endpoints = .(Endpoint(9,4),Endpoint(4,9));
		PhysicsRigidPairEvent[2] start = .(Event(9,4,true),Event(4,9,true));
		state.[Friend]Publish(1,endpoints,start);
		Kinds(state,"0","reciprocal endpoints/duplicate starts produce one Enter");
		let enter = state.RecordAt(0);
		Check(state.PairCount == 1 && enter.hasEndpoint && enter.contact.bodyA == 4 && enter.contact.bodyB == 9 &&
			enter.contact.objectA == 0x1234567800000004 && enter.contact.objectB == 0x1234567800000009 &&
			enter.contact.normal.y == -1 && enter.contact.speed == 4,"canonical full identities and geometry");
		PhysicsRigidPairEvent[4] cache = .(Event(4,9,false),Event(4,9,true),Event(4,9,false),Event(4,9,true));
		state.[Friend]Publish(2,endpoints,cache);
		Kinds(state,"2","boundary-persistent pair suppresses cache churn");
		Check(state.RecordAt(0).hasEndpoint,"Stay includes final manifold");
		state.[Friend]Publish(3,endpoints,.());
		Kinds(state,"2","sleeping endpoint stays without raw events");
		state.[Friend]Publish(4,.(),.());
		Kinds(state,"1","missing endpoint synthesizes one Exit");
		Check(!state.RecordAt(0).hasEndpoint && state.RecordAt(0).contact.normal == Vector3.Zero && state.PairCount == 0,
			"Exit does not invent geometry");
		state.[Friend]Publish(5,.(),cache);
		Kinds(state,"0101","transient starts/stops preserve order and unmatched start gets final Exit");
		for (int i < state.RecordCount) Check(!state.RecordAt(i).hasEndpoint,"CCD without endpoint has explicit absent geometry");
		state.[Friend]Publish(6,.(),.()); Kinds(state,"","no repeated transient exits");
		PhysicsRigidPairEvent[4] recontact = .(Event(4,9,true),Event(4,9,false),Event(4,9,true),Event(4,9,true));
		state.[Friend]Publish(7,endpoints,recontact);
		Kinds(state,"010","new pair retains intra-tick reentry without duplicate starts");
		Check(!state.RecordAt(1).hasEndpoint,"transient Exit cannot borrow reentry geometry");

		// Sensor identity changes close the solid pair and open a distinct trigger.
		PhysicsBodyContact[1] sensor = .(Endpoint(4,9,1));
		PhysicsRigidPairEvent[2] changed = .(Event(4,9,false),Event(4,9,true,1));
		state.[Friend]Publish(8,sensor,changed); Kinds(state,"10","sensor conversion is Exit then Enter");
		Check(state.PairCount == 1 && state.RecordAt(0).contact.sensor == 0 && state.RecordAt(1).contact.sensor == 1,
			"solid/trigger histories are distinct");
		state.Clear();
		PhysicsBodyContact[1] prior = .(Endpoint(4,9));
		state.[Friend]Publish(1,prior,.());
		var replacement = Endpoint(4,9); replacement.objectB++;
		PhysicsBodyContact[1] replaced = .(replacement);
		state.[Friend]Publish(2,replaced,.());
		Check(state.RecordCount == 2 && state.PairCount == 1 && state.RecordAt(0).contact.objectB != state.RecordAt(1).contact.objectB,
			"same body IDs with new object identity cannot inherit Stay");
		state.Clear();
		let many = scope List<PhysicsBodyContact>();
		for (int i = 160; i > 0; i--) many.Add(Endpoint((uint32)i,1000));
		state.[Friend]Publish(1,.(many.Ptr,many.Count),.());
		Check(state.RecordCount == 160 && state.PairCount == 160,"unbounded endpoint set");
		for (int i < 160) Check(state.RecordAt(i).contact.bodyA == (uint32)(i+1),"sorted fallback Enter order");
		state.[Friend]Publish(2,.(),.());
		for (int i < 160) Check(state.RecordAt(i).contact.bodyA == (uint32)(i+1) && state.RecordAt(i).contact.kind == 1,"sorted fallback Exit order");
		Check(state.Capture(2) == .InvalidTick && state.Capture(0) == .InvalidTick &&
			state.Capture(3) == .ReadFailed && state.Tick == 2 && state.RecordCount == 160,"failed captures preserve tick and publication");
		state.Clear(); Check(state.Tick == 0 && state.PairCount == 0 && state.RecordCount == 0,"Clear drops history");
		PhysicsRigidPairEvent[4] jobs = .(Event(7,9,true),Event(4,9,true,1),Event(7,9,false),Event(4,9,false,1));
		state.[Friend]Publish(1,.(),jobs);
		Kinds(state,"0101","two transient pairs");
		for (int i < state.RecordCount)
			Check(state.RecordAt(i).contact.bodyA == (i < 2 ? 4 : 7),"pairs dispatch in body order, whichever job reported first");
	}

	static PhysicsWorldSettings Settings(bool legacy) => .() { bodyCapacity = 64, bodyPairCapacity = 256,
		contactCapacity = 128, gravity = .Zero, lengthScale = 1, minimumShapeExtent = 0.001f, contactEvents = legacy };
	static PhysicsBodyDesc Desc(PhysicsMotion motion, bool sensor, float x, uint64 object) => .() {
		motion = motion, sensor = sensor, position = .(x,0,0), rotation = .Identity,
		objectCode = PhysicsLayerTable.ObjectCode(motion == .Static ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass,0,0),
		allowSleeping = true, gravityFactor = 0, overrideMass = true, mass = 1, userData = object, wantedId = uint32.MaxValue };
	static void Step(PhysicsBackendWorld world)
	{
		world.BeginContactStep(); world.Step(1.0f/60,var error,var ms); Check(error == 0,"real solve succeeds");
	}

	/// Inject errors at the public provider seam after actual native reads.
	class ReadFailureWorld : JoltPhysicsBackendWorld
	{
		public int mode;
		public this() : base(Settings(false)) {}
		public override int32 RigidBodyIds(Span<uint32> into)
		{
			let count = base.RigidBodyIds(into);
			if (mode == 5) return -1;
			return (mode == 6 && !into.IsEmpty) ? count+1 : count;
		}
		public override int32 ProbeBodyContacts(uint32 bodyId, Span<PhysicsBodyContact> into)
		{
			let count = base.ProbeBodyContacts(bodyId,into);
			if (mode == 1) return -1;
			if (mode == 2 && !into.IsEmpty) return count+1;
			return count;
		}
		public override int32 RigidPairEvents(Span<PhysicsRigidPairEvent> into)
		{
			if (mode == 4 || mode >= 7)
			{
				if (!into.IsEmpty)
				{
					var event = Event(900,901,true);
					if (mode == 4) event.bodyB = uint32.MaxValue;
					if (mode == 7) event.bodyB = event.bodyA;
					if (mode == 8) event.started = 2;
					if (mode == 9) event.sensor = 2;
					into[0] = event;
				}
				return 1;
			}
			let count = base.RigidPairEvents(into);
			return (mode == 3 && !into.IsEmpty) ? count+1 : count;
		}
	}

	static void Native(bool legacy)
	{
		let provider = PhysicsBackends.Find("Jolt",.Three);
		if (provider == null) { Check(false,"Jolt available"); return; }
		let world = provider.CreateWorld(Settings(legacy));
		defer delete world;
		let state = scope PhysicsRigidContacts(world);
		Check(state.Capture(1) == .ReadFailed,"disabled stream rejects capture even with no bodies");
		Check(world.EnableRigidPairEvents(true),"enable stream");
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		let a = world.CreateBody(Desc(.Dynamic,false,0,0x1234567800000001),shape);
		let b = world.CreateBody(Desc(.Static,true,0,0x1234567800000002),shape);
		let peer = provider.CreateWorld(Settings(false));
		defer delete peer;
		let peerState = scope PhysicsRigidContacts(peer);
		peer.EnableRigidPairEvents(true);
		Check(peer.CreateBody(Desc(.Dynamic,false,-10,0x1234567800000001),shape) == a &&
			peer.CreateBody(Desc(.Static,true,10,0x1234567800000002),shape) == b,"live worlds have aliasing local body IDs");
		Step(peer); Check(peerState.Capture(1) == .None && peerState.PairCount == 0 && peerState.RecordCount == 0,
			"aliasing identities in another world have independent contact state");
		Step(world); Check(state.Capture(1) == .None,"capture actual solve"); Kinds(state,"0","actual trigger Enter");
		Check(state.RecordAt(0).hasEndpoint,"actual endpoint geometry present");
		let old = scope List<PhysicsContactEvent>();
		Check(world.CollectContacts(old) == (legacy ? 1 : 0) && (!legacy || old[0].kind == 0),"legacy stream remains independent");
		bool rawRemoval = false;
		PhysicsRigidPairEvent[4] raw = .();
		for (uint64 tick = 2; tick <= 180; tick++)
		{
			Step(world);
			let count = world.RigidPairEvents(raw);
			for (int i < count) if (raw[i].started == 0) rawRemoval = true;
			Check(state.Capture(tick) == .None && state.PairCount == 1,"sleeping pair remains active");
			Kinds(state,"2","sleep/cache removal cannot become gameplay Exit");
		}
		Check(rawRemoval && world.IsSleeping(a),"real Jolt sleeping cache eviction exercised");
		world.ActivateBody(a); Step(world);
		Check(state.Capture(181) == .None,"capture waking solver"); Kinds(state,"2","wake/cache rebuild stays");
		// Solve, then move the follower, then capture without a second integration.
		Step(world); world.SetBodyPose(a,.(5,0,0),.Identity,false);
		world.InvalidateBodyContacts(a);
		world.GetBodyPose(a,var position,var rotation);
		let velocity = world.GetLinearVelocity(a);
		Check(state.Capture(182) == .None,"capture post-solve follower endpoint"); Kinds(state,"1","post-solve follower leaves immediately");
		world.GetBodyPose(a,var after,var afterRotation);
		Check(after == position && afterRotation == rotation && world.GetLinearVelocity(a) == velocity,"reconciliation never integrates");
		Step(world); Check(state.Capture(183) == .None,"capture subsequent cache removal"); Kinds(state,"","next-solve stale removal cannot duplicate Exit");
		Step(world); world.SetBodyPose(a,.Zero,.Identity,false); world.InvalidateBodyContacts(a);
		Check(state.Capture(184) == .None,"capture new follower overlap"); Kinds(state,"0","post-solve geometric Enter");
		Check(state.Capture(184) == .InvalidTick && state.RecordCount == 1,"same tick cannot publish twice");
		world.SetObjectCode(a,PhysicsLayerTable.ObjectCode(PhysicsLayerTable.StaticClass,0,0)); Step(world);
		Check(state.Capture(185) == .None,"capture physical filter exclusion"); Kinds(state,"1","physical exclusion removes endpoint pair");
		world.SetObjectCode(a,PhysicsLayerTable.ObjectCode(PhysicsLayerTable.MovingClass,0,0)); Step(world);
		Check(state.Capture(186) == .None,"capture physical filter restoration"); Kinds(state,"0","physical restoration reenters");
		world.DestroyBody(b); Step(world);
		Check(state.Capture(187) == .None,"capture removed body"); Kinds(state,"1","destroyed body Exit");
		Check(state.RecordAt(0).contact.objectB == 0x1234567800000002,"Exit retains destroyed full object identity");
		let replacement = world.CreateBody(Desc(.Static,true,0,3),shape);
		Check(replacement != b,"body slot generation changes"); Step(world);
		Check(state.Capture(188) == .None,"capture replacement"); Kinds(state,"0","replacement enters with new identity");
		world.EnableRigidPairEvents(false);
		Check(state.Capture(189) == .ReadFailed && state.Tick == 188 && state.RecordCount == 1,"failed provider read preserves publication");
		world.Clear(); state.Clear(); world.EnableRigidPairEvents(true); Step(world);
		Check(state.Capture(1) == .None && state.PairCount == 0 && state.RecordCount == 0,"world/state Clear permits clean reuse");
	}

	static void Failures()
	{
		let world = scope ReadFailureWorld();
		let state = scope PhysicsRigidContacts(world);
		world.EnableRigidPairEvents(true);
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		world.CreateBody(Desc(.Kinematic,false,0,1),shape);
		world.CreateBody(Desc(.Static,true,0,2),shape);
		Step(world); Check(state.Capture(1) == .None,"error fixture Enter");
		let contacts = scope List<PhysicsBodyContact>();
		contacts.Add(Endpoint(88,99));
		let ids = scope List<uint32>(); ids.Add(77);
		for (int mode = 1; mode <= 9; mode++)
		{
			world.mode = mode;
			let expected = (mode == 4 || mode >= 7) ? PhysicsRigidContactError.InvalidEvent : PhysicsRigidContactError.ReadFailed;
			Check(state.Capture(2) == expected && state.Tick == 1 && state.PairCount == 1 &&
				state.RecordCount == 1 && state.RecordAt(0).contact.kind == 0,"probe/stream count failure preserves publication");
			if (mode <= 2) Check(!world.ProbeTrackedContacts(contacts) && contacts.Count == 1 && contacts[0].bodyA == 88,
				"aggregate failure preserves caller output");
			if (mode == 1 || mode == 2 || mode == 5 || mode == 6)
				Check(!world.ProbeRigidContacts(contacts,ids) && contacts.Count == 1 && contacts[0].bodyA == 88 &&
					ids.Count == 1 && ids[0] == 77,"complete snapshot failure preserves both outputs");
		}
		world.mode = 0;
		Check(state.Capture(2) == .None,"failed tick may be retried"); Kinds(state,"2","retry has no phantom transitions");
	}

	static uint32 NativeBody(JoltPhysicsBackendWorld world, bool sensor, uint64 objectId)
	{
		// Bypass facade tracking exactly as native extensions do.
		let shape = Jolt.JPH_SphereShape_Create(0.5f);
		var position = Vector3.Zero; var rotation = Quaternion.Identity;
		let code = PhysicsLayerTable.ObjectCode(sensor ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass,0,0);
		let settings = Jolt.JPH_BodyCreationSettings_Create3(shape,&position,&rotation,
			sensor ? Jolt.MotionStatic : Jolt.MotionDynamic,code);
		Jolt.JPH_BodyCreationSettings_SetIsSensor(settings,sensor);
		Jolt.JPH_BodyCreationSettings_SetGravityFactor(settings,0);
		Jolt.JPH_BodyCreationSettings_SetUserData(settings,objectId);
		let id = Jolt.JPH_BodyInterface_CreateAndAddBody(world.[Friend]mBodyInterface,settings,Jolt.Activate);
		Jolt.JPH_BodyCreationSettings_Destroy(settings); Jolt.JPH_Shape_Destroy(shape);
		Check(id != uint32.MaxValue,"native body created"); return id;
	}

	static void NativeMembership()
	{
		let failures = sFailed;
		let world = scope JoltPhysicsBackendWorld(Settings(false));
		let state = scope PhysicsRigidContacts(world);
		world.EnableRigidPairEvents(true);
		let a = NativeBody(world,false,0x1234567800000001);
		let b = NativeBody(world,true,0x1234567800000002);
		Check(!world.GetBodyMotion(a,let motionA) && !world.GetBodyMotion(b,let motionB),"both bodies bypass facade tracking");
		let contacts = scope List<PhysicsBodyContact>(); let ids = scope List<uint32>();
		Check(world.ProbeTrackedContacts(contacts) && contacts.Count == 0,"tracked snapshot is intentionally incomplete");
		Check(world.ProbeRigidContacts(contacts,ids) && contacts.Count == 2 && ids.Count == 2,"complete snapshot includes reciprocal native-only endpoints");
		Step(world); Check(state.Capture(1) == .None,"native-only pair captures"); Kinds(state,"0","native-only Enter");
		for (uint64 tick = 2; tick <= 180; tick++)
		{
			Step(world); Check(state.Capture(tick) == .None && state.PairCount == 1,"native-only sleeping capture");
			Kinds(state,"2","native-only sleeping Stay");
		}
		Check(!Jolt.JPH_BodyInterface_IsActive(world.[Friend]mBodyInterface,a),"native dynamic body really sleeps");
		Jolt.JPH_BodyInterface_RemoveAndDestroyBody(world.[Friend]mBodyInterface,b);
		Step(world); Check(state.Capture(181) == .None,"native removal captures"); Kinds(state,"1","native-only Exit");
		Check(state.RecordCount == 1 && state.RecordAt(0).contact.objectB == 0x1234567800000002,"native Exit preserves full object identity");
		let replacement = NativeBody(world,true,0x1234567800000003);
		Check(replacement != b,"native slot generation changes"); Step(world);
		Check(state.Capture(182) == .None,"native replacement captures"); Kinds(state,"0","native replacement Enter");
		Jolt.JPH_BodyInterface_RemoveAndDestroyBody(world.[Friend]mBodyInterface,a);
		Jolt.JPH_BodyInterface_RemoveAndDestroyBody(world.[Friend]mBodyInterface,replacement);
		Step(world); Check(state.Capture(183) == .None,"both native endpoints removed"); Kinds(state,"1","history closes removed native pair");
		world.Clear(); state.Clear(); world.EnableRigidPairEvents(true); Step(world);
		Check(state.Capture(1) == .None && state.PairCount == 0,"native history resets on Clear");
		Console.WriteLine(scope $"D3b native-rigid-membership RESULT {(sFailed == failures ? "PASS" : "FAIL")}");
	}

	/// A raw transition is provenance even if neither body survives until Capture.
	/// Exercise both facade and native-extension creation with legacy collection
	/// enabled/disabled. No extra integration is allowed to "repair" the snapshot.
	static void DestroyedTransient(bool nativeOnly, bool legacy)
	{
		let failures = sFailed;
		let world = scope JoltPhysicsBackendWorld(Settings(legacy));
		let peer = scope JoltPhysicsBackendWorld(Settings(legacy));
		let state = scope PhysicsRigidContacts(world);
		let peerState = scope PhysicsRigidContacts(peer);
		world.EnableRigidPairEvents(true); peer.EnableRigidPairEvents(true);
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		let objectA = (uint64)0x1234567800000001;
		let objectB = (uint64)0x8765432100000002;
		let a = nativeOnly ? NativeBody(world,false,objectA) : world.CreateBody(Desc(.Dynamic,false,0,objectA),shape);
		let b = nativeOnly ? NativeBody(world,true,objectB) : world.CreateBody(Desc(.Static,true,0,objectB),shape);
		Step(world);
		Check(world.RigidPairEvents(.()) == 1,"new transient solver Enter exists before removal");
		// Native teardown bypasses facade bookkeeping for native-created bodies.
		if (nativeOnly)
		{
			Jolt.JPH_BodyInterface_RemoveAndDestroyBody(world.[Friend]mBodyInterface,a);
			Jolt.JPH_BodyInterface_RemoveAndDestroyBody(world.[Friend]mBodyInterface,b);
		}
		else { world.DestroyBody(a); world.DestroyBody(b); }
		Check(world.RigidBodyIds(.()) == 0,"both transient endpoints gone before first Capture");
		Check(state.Capture(1) == .None,"destroyed transient capture succeeds without current membership/history");
		Kinds(state,"01","destroyed transient retains Enter then Exit");
		for (int i < state.RecordCount)
		{
			let record = state.RecordAt(i);
			Check(!record.hasEndpoint && record.contact.objectA == objectA && record.contact.objectB == objectB &&
				record.contact.bodyA == Math.Min(a,b) && record.contact.bodyB == Math.Max(a,b),
				"destroyed transient has original full identities and no fabricated manifold");
		}
		Check(state.PairCount == 0 && state.Tick == 1 && state.Capture(1) == .InvalidTick,
			"transient closes once and repeated tick is rejected");
		Step(peer); Check(peerState.Capture(1) == .None && peerState.RecordCount == 0,"destroyed stream remains world-local");
		// Reuse freed slots before the next solve. Old deferred Removed callbacks
		// must not close the replacement's pair or duplicate the old Exit.
		let c = world.CreateBody(Desc(.Kinematic,false,0,3),shape);
		let d = world.CreateBody(Desc(.Static,true,0,4),shape);
		Check(c != a && c != b && d != a && d != b,"replacement IDs have fresh generations");
		Step(world); Check(state.Capture(2) == .None,"replacement captures after deferred removals");
		Kinds(state,"0","old removal cannot duplicate Exit or close replacement");
		Check(state.RecordCount == 1 && state.RecordAt(0).hasEndpoint && state.RecordAt(0).contact.objectA == (c < d ? 3 : 4) &&
			state.RecordAt(0).contact.objectB == (c < d ? 4 : 3),"replacement owns its endpoint and object identities");
		Step(world); Check(state.Capture(3) == .None,"replacement second capture"); Kinds(state,"2","replacement stays normally");
		world.Clear(); state.Clear(); Step(world);
		Check(state.Capture(1) == .None && state.RecordCount == 0,"Clear abandons lifecycle provenance and permits reuse");
		Check(sFailed == failures,"destroyed-transient variant passes");
	}

	static void Continuous()
	{
		let provider = PhysicsBackends.Find("Jolt",.Three);
		if (provider == null) return;
		let world = provider.CreateWorld(Settings(false));
		defer delete world;
		let state = scope PhysicsRigidContacts(world);
		world.EnableRigidPairEvents(true);
		let shape = ShapeDesc() { kind = .Sphere, radius = 0.5f };
		var desc = Desc(.Dynamic,false,-4,1); desc.continuousCollision = true; desc.restitution = 1;
		let a = world.CreateBody(desc,shape);
		desc = Desc(.Static,false,0,2); desc.restitution = 1; world.CreateBody(desc,shape);
		world.SetLinearVelocity(a,.(600,0,0));
		bool entered = false, exited = false;
		for (uint64 tick = 1; tick <= 8; tick++)
		{
			Step(world); Check(state.Capture(tick) == .None,"capture CCD solve");
			for (int i < state.RecordCount)
			{
				let record = state.RecordAt(i);
				if (record.contact.kind == 0) { Check(!entered,"CCD enters once"); entered = true; }
				else if (record.contact.kind == 1) { Check(entered && !exited && !record.hasEndpoint,"CCD Exit follows Enter with absent endpoint geometry"); exited = true; }
			}
		}
		world.GetBodyPose(a,var position,var rotation);
		Check(entered && exited && state.PairCount == 0 && position.x < -1,"real high-speed bounce retains complete contact lifecycle");
	}

	public static int Run()
	{
		sFailed = 0; Snapshots(); Native(true); Native(false); Failures(); NativeMembership(); Continuous();
		let failures = sFailed;
		DestroyedTransient(false,false); DestroyedTransient(false,true);
		DestroyedTransient(true,false); DestroyedTransient(true,true);
		Console.WriteLine(scope $"D3b destroyed-transient RESULT {(sFailed == failures ? "PASS" : "FAIL")}");
		Console.WriteLine(scope $"D3b rigid-reconciliation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (geometric; coordinator not installed)");
		return sFailed == 0 ? 0 : 1;
	}
}
