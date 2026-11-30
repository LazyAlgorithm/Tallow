using System;
using System.Collections;

namespace Tallow;

/// Split 3D facade gate. No mixed-owner coordinator or post-solve refresh claim.
static class PhysicsStepTest
{
	static int sFailed;
	const float Dt = 1.0f / 60;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b step phases: {what}"); }
	}
	static bool Near(Vector3 a, Vector3 b) => (a-b).Length < 1.0e-5f;
	static bool SameRotation(Quaternion a, Quaternion b) =>
		Near(a * Vector3.Right,b * Vector3.Right) && Near(a * Vector3.Up,b * Vector3.Up);
	static ShapeDesc Box => .() { kind = .Box, halfExtents = .(0.5f,0.5f,0.5f) };

	static void Phases(PhysicsBackend provider)
	{
		let scene = scope Scene();
		let world = scope PhysicsWorld(provider);
		world.FollowsWorldStates = false;
		let transform = scene.CreateGameObject("split dynamic").Transform;
		transform.Position = .(0,5,7);
		transform.LocalScale = .(2,3,4);
		RigidbodyData desc = .(); desc.linearDamping = 0; desc.angularDamping = 0;
		let body = world.CreateBody(transform,Box,&desc);
		Check(body != uint32.MaxValue, "create facade body");
		if (body == uint32.MaxValue) return;
		BodyState absent = default;
		Check(!world.[Friend]SolvePreparedStep() && !world.[Friend]CompleteStep(true) &&
			!world.[Friend]TryReadStepState(body,out absent), "reject solve/read/complete without preparation");
		Check(!world.[Friend]PrepareStep(0) && !world.[Friend]PrepareStep(-Dt) &&
			!world.[Friend]PrepareStep(float.NaN) && !world.[Friend]PrepareStep(float.PositiveInfinity), "reject invalid intervals");
		world.SetLinearVelocity(body,.(2,0,0));
		let input = transform.Position;
		let version = transform.Version;
		Check(world.[Friend]PrepareStep(Dt), "prepare tick");
		Check(!world.[Friend]PrepareStep(Dt*2) && !world.[Friend]CompleteStep(true) &&
			!world.[Friend]TryReadStepState(body,out absent), "reject repeated preparation and premature read/publication");
		Check(transform.Version == version && Near(world.GetState(body).position,input), "prepare does not integrate or publish");
		Check(world.[Friend]SolvePreparedStep(), "solve prepared tick");
		Check(!world.[Friend]SolvePreparedStep(), "reject a second integration");
		BodyState solved = default;
		Check(world.[Friend]TryReadStepState(body,out solved) && solved.position.y < input.y &&
			Math.Abs(solved.position.x - Dt*2) < 1.0e-5f && Math.Abs(solved.linearVelocity.y + 9.81f*Dt) < 1.0e-5f,
			"one interval of velocity and gravity");
		Check(transform.Version == version && Near(transform.Position,input), "solve leaves Transform untouched");
		Check(!world.[Friend]TryReadStepState(uint32.MaxValue,out absent), "untracked handle rejected");
		// A read must not call GetState/Flush and overwrite the solver candidate
		// with an external edit. Next prepare still observes the unacknowledged edit.
		transform.Position = .(10,20,30);
		let editedVersion = transform.Version;
		BodyState repeated = default;
		for (int read < 10)
			Check(world.[Friend]TryReadStepState(body,out repeated) && Near(repeated.position,solved.position) &&
				Near(repeated.linearVelocity,solved.linearVelocity), "repeat readback does not flush or integrate");
		Check(transform.Version == editedVersion && world.[Friend]CompleteStep(false) &&
			transform.Version == editedVersion && Near(transform.Position,.(10,20,30)), "finish without any Transform writer");
		Check(!world.[Friend]TryReadStepState(body,out absent) && !world.[Friend]CompleteStep(true), "completed tick cannot publish later");
		Check(world.[Friend]PrepareStep(Dt) && world.Teleports == 1, "next prepare captures retained edit once");
		Check(Near(world.GetLinearVelocity(body),solved.linearVelocity), "prepare teleport retains velocity");
		Check(world.[Friend]SolvePreparedStep() && world.[Friend]TryReadStepState(body,out repeated), "solve after teleport");
		Check(repeated.position.x > 10 && repeated.position.y < 20 && repeated.position.z == 30, "integration starts at teleport destination");
		let beforePublish = transform.Version;
		Check(world.[Friend]CompleteStep(true) && transform.Version == beforePublish+2 && Near(transform.Position,repeated.position),
			"legacy publication calls the two-channel Transform setter once");
		Check(transform.LocalScale == Vector3(2,3,4), "legacy publication preserves authored scale");
		let snapshot = world.SaveExact(null);
		Check(!world.Supports(.SaveRestoreExact) || snapshot != null, "advertised exact snapshot available for restore gate");
		if (snapshot != null)
		{
			Check(world.[Friend]PrepareStep(Dt) && !world.RestoreExact(snapshot), "restore cannot replace prepared tick");
			Check(world.[Friend]SolvePreparedStep() && !world.RestoreExact(snapshot), "restore cannot replace solved tick");
			Check(world.[Friend]CompleteStep(false) && world.RestoreExact(snapshot), "restore still works between ticks");
			world.FreeExact(snapshot);
		}
		// Clear must release both prepared and solved stages, including teardown
		// of their body handles, without publishing stale candidates.
		for (int phase < 2)
		{
			Check(world.[Friend]PrepareStep(Dt), "prepare before Clear");
			if (phase == 1) Check(world.[Friend]SolvePreparedStep(), "solve before Clear");
			world.Clear();
			Check(!world.[Friend]SolvePreparedStep() && !world.[Friend]CompleteStep(true) &&
				!world.[Friend]TryReadStepState(body,out absent) && !world.[Friend]PrepareStep(Dt), "Clear forgets phase and stale bodies");
			if (phase == 0) Check(world.CreateBody(transform,Box,&desc) != uint32.MaxValue, "reuse cleared world");
		}
	}

	static void Equivalence(PhysicsBackend provider, bool kinematic)
	{
		let scene = scope Scene();
		let legacy = scope PhysicsWorld(provider);
		let split = scope PhysicsWorld(provider);
		legacy.FollowsWorldStates = false; split.FollowsWorldStates = false;
		let parent = scene.CreateGameObject("step parent").Transform;
		parent.SetPositionAndRotation(.(2,3,4),Quaternion.Euler(10,20,30)); parent.LocalScale = .(2,2,2);
		let a = scene.CreateGameObject("legacy step").Transform;
		let b = scene.CreateGameObject("split step").Transform;
		a.SetParent(parent,false); b.SetParent(parent,false);
		a.LocalPosition = .(0,3,1); b.LocalPosition = a.LocalPosition;
		RigidbodyData desc = .(); desc.isKinematic = kinematic;
		let idA = legacy.CreateBody(a,Box,&desc), idB = split.CreateBody(b,Box,&desc);
		Check(idA != uint32.MaxValue && idB != uint32.MaxValue, "equivalence bodies");
		if (idA == uint32.MaxValue || idB == uint32.MaxValue) return;
		if (!kinematic)
		{
			legacy.SetLinearVelocity(idA,.(1,2,3)); split.SetLinearVelocity(idB,.(1,2,3));
			legacy.SetAngularVelocity(idA,.(0.2f,0.3f,0.4f)); split.SetAngularVelocity(idB,.(0.2f,0.3f,0.4f));
		}
		for (int tick < 120)
		{
			if (kinematic || tick == 20)
			{
				a.SetPositionAndRotation(.(tick*0.1f,5,7),Quaternion.Euler(10,20,tick));
				b.SetPositionAndRotation(a.Position,a.Rotation);
			}
			if (tick == 40) parent.Position = .(5,6,7);
			if (tick == 60) { a.SetParent(null,true); b.SetParent(null,true); }
			if (tick == 80) { a.SetParent(parent,false); b.SetParent(parent,false); }
			let version = b.Version;
			legacy.Step(Dt);
			Check(split.[Friend]PrepareStep(Dt) && split.[Friend]SolvePreparedStep(), "split tick progression");
			BodyState candidate = default;
			Check(split.[Friend]TryReadStepState(idB,out candidate) && b.Version == version, "read solver pose before publication");
			Check(Near(candidate.position,a.Position) && SameRotation(candidate.rotation,a.Rotation), "legacy/split world pose match before commit");
			Check(split.[Friend]CompleteStep(true), "publish matching candidate");

			// Parent inverse roundoff is amplified by 1/dt in derived kinematic
			// velocities; dynamic velocities retain the stricter solver tolerance.
			Check(Near(a.Position,b.Position) && SameRotation(a.Rotation,b.Rotation) && Near(a.LocalScale,b.LocalScale) &&
				(legacy.GetLinearVelocity(idA)-split.GetLinearVelocity(idB)).Length < (kinematic ? 1.0e-3f : 1.0e-5f) &&
				(legacy.GetAngularVelocity(idA)-split.GetAngularVelocity(idB)).Length < (kinematic ? 1.0e-3f : 1.0e-5f) && legacy.Teleports == split.Teleports,
				"120-tick dynamic/kinematic pose, velocity, hierarchy and teleport equivalence");
		}
	}

	// Keep contact equivalence independent of hierarchy inverse roundoff:
	// tiny initial orientation differences grow after many box/floor impacts.
	static void Contacts(PhysicsBackend provider)
	{
		let scene = scope Scene();
		let legacy = scope PhysicsWorld(provider), split = scope PhysicsWorld(provider);
		legacy.FollowsWorldStates = false; split.FollowsWorldStates = false;
		let a = scene.CreateGameObject("contact legacy").Transform;
		let b = scene.CreateGameObject("contact split").Transform;
		a.Position = .(0,3,0); b.Position = a.Position;
		RigidbodyData desc = .(); desc.freezeRotation = true;
		let idA = legacy.CreateBody(a,Box,&desc), idB = split.CreateBody(b,Box,&desc);
		let floor = scene.CreateGameObject("contact floor").Transform;
		floor.Position = .(0,-0.5f,0);
		ShapeDesc ground = .() { kind = .Box, halfExtents = .(5,0.5f,5) };
		Check(idA != uint32.MaxValue && idB != uint32.MaxValue &&
			legacy.CreateBody(floor,ground,null) != uint32.MaxValue && split.CreateBody(floor,ground,null) != uint32.MaxValue,
			"contact worlds and static collision partners");
		let contactsA = scope List<PhysicsContactEvent>(), contactsB = scope List<PhysicsContactEvent>();
		int contactTicks = 0;
		for (int tick < 240)
		{
			legacy.Step(Dt);
			Check(split.[Friend]PrepareStep(Dt) && split.[Friend]SolvePreparedStep() && split.[Friend]CompleteStep(true),
				"split contact tick progression");
			Check(Near(a.Position,b.Position) && Near(legacy.GetLinearVelocity(idA),split.GetLinearVelocity(idB)),
				"falling and resting bodies match through contacts and sleep");
			legacy.[Friend]mBackend.CollectContacts(contactsA);
			split.[Friend]mBackend.CollectContacts(contactsB);
			Check(contactsA.Count == contactsB.Count, "split preserves contact event count");
			if (contactsA.Count > 0) contactTicks++;
			for (int i < Math.Min(contactsA.Count,contactsB.Count))
				Check(contactsA[i].kind == contactsB[i].kind && contactsA[i].sensor == contactsB[i].sensor &&
					Near(contactsA[i].point,contactsB[i].point) && Near(contactsA[i].normal,contactsB[i].normal),
					"split preserves solver contact transitions and geometry");
		}
		// Provider-neutral rest: both worlds stop on the floor top; the exact centre differs by each provider's
		// contact skin (Jolt settles at about 0.48, Rapier at about 0.50).
		Check(contactTicks > 0 && Near(a.Position,b.Position) &&
			a.Position.y > 0.45f && a.Position.y < 0.55f, "dynamic comparison reached floor rest");
		Check(legacy.IsSleeping(idA) && split.IsSleeping(idB), "contact comparison reached matching sleep states");
	}

	// Exact snapshots survive the backend byte form (ExactToBytes/ExactFromBytes), and on a backend that records
	// contacts (Jolt) stepping from the roundtripped snapshot repeats the tick.
	static void BytesRoundtrip(PhysicsBackend provider, bool exactContinues)
	{
		let scene = scope Scene();
		let world = scope PhysicsWorld(provider);
		world.FollowsWorldStates = false;
		let transform = scene.CreateGameObject("snapshot body").Transform;
		transform.Position = .(0, 5, 0);
		RigidbodyData desc = .(); desc.linearDamping = 0; desc.angularDamping = 0;
		let body = world.CreateBody(transform, Box, &desc);
		Check(body != uint32.MaxValue, "snapshot roundtrip body");
		if (body == uint32.MaxValue) return;
		let floor = scene.CreateGameObject("snapshot floor").Transform;
		floor.Position = .(0, -0.5f, 0);
		ShapeDesc ground = .() { kind = .Box, halfExtents = .(5, 0.5f, 5) };
		Check(world.CreateBody(floor, ground, null) != uint32.MaxValue, "snapshot roundtrip floor");
		world.SetLinearVelocity(body, .(2, 0, 0));
		world.SetAngularVelocity(body, .(0.1f, 0.2f, 0.3f));
		for (int tick < 30)
			world.Step(Dt);

		let state = world.SaveExact(null);
		Check(state != null, "exact snapshot for the byte roundtrip");
		if (state == null) return;
		defer world.FreeExact(state);
		let size = world.ExactSize(state);
		Check(size > 0, "exact snapshot has a byte size");
		if (size <= 0) return;
		let bytes = scope uint8[size];
		Check(world.ExactToBytes(state, bytes) == size, "ExactToBytes reports the whole snapshot");
		let restored = world.ExactFromBytes(bytes);
		Check(restored != null, "ExactFromBytes reads the backend form");
		if (restored == null) return;
		defer world.FreeExact(restored);
		Check(world.ExactSize(restored) == size, "roundtripped snapshot keeps its size");

		// The tick after the original snapshot, then the same tick after putting the roundtripped copy back.
		world.Step(Dt);
		let straight = world.GetState(body);
		Check(world.RestoreExact(restored), "restore the roundtripped snapshot");
		world.Step(Dt);
		let replayed = world.GetState(body);
		if (exactContinues)
			Check(Near(straight.position, replayed.position) && Near(straight.linearVelocity, replayed.linearVelocity) &&
				SameRotation(straight.rotation, replayed.rotation), "roundtripped snapshot steps identically");
	}

	public static int Run()
	{
		sFailed = 0;
		let provider = PhysicsBackends.Find("Jolt",.Three);
		Check(provider != null, "Jolt available");
		if (provider != null) { Phases(provider); Equivalence(provider,false); Equivalence(provider,true); Contacts(provider); BytesRoundtrip(provider,true); }
		let rapier = PhysicsBackends.Find("Rapier",.Three);
		if (rapier != null) { Phases(rapier); Equivalence(rapier,false); Equivalence(rapier,true); Contacts(rapier); BytesRoundtrip(rapier,false); }
		else Console.WriteLine("D3b Rapier3D split facade runtime SKIP (archive not linked).");
		Console.WriteLine(scope $"D3b step-phases RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (coordinator not installed)");
		return sFailed == 0 ? 0 : 1;
	}
}
