using System;

namespace Tallow;

/// Facade bookkeeping and coordinator handoff seam. Scene coordination is not installed.
static class PhysicsStepMotionTest
{
	static int sFailed;
	const float Dt = 1.0f/60;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b facade motion: {what}"); }
	}
	static ShapeDesc Box => .() { kind = .Box, halfExtents = .(0.5f,0.5f,0.5f) };
	static bool Near(Vector3 a, Vector3 b) => (a-b).Length < 1.0e-4f;
	static void Tracking(PhysicsWorld world)
	{
		int count = 0;
		for (let entry in world.[Friend]mEntries)
		{
			if (entry.dynamic || entry.kinematic)
			{
				count++;
				Check(entry.movingIndex >= 0 && world.[Friend]mMoving[entry.movingIndex] == entry,
					"moving entry retains its actual slot");
			}
			else Check(entry.movingIndex == -1,"static entry has no moving slot");
		}
		Check(count == world.[Friend]mMoving.Count,"moving list has no duplicates or stale static entries");
	}

	static void Transitions(PhysicsBackend provider)
	{
		let scene = scope Scene(), world = scope PhysicsWorld(provider);
		world.FollowsWorldStates = false; world.Gravity = .Zero;
		RigidbodyData data = .(); data.useGravity = false; data.mass = 2;
		data.linearDamping = 0; data.angularDamping = 0;
		uint32[3] bodies = default;
		for (int i < 3)
		{
			let transform = scene.CreateGameObject(scope $"facade body {i}").Transform;
			transform.Position = .(i*4,5,7);
			transform.GameObject.Layer = (int32)i+1;
			data.debris = i == 2;
			bodies[i] = world.CreateBody(transform,Box,&data);
			Check(bodies[i] != uint32.MaxValue,"create tracked body");
		}
		for (int cycle < 4) for (int index < 3) for (int type < 3)
		{
			let id = bodies[index], motion = (PhysicsMotion)((type+index+cycle)%3);
			let transform = world.[Friend]mByBody[id].transform;
			let version = transform.Version, position = transform.Position;
			let generation = world.BodyGeneration;
			PhysicsMotion previous = .Static;
			Check(world.[Friend]mBackend.GetBodyMotion(id,out previous),"read effective provider type");
			Check(world.[Friend]SetStepMotion(id,motion) == .None && transform.Version == version &&
				Near(transform.Position,position),"transition never publishes a Transform");
			Check(world.BodyGeneration == generation+(previous == motion ? 0u : 1u),"history generation advances only for real transitions");
			Tracking(world);
			let entry = world.[Friend]mByBody[id];
			Check(entry.dynamic == (motion == .Dynamic) && entry.kinematic == (motion == .Kinematic),"facade flags follow effective type");
			let code = world.[Friend]mBackend.GetObjectCode(id);
			Check((int)PhysicsLayerTable.Layer(code) == index+1 && world.IsDebris(id) == (index == 2) &&
				PhysicsLayerTable.MotionClass(code) == (motion == .Static ? PhysicsLayerTable.StaticClass :
				index == 2 ? PhysicsLayerTable.DebrisClass : PhysicsLayerTable.MovingClass),"layer and debris policy survive facade changes");
			if (motion == .Dynamic)
			{
				world.Sleep(id);
				Check(world.IsSleeping(id) && world.[Friend]SetStepMotion(id,motion) == .None && world.IsSleeping(id),
					"same-type facade sync preserves sleep");
				world.SetLinearVelocity(id,.Zero); world.AddImpulse(id,.(4,0,0));
				Check(Math.Abs(world.GetLinearVelocity(id).x-2) < 0.001f,"mass survives facade transitions");
			}
			else if (motion == .Kinematic) transform.Position += .(0,0.25f,0);
			let before = transform.Version, target = transform.Position;
			world.Step(Dt);
			Check(transform.Version == before+(motion == .Static ? 0u : 2u),"only effective moving bodies publish");
			if (motion == .Kinematic) Check(Near(transform.Position,target),"facade prepares a real kinematic target");
			if (motion == .Static) Check(Near(transform.Position,position),"static holds its pose");
			Check(world.[Friend]SetStepMotion(id,motion) == .None &&
				world.BodyGeneration == generation+(previous == motion ? 0u : 1u),"same-type synchronization retains history generation");
		}
		Check(!data.isKinematic && data.mass == 2,"effective transitions retain saved configuration");
		for (let id in bodies) { world.DestroyBody(id); Tracking(world); }
		Check(world.[Friend]SetStepMotion(bodies[0],.Dynamic) == .UnknownBody,"destroyed facade body rejected");
	}

	static void Handoff(PhysicsBackend provider)
	{
		let scene = scope Scene(), world = scope PhysicsWorld(provider);
		world.FollowsWorldStates = false; world.Gravity = .Zero;
		let parent = scene.CreateGameObject("commit parent").Transform;
		let transform = scene.CreateGameObject("commit handoff").Transform;
		transform.SetParent(parent,false);
		transform.Position = .(0,5,7); transform.LocalScale = .(2,3,4);
		RigidbodyData data = .(); data.linearDamping = 0; data.angularDamping = 0;
		let id = world.CreateBody(transform,Box,&data);
		Check(!world.[Friend]AcknowledgeStepTransform(id,transform.Version),"acknowledgement requires a solved step");
		world.SetLinearVelocity(id,.(2,0,0));
		Check(world.[Friend]PrepareStep(Dt),"handoff prepare");
		let generation = world.BodyGeneration;
		Check(world.[Friend]SetStepMotion(id,.Kinematic) == .StepInProgress && world.BodyGeneration == generation &&
			!world.[Friend]AcknowledgeStepTransform(id,transform.Version),"prepared step rejects transition and acknowledgement");
		Check(world.[Friend]SolvePreparedStep(),"handoff solve");
		Check(world.[Friend]SetStepMotion(id,.Static) == .StepInProgress && world.BodyGeneration == generation,
			"solved step rejects motion changes");
		BodyState candidate = default;
		Check(world.[Friend]TryReadStepState(id,out candidate),"handoff candidate");
		Check(PhysicsPoseMath.CommitTransform(transform,.() { position = candidate.position, rotation = candidate.rotation }) == .None,
			"single coordinator-style commit");
		let published = transform.Version;
		Check(!world.[Friend]AcknowledgeStepTransform(uint32.MaxValue,published) &&
			world.[Friend]AcknowledgeStepTransform(id,published) && world.[Friend]CompleteStep(false),"acknowledge then release without second writer");
		Check(transform.Version == published && transform.LocalScale == Vector3(2,3,4),"completion does not republish or change scale");
		Check(world.[Friend]PrepareStep(Dt) && world.Teleports == 0,"acknowledged commit is not a gameplay teleport");
		Check(world.[Friend]SolvePreparedStep() && world.[Friend]TryReadStepState(id,out candidate),"next solved candidate");
		transform.SetPositionAndRotation(candidate.position,candidate.rotation);
		let committed = transform.Version;
		transform.Position = .(10,20,30);
		Check(!world.[Friend]AcknowledgeStepTransform(id,committed) && world.[Friend]CompleteStep(false),"late edit refuses stale acknowledgement");
		Check(world.[Friend]PrepareStep(Dt) && world.Teleports == 1 && Near(world.GetLinearVelocity(id),.(2,0,0)),
			"unacknowledged late teleport wins next prepare and retains velocity");
		Check(world.[Friend]SolvePreparedStep() && world.[Friend]TryReadStepState(id,out candidate) &&
			candidate.position.x > 10 && candidate.position.y == 20 && candidate.position.z == 30 &&
			world.[Friend]CompleteStep(false),"solve starts at retained teleport");
		Check(!world.[Friend]AcknowledgeStepTransform(id,transform.Version),"completed step cannot acknowledge later edits");
		Check(world.[Friend]PrepareStep(Dt) && world.[Friend]SolvePreparedStep() &&
			world.[Friend]TryReadStepState(id,out candidate),"parent edit fixture solve");
		transform.SetPositionAndRotation(candidate.position,candidate.rotation);
		let beforeParent = transform.Version;
		parent.Position = .(3,0,0);
		let parentEditedPose = transform.Position;
		Check(!world.[Friend]AcknowledgeStepTransform(id,beforeParent) && world.[Friend]CompleteStep(false),
			"moving ancestor refuses stale acknowledgement");
		Check(world.[Friend]PrepareStep(Dt) && world.Teleports == 2 && world.[Friend]SolvePreparedStep() &&
			world.[Friend]TryReadStepState(id,out candidate) &&
			Near(candidate.position,parentEditedPose+Vector3(2*Dt,0,0)) && world.[Friend]CompleteStep(false),
			"next prepare consumes parent delta once and retains velocity/off-plane position");
		world.Clear();
		Check(world.[Friend]SetStepMotion(id,.Kinematic) == .UnknownBody &&
			!world.[Friend]AcknowledgeStepTransform(id,transform.Version),"Clear forgets handoff membership");
	}

	static void Refusals(PhysicsBackend provider)
	{
		let scene = scope Scene(), world = scope PhysicsWorld(provider);
		world.FollowsWorldStates = false; world.Gravity = .Zero;
		let transform = scene.CreateGameObject("externally moved").Transform;
		let character = world.CreateCharacter(transform,.() { kind = .Capsule, radius = 0.4f, halfHeight = 0.5f },.Identity,45,80,10,0.1f,false);
		Check(character != null,"create real character inner body");
		if (character != null)
		{
			let inner = world.[Friend]mBackend.CharacterInnerBody(character);
			Check(world.[Friend]SetStepMotion(inner,.Dynamic) == .ExternalBody,"character movement authority refused");
		}
		RigidbodyData data = .();
		let body = world.CreateBody(scene.CreateGameObject("inactive body").Transform,Box,&data);
		let mesh = scope Mesh();
		mesh.Vertices.Add(.(.(-1,0,-1),.Up,0,.Zero));
		mesh.Vertices.Add(.(.(1,0,-1),.Up,0,.Zero));
		mesh.Vertices.Add(.(.(0,0,1),.Up,0,.Zero));
		mesh.Indices.Add(0); mesh.Indices.Add(1); mesh.Indices.Add(2);
		let staticMesh = world.CreateBody(scene.CreateGameObject("static-only shape").Transform,
			.() { kind = .Mesh, mesh = mesh, meshScale = .One },null);
		Check(staticMesh != uint32.MaxValue,"create real static-only triangle mesh");
		let meshGeneration = world.BodyGeneration, movingCount = world.[Friend]mMoving.Count;
		Check(world.[Friend]SetStepMotion(staticMesh,.Dynamic) == .Unsupported &&
			world.[Friend]SetStepMotion(staticMesh,.Kinematic) == .Unsupported && world.BodyGeneration == meshGeneration &&
			world.[Friend]mMoving.Count == movingCount,"unsupported shape leaves facade tracking/history untouched");
		// Use the actual world membership transition while keeping this fixture's
		// project-level separate-world setting independent of the user's project.
		world.FollowsWorldStates = true;
		world.[Friend]mByBody[body].transform.GameObject.WorldStates = 0;
		world.ApplyWorldState(scene);
		Check(!world.IsInWorld(body) && world.[Friend]SetStepMotion(body,.Kinematic) == .OutOfWorld,
			"inactive world body cannot acquire follower authority");
		Check(world.[Friend]PrepareStep(Dt) && world.[Friend]SolvePreparedStep(),"refusal acknowledgement fixture solve");
		Check(!world.[Friend]AcknowledgeStepTransform(body,world.[Friend]mByBody[body].transform.Version),
			"inactive body cannot acknowledge a commit");
		if (character != null)
			Check(!world.[Friend]AcknowledgeStepTransform(world.[Friend]mBackend.CharacterInnerBody(character),transform.Version),
				"external body cannot acknowledge a commit");
		Check(world.[Friend]CompleteStep(false),"release refusal fixture step");
		world.[Friend]mByBody[body].transform.GameObject.WorldStates = uint32.MaxValue;
		world.ApplyWorldState(scene);
		Check(world.IsInWorld(body) && world.[Friend]SetStepMotion(body,.Kinematic) == .None,"membership recovery allows transition");
		let generation = world.BodyGeneration;
		Check(world.[Friend]SetStepMotion(body,(PhysicsMotion)99) == .InvalidMotion &&
			world.[Friend]SetStepMotion(uint32.MaxValue,.Dynamic) == .UnknownBody && world.BodyGeneration == generation,
			"invalid motion and unknown ID preserve tracking/history");
		Tracking(world);
	}

	public static int Run()
	{
		sFailed = 0;
		let provider = PhysicsBackends.Find("Jolt",.Three);
		Check(provider != null,"Jolt available");
		if (provider != null) { Transitions(provider); Handoff(provider); Refusals(provider); }
		let rapier = PhysicsBackends.Find("Rapier",.Three);
		if (rapier != null) { Transitions(rapier); Handoff(rapier); }
		else Console.WriteLine("D3b Rapier3D facade motion SKIP (archive not linked).");
		Console.WriteLine(scope $"D3b facade-motion RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (coordinator not installed)");
		return sFailed;
	}
}
