using System;

namespace Tallow;

/// D3b4 shared-pose coordinator gate. Real Scene tick, both physics worlds and
/// authored components attached to one GameObject.
static class PhysicsPoseCoordinatorTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b pose-coordinator: {what}"); }
	}

	static bool Near(float a, float b, float tolerance = 1.0e-4f) => Math.Abs(a - b) <= tolerance;
	static bool Near(Vector3 a, Vector3 b, float tolerance = 1.0e-4f) =>
		Near(a.x,b.x,tolerance) && Near(a.y,b.y,tolerance) && Near(a.z,b.z,tolerance);

	static GameObject MixedActor(Scene scene, Vector3 position, PhysicsPosePolicy policy)
	{
		let obj = scene.CreateGameObject("shared pose actor");
		obj.Transform.Position = position;
		let planar = obj.AddComponent<Rigidbody2D>(); planar.bodyType = .Dynamic;
		obj.AddComponent<Collider2D>();
		let spatial = obj.AddComponent<Rigidbody>(); spatial.useGravity = false;
		obj.AddComponent<BoxCollider>();
		obj.Transform.physicsPoseOwner = policy;
		return obj;
	}

	static uint32 PlanarId(Scene scene, GameObject obj)
	{
		let data = scene.World.Get<PhysicsOwnedBody2D>(obj.Entity);
		return data != null ? data.reference.body : 0;
	}

	// A planar owner keeps the captured off-plane pose, writes once per tick and
	// makes the coexisting 3D body a kinematic follower of the same pose.
	static void PlanarOwnership()
	{
		let before = sFailed;
		let scene = scope Scene();
		let obj = MixedActor(scene, .(2,3,7), .Physics2D);
		obj.Transform.LocalScale = .(1.5f,1.5f,2);
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"planar ownership provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.FixedUpdate();
		let body2 = PlanarId(scene, obj);
		let body3 = obj.GetComponent<Rigidbody>().BodyId;
		PhysicsPose2D planar = default;
		Check(scene.Physics2D.GetPose(body2, out planar) && Near(planar.angle, 0) &&
			Near(planar.position.x, 2) && Near(planar.position.y, 3), "planar solve uses the XY/angle channels");
		Check(scene.PoseCoordinator.Count == 1 && body2 != 0 && body3 != uint32.MaxValue,
			"both bodies are coordinated on one object");
		// Off-plane Z and scale stay author-owned while the planar solver moves XY.
		scene.Physics2D.Push(body2, 3, .(2,0));
		for (int i < 20) scene.FixedUpdate();
		Check(scene.Physics2D.GetPose(body2, out planar) && planar.angle > 0.05f, "planar twist persists");
		let position = obj.Transform.Position;
		let rotation = obj.Transform.Rotation;
		Check(Near(position.z, 7) && Near(obj.Transform.LocalScale, .(1.5f,1.5f,2)) &&
			Near(rotation.z, Math.Sin(planar.angle*0.5f), 5.0e-3f),
			"planar commit preserves world Z, scale and the solved twist");
		// One commit per tick: both channels of one setter pass, never two worlds.
		for (int i < 20)
		{
			let version = obj.Transform.Version;
			scene.FixedUpdate();
			let delta = obj.Transform.Version - version;
			Check(delta == 0 || delta == 2, scope $"single pose writer per tick (delta {delta})");
		}
		// The 3D body follows the planar owner instead of integrating itself.
		let state = scene.Physics.GetState(body3);
		Check(Near(state.position, obj.Transform.Position) &&
			Math.Abs(Quaternion.Dot(state.rotation, obj.Transform.Rotation)) > 1.0f-1.0e-4f,
			"3D follower tracks the committed planar pose");
		Check((scene.Physics2D.BodyStatus(body2) & 4) != 0, "planar owner stays dynamic");
		// A planar-only authored object also commits its solver pose through the
		// shared Transform under Auto.
		let planarOnly = scene.CreateGameObject("planar only actor");
		planarOnly.Transform.Position = .(50,5,0.5f);
		let planarBody = planarOnly.AddComponent<Rigidbody2D>(); planarBody.bodyType = .Dynamic;
		planarOnly.AddComponent<Collider2D>();
		scene.Physics2D.SetGravity(.(0,-9.81f));
		for (int i < 90) scene.FixedUpdate();
		let planarOnlyId = PlanarId(scene, planarOnly);
		Check(planarOnlyId != 0 && scene.Physics2D.GetPose(planarOnlyId, out planar) &&
			planar.position.y < 4.5f && Near(planarOnly.Transform.Position.y, planar.position.y, 5.0e-3f) &&
			Near(planarOnly.Transform.Position.z, 0.5f),
			"Auto planar ownership writes the shared Transform");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator planar RESULT PASS" : "D3b pose-coordinator planar RESULT FAIL");
	}

	// A Transform edit between ticks teleports both worlds, not only one; a moved
	// parent is converted through the current parent inverse exactly once.
	static void TeleportsAndParenting()
	{
		let before = sFailed;
		let scene = scope Scene();
		let obj = MixedActor(scene, .(2,3,7), .Physics2D);
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"teleport provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.FixedUpdate();
		let body2 = PlanarId(scene, obj);
		let body3 = obj.GetComponent<Rigidbody>().BodyId;
		obj.Transform.Position = .(15,4,7);
		scene.FixedUpdate();
		PhysicsPose2D planar = default;
		Check(scene.Physics2D.GetPose(body2, out planar) && Near(planar.position.x, 15) && Near(planar.position.y, 4),
			"Transform teleport reaches the planar owner");
		Check(Near(obj.Transform.Position, .(15,4,7)) &&
			Near(scene.Physics.GetState(body3).position, .(15,4,7)),
			"one teleport moves the shared pose in both worlds");
		for (int i < 5) scene.FixedUpdate();
		Check(Near(scene.Physics.GetState(body3).position, .(15,4,7)), "a teleported 3D follower keeps no velocity");
		let parent = scene.CreateGameObject("shared parent");
		parent.Transform.Position = .(5,1,0);
		obj.Transform.SetParent(parent.Transform, true);
		scene.FixedUpdate();
		Check(Near(obj.Transform.Position, .(15,4,7)) && Near(obj.Transform.LocalPosition, .(10,3,7)),
			"preserve-world parenting keeps the shared pose");
		parent.Transform.Position = .(7,-2,0);
		scene.FixedUpdate();
		PhysicsPose2D parentPose = default;
		Check(Near(obj.Transform.Position, .(17,1,7)) && Near(obj.Transform.LocalPosition, .(10,3,7)) &&
			scene.Physics2D.GetPose(body2, out parentPose) && Near(parentPose.position.x, 17),
			"moving parent reaches the planar owner without double-applying its delta");
		let planarBody = obj.GetComponent<Rigidbody2D>();
		let planarShape = obj.GetComponent<Collider2D>();
		parent.Transform.Rotation = Quaternion.Euler(20,0,0);
		scene.FixedUpdate();
		Check(planarBody.SimulationStatus == .UnsupportedFrame && planarShape.SimulationStatus == .UnsupportedFrame,
			"a tilted parent is diagnosed on the planar handles");
		parent.Transform.Rotation = .Identity;
		parent.Transform.LocalScale = .(0,1,1);
		scene.FixedUpdate();
		Check(planarBody.SimulationStatus == .InvalidParent && planarShape.SimulationStatus == .InvalidParent,
			"a singular parent is diagnosed on the planar handles");
		parent.Transform.LocalScale = .(1,1,1);
		scene.FixedUpdate();
		Check(planarBody.SimulationStatus == .Synchronized && planarShape.SimulationStatus == .Synchronized,
			"a valid parent recovers the planar body");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator teleport RESULT PASS" : "D3b pose-coordinator teleport RESULT FAIL");
	}

	// The reverse owner: the 3D solver writes the shared pose and the planar body
	// follows kinematically. Transform ownership writes neither solver's pose.
	static void SpatialAndTransformOwnership()
	{
		let before = sFailed;
		let scene = scope Scene();
		let obj = MixedActor(scene, .(0,0,0), .Physics3D);
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"spatial owner provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.FixedUpdate();
		let body2 = PlanarId(scene, obj);
		let body3 = obj.GetComponent<Rigidbody>().BodyId;
		Check((scene.Physics2D.BodyStatus(body2) & 8) != 0, "planar body becomes a kinematic follower");
		obj.GetComponent<Rigidbody>().Velocity = .(3,0,0);
		for (int i < 30) scene.FixedUpdate();
		PhysicsPose2D planar = default;
		Check(scene.Physics2D.GetPose(body2, out planar) && planar.position.x > 0.5f &&
			Near(planar.position.x, obj.Transform.Position.x, 5.0e-3f) && Near(planar.position.y, obj.Transform.Position.y, 5.0e-3f),
			"planar follower tracks the 3D owner");
		// Transform ownership: neither solver writes, both bodies follow it.
		let still = MixedActor(scene, .(20,0,0), .Transform);
		scene.FixedUpdate();
		let still2 = PlanarId(scene, still);
		let still3 = still.GetComponent<Rigidbody>().BodyId;
		let version = still.Transform.Version;
		for (int i < 10) scene.FixedUpdate();
		Check(still.Transform.Version == version, "Transform ownership has no solver writer");
		PhysicsPose2D stillPose = default;
		Check(scene.Physics2D.GetPose(still2, out stillPose) && Near(stillPose.position.x, 20) &&
			Near(scene.Physics.GetState(still3).position, .(20,0,0)), "both bodies follow a Transform-owned pose");
		// An explicitly unavailable owner freezes writes instead of falling back.
		let frozen = scene.CreateGameObject("planar only frozen");
		frozen.Transform.Position = .(40,0,0);
		let frozenBody = frozen.AddComponent<Rigidbody2D>(); frozenBody.bodyType = .Dynamic;
		frozen.AddComponent<Collider2D>();
		frozen.Transform.physicsPoseOwner = .Physics3D;
		scene.FixedUpdate();
		let frozenVersion = frozen.Transform.Version;
		for (int i < 5) scene.FixedUpdate();
		Check(frozen.Transform.Version == frozenVersion && scene.Physics2D != null,
			"unavailable explicit owner freezes physics writes");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator owner RESULT PASS" : "D3b pose-coordinator owner RESULT FAIL");
	}

	// The shared owner setting is part of Transform persistence; Auto remains the
	// default and does not rewrite existing scene text.
	static void Persistence()
	{
		let before = sFailed;
		let scene = scope Scene();
		let plain = scene.CreateGameObject("plain pose owner");
		let explicitOwner = scene.CreateGameObject("explicit pose owner");
		explicitOwner.Transform.physicsPoseOwner = .Physics2D;
		let text = scope String();
		SceneSerializer.Save(scene, text);
		Check(text.Contains("poseowner 2") && !text.Contains("poseowner 0"),
			"explicit owner is serialized and Auto stays implicit");
		let loaded = scope Scene();
		Check(SceneSerializer.Load(loaded, text), "owner scene reloads");
		GameObject plainLoaded = null, explicitLoaded = null;
		for (let obj in loaded.Objects)
		{
			if (obj.Name == "plain pose owner") plainLoaded = obj;
			if (obj.Name == "explicit pose owner") explicitLoaded = obj;
		}
		Check(plainLoaded != null && explicitLoaded != null &&
			plainLoaded.Transform.physicsPoseOwner == .Auto &&
			explicitLoaded.Transform.physicsPoseOwner == .Physics2D, "owner setting round-trips through the scene format");
		// A malformed owner is ignored rather than corrupting the scene.
		let malformed = scope String();
		malformed.Append("scene \"owner\"\nobject 1 parent 0 active 1 name a\ntransform 0 0 0 0 0 0 1 1 1 1\nposeowner 99\n");
		let bad = scope Scene();
		Check(SceneSerializer.Load(bad, malformed) && bad.Objects.Count == 1 &&
			bad.Objects[0].Transform.physicsPoseOwner == .Auto, "invalid owner token is refused");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator persistence RESULT PASS" : "D3b pose-coordinator persistence RESULT FAIL");
	}

	// A 3D follower moved by the shared commit wakes the sleeping body it
	// supported and invalidates its cached contacts, without a second integration.
	static void FollowerContactRefresh()
	{
		let before = sFailed;
		let scene = scope Scene();
		// Planar-owned platform: its 3D box is a kinematic follower of the planar pose.
		let platform = MixedActor(scene, .Zero, .Physics2D);
		// A separate 3D dynamic sphere rests on the platform and falls asleep.
		let ball = scene.CreateGameObject("supported ball");
		ball.Transform.Position = .(0,1.2f,0);
		let ballBody = ball.AddComponent<Rigidbody>();
		ballBody.useGravity = true;
		ball.AddComponent<SphereCollider>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"follower contact provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .(0,-9.81f,0);
		for (int i < 300) scene.FixedUpdate();
		let platform2 = PlanarId(scene, platform);
		let ball3 = ball.GetComponent<Rigidbody>().BodyId;
		Check(scene.Physics.IsSleeping(ball3), "supported ball reaches real sleep");
		let rest = scene.Physics.GetState(ball3).position;
		// The planar owner starts moving only after the 3D solve, so the sleeper
		// is woken by the coordinator's follower contact refresh, not by the solve.
		Check(scene.Physics2D.SetVelocity(platform2, .() { linear = .(20,0) }), "planar owner accepts velocity");
		scene.FixedUpdate();
		Check(!scene.Physics.IsSleeping(ball3), "moving follower wakes the supported sleeper");
		Check(scene.PoseCoordinator.LastError == .None, "follower contact refresh reports no failure");
		for (int i < 30) scene.FixedUpdate();
		Check(scene.Physics.GetState(ball3).position.y < rest.y - 0.25f,
			"woken body leaves the departed support");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator follower contacts RESULT PASS" : "D3b pose-coordinator follower contacts RESULT FAIL");
	}

	// A planar follower moved after the 2D solve wakes the sleeping planar body it
	// supported, without a second integration, while an unchanged follower leaves
	// the sleeper alone.
	static void PlanarFollowerContactWake()
	{
		let before = sFailed;
		let scene = scope Scene();
		// 3D-owned platform: its planar body is a kinematic follower moved only after
		// the planar solve, exactly as the 3D-owned counterpart above.
		let platform = MixedActor(scene, .Zero, .Physics3D);
		// A planar-only dynamic body rests on the platform and falls asleep.
		let ball = scene.CreateGameObject("planar supported ball");
		ball.Transform.Position = .(0,1.2f,0);
		let ballBody = ball.AddComponent<Rigidbody2D>();
		ballBody.bodyType = .Dynamic;
		ball.AddComponent<Collider2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"planar follower contact provider"); return; }
		scene.Physics2D.SetGravity(.(0,-9.81f));
		scene.Physics.Gravity = .Zero;
		for (int i < 300) scene.FixedUpdate();
		let platform2 = PlanarId(scene, platform);
		let ball2 = PlanarId(scene, ball);
		let platform3 = platform.GetComponent<Rigidbody>().BodyId;
		Check(platform2 != 0 && ball2 != 0, "both planar bodies exist");
		Check(scene.Physics2D.SleepOperation(ball2, 2), "planar supported ball reaches real sleep");
		PhysicsPose2D rest = default;
		Check(scene.Physics2D.GetPose(ball2, out rest), "planar sleeper pose readable");
		// An unchanged follower is not repositioned, so it does not disturb the sleeper.
		scene.FixedUpdate();
		Check(scene.Physics2D.SleepOperation(ball2, 2), "unchanged planar follower leaves the sleeper asleep");
		// The 3D owner moves after the planar solve; the planar follower catches up
		// in the commit, so only the follower contact refresh can wake the sleeper.
		scene.Physics.SetLinearVelocity(platform3, .(20,0,0));
		scene.FixedUpdate();
		PhysicsPose2D follower = default;
		Check(scene.PoseCoordinator.LastError == .None, "planar follower contact refresh reports no failure");
		Check(scene.Physics2D.GetPose(platform2, out follower) && follower.position.x > 0.05f,
			"planar follower moved after the solve");
		Check(!scene.Physics2D.SleepOperation(ball2, 2), "moving planar follower wakes the supported sleeper");
		for (int i < 30) scene.FixedUpdate();
		PhysicsPose2D dropped = default;
		Check(scene.Physics2D.GetPose(ball2, out dropped) && dropped.position.y < rest.position.y - 0.25f,
			"woken planar body leaves the departed support");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator planar follower contacts RESULT PASS" : "D3b pose-coordinator planar follower contacts RESULT FAIL");
	}

	// Gameplay forces, velocities and point actions aimed at an effective
	// kinematic follower are refused with a typed non-authoritative error instead
	// of being silently overwritten by the owner's next commit. The owner itself
	// accepts the same actions.
	static void FollowerActionAuthority()
	{
		let before = sFailed;
		let scene = scope Scene();
		let obj = MixedActor(scene, .Zero, .Physics2D);
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"action authority provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.FixedUpdate();
		let body3 = obj.GetComponent<Rigidbody>();
		Check(scene.Physics.IsStepFollower(body3.BodyId), "coordinator marks the 3D follower");
		Check(body3.AddForce(.(10,0,0)) == .NotAuthoritative, "force on a follower is refused");
		Check(body3.AddTorque(.(0,10,0)) == .NotAuthoritative, "torque on a follower is refused");
		Check(body3.AddForceAtPosition(.(10,0,0), .Zero) == .NotAuthoritative, "point force on a follower is refused");
		Check(body3.AddImpulse(.(5,0,0)) == .NotAuthoritative, "impulse on a follower is refused");
		Check(body3.SetVelocity(.(5,0,0)) == .NotAuthoritative, "velocity write to a follower is refused");
		Check(body3.SetAngularVelocity(.(0,0,5)) == .NotAuthoritative, "angular velocity write to a follower is refused");
		Check(Near(scene.Physics.GetLinearVelocity(body3.BodyId), .Zero) &&
			Near(scene.Physics.GetAngularVelocity(body3.BodyId), .Zero),
			"refused follower actions are not applied");
		scene.FixedUpdate();
		Check(Near(obj.Transform.Position, .Zero, 5.0e-3f), "refused actions leave the follower pose on its owner");
		// The authoring 3D owner accepts the same actions.
		let owner = MixedActor(scene, .(20,0,0), .Physics3D);
		scene.FixedUpdate();
		let ownerBody = owner.GetComponent<Rigidbody>();
		Check(!scene.Physics.IsStepFollower(ownerBody.BodyId), "the owner is not marked as a follower");
		Check(ownerBody.SetVelocity(.(1,0,0)) == .None, "the 3D owner accepts velocity");
		Check(ownerBody.AddForce(.(10,0,0)) == .None && ownerBody.AddImpulse(.(1,0,0)) == .None,
			"the 3D owner accepts force and impulse");
		for (int i < 10) scene.FixedUpdate();
		Check(owner.Transform.Position.x > 20.05f, "owner actions move the shared pose");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator action authority RESULT PASS" : "D3b pose-coordinator action authority RESULT FAIL");
	}

	// A joint whose endpoint the shared commit drives as a follower reports an
	// unsupported constraint instead of claiming the planar solver is authoritative.
	static void FollowerJointConstraint()
	{
		let before = sFailed;
		let scene = scope Scene();
		let anchor = MixedActor(scene, .Zero, .Physics3D);
		let actor = scene.CreateGameObject("planar joint actor");
		actor.Transform.Position = .(1,0,0);
		actor.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		actor.AddComponent<Collider2D>();
		let joint = actor.AddComponent<Joint2D>(); joint.kind = .Rope; joint.distance = 1;
		joint.ConnectedTo = anchor.GetComponent<Rigidbody2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"follower joint provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.FixedUpdate();
		Check(anchor.GetComponent<Rigidbody2D>().SimulationStatus == .Synchronized &&
			scene.OwnedBodies2D.Includes(anchor.Entity, anchor.Entity), "follower body still owns its planar assignment");
		Check(joint.SimulationStatus == .UnsupportedConstraint,
			"joint to a follower reports an unsupported constraint");
		// Once the planar body is the owner, the same joint is authoritative again.
		anchor.Transform.physicsPoseOwner = .Physics2D;
		scene.FixedUpdate();
		Check(joint.SimulationStatus == .Synchronized, "joint to the planar owner is supported");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator follower joint RESULT PASS" : "D3b pose-coordinator follower joint RESULT FAIL");
	}

	// A 3D provider that cannot refresh a moved follower's contacts (Rapier3D)
	// refuses a mixed owner whose 3D body would follow instead of coordinating a
	// shared pose over stale contacts. A 3D-owned mixed object needs only the
	// planar follower refresh (Rapier2D) and stays fully coordinated.
	static void RapierMixedOwners()
	{
		let before = sFailed;
		if (PhysicsBackends.Find("Rapier", .Three) == null)
		{
			Console.WriteLine("D3b pose-coordinator rapier3d SKIP (archive not linked)");
			return;
		}
		PhysicsBackends.Override3D("Rapier");
		defer PhysicsBackends.Override3D("");
		{
			// Planar-owned mixed object: the 3D body would be a follower, which
			// Rapier3D cannot refresh, so the shared pose is explicitly refused.
			let scene = scope Scene();
			let obj = MixedActor(scene, .(2,3,7), .Physics2D);
			scene.StartPlay();
			if (scene.Physics == null || scene.Physics2D == null || scene.Physics.BackendProvider.Id != "Rapier")
				Check(false, "Rapier3D mixed-owner backend selected");
			else
			{
				Check(!scene.Physics.SupportsFollowerContactRefresh,
					"Rapier3D advertises no follower contact refresh");
				scene.Physics2D.SetGravity(.Zero);
				scene.Physics.Gravity = .Zero;
				scene.FixedUpdate();
				let body2 = PlanarId(scene, obj);
				let body3 = obj.GetComponent<Rigidbody>().BodyId;
				Check(scene.PoseCoordinator.LastError == .UnsupportedProvider,
					"planar-owned mixed owner is explicitly refused");
				Check(!scene.Physics.IsStepFollower(body3), "refused mixed owner installs no 3D follower");
				Check((scene.Physics2D.BodyStatus(body2) & 8) == 0 && (scene.Physics2D.BodyStatus(body2) & 4) != 0,
					"refused mixed owner leaves the planar body authored");
				PhysicsPose2D start = default;
				Check(scene.Physics2D.GetPose(body2, out start), "refused mixed owner keeps a readable planar pose");
				let version = obj.Transform.Version;
				let position = obj.Transform.Position;
				if (scene.Physics2D.SetVelocity(body2, .() { linear = .(5,0) }))
				{
					for (int i < 10) scene.FixedUpdate();
					PhysicsPose2D moved = default;
					Check(scene.Physics2D.GetPose(body2, out moved) && moved.position.x > start.position.x + 0.1f,
						"refused planar solver still integrates internally");
					Check(obj.Transform.Version == version && Near(obj.Transform.Position, position),
						"refused mixed owner has no shared pose writer");
				}
				else Check(false, "refused mixed owner planar body accepts its own velocity");
			}
		}
		{
			// 3D-owned mixed object: the planar body is the only follower and the
			// planar provider refreshes it, so the same Rapier3D backend coordinates.
			let scene = scope Scene();
			let obj = MixedActor(scene, .(0,1,0), .Physics3D);
			scene.StartPlay();
			if (scene.Physics == null || scene.Physics2D == null || scene.Physics.BackendProvider.Id != "Rapier")
				Check(false, "Rapier3D owner backend selected");
			else
			{
				scene.Physics2D.SetGravity(.Zero);
				scene.Physics.Gravity = .Zero;
				scene.FixedUpdate();
				let body2 = PlanarId(scene, obj);
				let body3 = obj.GetComponent<Rigidbody>().BodyId;
				Check(scene.PoseCoordinator.LastError == .None,
					"3D-owned mixed owner is coordinated on Rapier3D");
				Check((scene.Physics2D.BodyStatus(body2) & 8) != 0,
					"planar body follows the Rapier3D owner");
				Check(scene.Physics.SetLinearVelocity(body3, .(2,0,0)) == .None, "Rapier3D owner accepts velocity");
				for (int i < 30) scene.FixedUpdate();
				PhysicsPose2D follower = default;
				Check(obj.Transform.Position.x > 0.5f &&
					scene.Physics2D.GetPose(body2, out follower) &&
					follower.position.x > 0.5f &&
					Near(follower.position.x, obj.Transform.Position.x, 5.0e-3f) &&
					Near(follower.position.y, obj.Transform.Position.y, 5.0e-3f),
					"Rapier3D owner drives the planar follower through the shared pose");
			}
		}
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator rapier3d RESULT PASS" : "D3b pose-coordinator rapier3d RESULT FAIL");
	}

	// An owner swap invalidates exact/rollback history even when the effective motion
	// class does not change, and a provider refusal on one body channel must not
	// consume the other channel's external edit.
	static void OwnerTransitionAndProviderFailure()
	{
		let before = sFailed;
		// (a) A kinematic 3D owner becomes a kinematic follower when the planar world
		// takes authority: same motion class, so only the explicit reset can invalidate.
		{
			let scene = scope Scene();
			let obj = scene.CreateGameObject("kinematic owner swap");
			obj.Transform.Position = .Zero;
			obj.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
			obj.AddComponent<Collider2D>();
			let spatial = obj.AddComponent<Rigidbody>();
			spatial.useGravity = false;
			spatial.isKinematic = true;
			obj.AddComponent<BoxCollider>();
			obj.Transform.physicsPoseOwner = .Physics3D;
			scene.StartPlay();
			if (scene.Physics2D == null) { Check(false,"owner transition provider"); return; }
			scene.Physics2D.SetGravity(.Zero);
			scene.Physics.Gravity = .Zero;
			scene.FixedUpdate();
			let body3 = obj.GetComponent<Rigidbody>().BodyId;
			PhysicsMotion motion = .Static;
			Check(scene.PoseCoordinator.Source(obj) == .Physics3D &&
				scene.Physics.[Friend]mBackend.GetBodyMotion(body3, out motion) && motion == .Kinematic,
				"kinematic 3D body owns the shared pose under Physics3D");
			let generation = scene.Physics.BodyGeneration;
			obj.Transform.physicsPoseOwner = .Physics2D;
			scene.FixedUpdate();
			Check(scene.PoseCoordinator.Source(obj) == .Physics2D, "planar world takes authority on the swap");
			Check(scene.Physics.[Friend]mBackend.GetBodyMotion(body3, out motion) && motion == .Kinematic,
				"the 3D body keeps its kinematic motion class across the swap");
			Check(scene.Physics.BodyGeneration > generation,
				"owner transition invalidates exact/rollback history without a motion change");
			Check((scene.Physics2D.BodyStatus(PlanarId(scene, obj)) & 4) != 0,
				"the planar body is the dynamic owner after the swap");
			// A steady ownership tick must not keep invalidating history.
			let steady = scene.Physics.BodyGeneration;
			scene.FixedUpdate();
			Check(scene.Physics.BodyGeneration == steady, "steady ownership does not invalidate history");
		}
		// (b) A static-only mesh 3D body refuses the follower transition. The refusal
		// must not skip the planar owner channel, whose external edit stays pending
		// until it is actually consumed.
		{
			let mesh = scope Mesh();
			mesh.Vertices.Add(.(.(-1,0,-1),.Up,0,.Zero));
			mesh.Vertices.Add(.(.(1,0,-1),.Up,0,.Zero));
			mesh.Vertices.Add(.(.(0,0,1),.Up,0,.Zero));
			mesh.Indices.Add(0); mesh.Indices.Add(1); mesh.Indices.Add(2);
			let scene = scope Scene();
			let obj = scene.CreateGameObject("unsupported follower");
			obj.Transform.Position = .(2,3,7);
			obj.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
			obj.AddComponent<Collider2D>();
			let spatial = obj.AddComponent<Rigidbody>();
			spatial.useGravity = false;
			obj.AddComponent<MeshCollider>().CollisionMesh = mesh;
			obj.Transform.physicsPoseOwner = .Physics2D;
			scene.StartPlay();
			if (scene.Physics2D == null) { Check(false,"provider failure provider"); return; }
			scene.Physics2D.SetGravity(.Zero);
			scene.Physics.Gravity = .Zero;
			scene.FixedUpdate();
			let body2 = PlanarId(scene, obj);
			Check(body2 != 0 && obj.GetComponent<Rigidbody>().HasBody,
				"provider-failure fixture has both bodies");
			Check(scene.PoseCoordinator.LastError == .MotionFailed,
				"an unsupported 3D follower transition is reported as a motion failure");
			obj.Transform.Position = .(9,3,7);
			scene.FixedUpdate();
			PhysicsPose2D planar = default;
			Check(scene.Physics2D.GetPose(body2, out planar) && Near(planar.position.x, 9, 5.0e-3f) &&
				Near(planar.position.y, 3, 5.0e-3f),
				"a refused 3D follower channel still teleports the planar owner");
			Check(Near(obj.Transform.Position, .(9,3,7), 5.0e-3f),
				"the shared pose keeps the external edit after the provider refusal");
		}
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator owner transition RESULT PASS" : "D3b pose-coordinator owner transition RESULT FAIL");
	}

	// How many dispatched events name this pair with a kind (0 enter, 1 exit,
	// 2 stay) and sensor flag. Reads the world's conformance seam, not callbacks.
	static int KindCount(PhysicsWorld physics, uint32 a, uint32 b, int32 kind, int32 sensor)
	{
		int count = 0;
		for (int i = 0; i < physics.DispatchedCount; i++)
		{
			let event = physics.DispatchedAt(i);
			bool pair = (event.bodyA == a && event.bodyB == b) || (event.bodyA == b && event.bodyB == a);
			if (pair && event.kind == kind && event.sensor == sensor)
				count++;
		}
		return count;
	}

	// Listener/material policy: after the final follower refresh the dispatch
	// reconciles the committed geometry with the solve's swept events, so a
	// follower that moves into or out of a contact reports it on the tick of the
	// move at the committed pose, a persistent pair stays instead of re-entering,
	// and trigger selection is unchanged. Materials take no part in refreshed
	// geometry: the pair takes its response in the next integrate phase, by
	// design (one-tick follower influence).
	static void FollowerListeners()
	{
		let before = sFailed;
		let scene = scope Scene();
		// Planar-owned platform: its 3D box is a kinematic follower moved only
		// after the 3D solve, so only the refreshed geometry can see the contact.
		let platform = MixedActor(scene, .Zero, .Physics2D);
		platform.GetComponent<BoxCollider>().size = .(4, 0.5f, 4);
		// A separate dynamic body floats above it, out of reach at solve time.
		let ball = scene.CreateGameObject("listened ball");
		ball.Transform.Position = .(0, 2, 0);
		let ballBody = ball.AddComponent<Rigidbody>();
		ballBody.useGravity = false;
		ball.AddComponent<SphereCollider>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false,"listener provider"); return; }
		scene.Physics2D.SetGravity(.Zero);
		scene.Physics.Gravity = .Zero;
		scene.Physics.RecordDispatchedContacts = true;
		for (int i < 5) scene.FixedUpdate();
		let platform3 = platform.GetComponent<Rigidbody>().BodyId;
		let ball3 = ball.GetComponent<Rigidbody>().BodyId;
		Check(scene.Physics.CoordinatedContactsEnabled, "coordinated scenes install the reconciled contact stream");
		Check(KindCount(scene.Physics, platform3, ball3, 0, 0) == 0 &&
			KindCount(scene.Physics, platform3, ball3, 1, 0) == 0,
			"separated bodies start without an enter or exit");
		// The planar owner jumps up after the solve; only the final geometry knows.
		platform.Transform.Position = .(0, 1.3f, 0);
		scene.FixedUpdate();
		Check(scene.PoseCoordinator.LastError == .None, "reconciled dispatch reports no coordinator failure");
		Check(KindCount(scene.Physics, platform3, ball3, 0, 0) == 1,
			"a follower entering after the solve enters on that tick");
		// The endpoint is the committed overlap, not the solve-time separation.
		float contactY = 0;
		for (int i = 0; i < scene.Physics.DispatchedCount; i++)
		{
			let event = scene.Physics.DispatchedAt(i);
			if (event.kind == 0 && event.sensor == 0 &&
				((event.bodyA == platform3 && event.bodyB == ball3) || (event.bodyA == ball3 && event.bodyB == platform3)))
				contactY = event.point.y;
		}
		Check(contactY > 1.30f && contactY < 1.75f, scope $"the enter carries the committed contact point (y {contactY})");
		scene.FixedUpdate();
		Check(KindCount(scene.Physics, platform3, ball3, 0, 0) == 0,
			"a persistent pair is not re-reported as an enter");
		Check(KindCount(scene.Physics, platform3, ball3, 2, 0) >= 1,
			"a persistent pair stays entered");
		// Moving away separates them in the same tick.
		platform.Transform.Position = .(0, 0.3f, 0);
		scene.FixedUpdate();
		Check(KindCount(scene.Physics, platform3, ball3, 1, 0) == 1,
			"a follower leaving after the solve exits on that tick");
		Check(KindCount(scene.Physics, platform3, ball3, 2, 0) == 0,
			"an exited pair is not also reported as staying");

		// Trigger selection matches the gameplay collector on the same stream.
		let scene2 = scope Scene();
		let pad = scene2.CreateGameObject("coordinated pad");
		pad.Transform.Position = .(30,0,0);
		pad.AddComponent<Rigidbody2D>().bodyType = .Static;
		pad.AddComponent<Collider2D>();
		let trigger = scene2.CreateGameObject("gate trigger");
		trigger.Transform.Position = .(0,3,0);
		let triggerCollider = trigger.AddComponent<BoxCollider>();
		triggerCollider.isTrigger = true;
		triggerCollider.size = .(3,1,3);
		let faller = scene2.CreateGameObject("falling ball");
		faller.Transform.Position = .(0,5,0);
		faller.AddComponent<Rigidbody>();
		faller.AddComponent<SphereCollider>();
		scene2.StartPlay();
		if (scene2.Physics2D == null) { Check(false,"trigger provider"); return; }
		scene2.Physics2D.SetGravity(.Zero);
		scene2.Physics.Gravity = .(0,-9.81f,0);
		scene2.Physics.RecordDispatchedContacts = true;
		int triggerEnters = 0, triggerExits = 0, triggerStays = 0;
		for (int tick = 0; tick < 200; tick++)
		{
			scene2.FixedUpdate();
			for (int i = 0; i < scene2.Physics.DispatchedCount; i++)
			{
				let event = scene2.Physics.DispatchedAt(i);
				if (event.sensor != 1) continue;
				if (event.kind == 0) triggerEnters++;
				else if (event.kind == 1) triggerExits++;
				else triggerStays++;
			}
		}
		Check(scene2.Physics.CoordinatedContactsEnabled, "the trigger scene runs the reconciled stream");
		Check(triggerEnters == 1, scope $"the trigger reports one enter (got {triggerEnters})");
		Check(triggerExits == 1, scope $"the trigger reports one exit (got {triggerExits})");
		Console.WriteLine(sFailed == before ? "D3b pose-coordinator follower listeners RESULT PASS" : "D3b pose-coordinator follower listeners RESULT FAIL");
	}

	// D12a: both renderers and both bodies sit on the actor's one entity, and a query requiring all four
	// finds only it, not objects that carry some of them.
	static void FourComponentQuery()
	{
		let before = sFailed;
		let scene = scope Scene();
		let obj = MixedActor(scene, .Zero, .Auto);
		obj.AddComponent<SpriteRenderer>();
		obj.AddComponent<MeshRenderer>();
		let partial = MixedActor(scene, .(5,0,0), .Auto);
		partial.AddComponent<SpriteRenderer>();
		let flat = scene.CreateGameObject("planar only");
		flat.AddComponent<SpriteRenderer>(); flat.AddComponent<Rigidbody2D>();
		let solid = scene.CreateGameObject("spatial only");
		solid.AddComponent<MeshRenderer>(); solid.AddComponent<Rigidbody>();
		int32[4] types = .(ComponentId<SpriteRendererData>.Index, ComponentId<MeshRendererData>.Index,
			ComponentId<Rigidbody2DData>.Index, ComponentId<RigidbodyData>.Index);
		Flecs.TermAccess[4] access = .(.Filter, .Filter, .Filter, .Filter);
		let query = scope IndexQuery(scene.World, types, access);
		int count = 0;
		bool actor = true;
		for (var chunk in query)
			for (let entity in chunk.Entities)
			{
				count++;
				actor &= entity.id == obj.Entity.id;
			}
		Check(count == 1 && actor, "a query for both renderers and both bodies yields the actor's one entity");
		Console.WriteLine(sFailed == before ? "D12a pose-coordinator four-component query RESULT PASS" : "D12a pose-coordinator four-component query RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0;
		PlanarOwnership();
		TeleportsAndParenting();
		SpatialAndTransformOwnership();
		Persistence();
		FollowerContactRefresh();
		PlanarFollowerContactWake();
		FollowerActionAuthority();
		FollowerJointConstraint();
		RapierMixedOwners();
		OwnerTransitionAndProviderFailure();
		FollowerListeners();
		FourComponentQuery();
		Console.WriteLine(sFailed == 0 ? "D3b pose-coordinator RESULT PASS" : scope $"D3b pose-coordinator RESULT FAIL ({sFailed})");
		return sFailed;
	}
}
