using System;
using System.Collections;

namespace Tallow;

/// Host conformance for contact reconciliation only, with no managed callbacks.
static class PhysicsContacts2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b contacts: {what}"); }
	}

	static PhysicsContactTransition2D Transition(World world, PhysicsContacts2D state, int index)
	{
		let data = *world.Get<PhysicsContactTransition2D>(state.TransitionAt(index));
		Check(data.tick == state.Tick && data.sequence == index, "ordered tick/sequence metadata");
		return data;
	}

	// Fault injection uses the real adapter's lifetime, overriding only buffer
	// reads. No malformed data is passed to the native solver.
	class FaultWorld : PhysicsFaultWorld2D
	{
		public int mode;
		public this(PhysicsWorld2D world) : base(world) { }
		public override int32 Contacts(Span<PhysicsContact2D> contacts)
		{
			if (mode == 0) return -1;
			if (contacts.Length == 0) return 1;
			contacts[0] = .() { bodyA = 7, bodyB = 8 };
			if (mode == 2) return 2;
			if (mode == 4) contacts[0].point.x = float.NaN;
			return 1;
		}
		public override int32 PairEvents(Span<PhysicsPairEvent2D> events)
		{
			if (mode == 1) return -1;
			if (events.Length == 0) return 1;
			events[0] = .() { bodyA = 7, bodyB = 8, started = 1 };
			if (mode == 3) return 0;
			if (mode == 5) events[0].sensor = 2;
			return 1;
		}
	}

	static void InvalidBuffers(PhysicsBackend2D provider)
	{
		let world = scope World();
		let state = scope PhysicsContacts2D(world);
		PhysicsContact2D seed = .() { bodyA = 7, bodyB = 8, point = .(2,3), normal = .(0,1), impulse = 4 };
		PhysicsContact2D[1] initial = .(seed);
		Check(state.[Friend]Publish(initial,.()), "seed validation fixture");
		let transition = state.TransitionAt(0);
		Entity pair = .Null;
		for (var chunk in world.EntitiesWith<PhysicsContactPair2D>()) pair = chunk.Entities[0];
		for (int i < 17)
		{
			var bad = seed;
			switch (i)
			{
			case 0: bad.bodyA = 0;
			case 1: bad.bodyB = 0;
			case 2: bad.bodyB = bad.bodyA;
			case 3: bad.sensor = -1;
			case 4: bad.sensor = 2;
			case 5: bad.point.x = float.NaN;
			case 6: bad.point.y = float.PositiveInfinity;
			case 7: bad.normal.x = float.NegativeInfinity;
			case 8: bad.normal.y = float.NaN;
			case 9: bad.impulse = -1;
			case 10: bad.impulse = float.PositiveInfinity;
			case 11: bad.impulse = float.NaN;
			case 12: bad.point.x = float.NegativeInfinity;
			case 13: bad.point.y = float.NaN;
			case 14: bad.normal.x = float.NaN;
			case 15: bad.normal.y = float.PositiveInfinity;
			case 16: bad.impulse = float.NegativeInfinity;
			}
			PhysicsContact2D[2] batch = .(seed,bad);
			Check(!state.[Friend]Publish(batch,.()) && state.LastError == .InvalidContact,
				"invalid contact after valid prefix rejected");
			Check(state.Tick == 1 && state.TransitionAt(0) == transition && world.IsAlive(transition) &&
				world.IsAlive(pair) && state.PairCount == 1 && state.TransitionCount == 1 &&
				world.Get<PhysicsContactPair2D>(pair).contact.impulse == 4,
				"invalid contact preserves publication and entity generations");
		}
		for (int i < 10)
		{
			PhysicsPairEvent2D bad = .() { bodyA = 7, bodyB = 8, started = 1 };
			switch (i)
			{
			case 0: bad.bodyA = 0;
			case 1: bad.bodyB = 0;
			case 2: bad.bodyB = bad.bodyA;
			case 3: bad.sensor = -1;
			case 4: bad.sensor = 2;
			case 5: bad.started = -1;
			case 6: bad.started = 2;
			case 7: bad.removed = -1;
			case 8: bad.removed = 2;
			case 9: bad.removed = 1;
			}
			PhysicsPairEvent2D[2] batch = .(.() { bodyA = 7, bodyB = 8 },bad);
			Check(!state.[Friend]Publish(.(),batch) && state.LastError == .InvalidEvent &&
				state.Tick == 1 && state.TransitionAt(0) == transition && world.IsAlive(pair) &&
				world.Get<PhysicsContactPair2D>(pair).enteredTick == 1,
				"invalid event after valid stop cannot delete pair or transitions");
		}
		PhysicsContact2D[2] overflow = .(seed,seed);
		overflow[0].impulse = float.MaxValue; overflow[1].impulse = float.MaxValue;
		Check(!state.[Friend]Publish(overflow,.()) && state.LastError == .ImpulseOverflow && state.Tick == 1 &&
			world.IsAlive(transition) && world.Get<PhysicsContactPair2D>(pair).contact.impulse == 4,
			"finite manifold impulses cannot overflow published sum");
		Check(!state.Capture(null) && state.LastError == .ProviderUnavailable && state.Tick == 1,
			"missing provider has typed diagnostic");
		let fault = scope FaultWorld(provider.CreateWorld2D());
		for (int i < 6)
		{
			fault.mode = i;
			let expected = i < 4 ? PhysicsContactError2D.ReadFailed :
				(i == 4 ? PhysicsContactError2D.InvalidContact : PhysicsContactError2D.InvalidEvent);
			Check(!state.Capture(fault) && state.LastError == expected && state.Tick == 1 &&
				state.PairCount == 1 && state.TransitionCount == 1 && state.TransitionAt(0) == transition &&
				world.IsAlive(pair) && world.IsAlive(transition), "failed provider read retains exact publication");
		}
		fault.mode = 6;
		Check(state.Capture(fault) && state.LastError == .None && state.Tick == 2 &&
			world.IsAlive(pair) && !world.IsAlive(transition) && Transition(world,state,0).phase == .Stay,
			"valid retry clears diagnostic and continues original lifetime");
		PhysicsPairEvent2D[2] destroyed = .(
			.() { bodyA = 400, bodyB = 500, started = 1, sensor = 1 },
			.() { bodyA = 400, bodyB = 500, removed = 1, sensor = 1 });
		Check(state.[Friend]Publish(.(),destroyed) && state.TransitionCount == 3 &&
			Transition(world,state,1).removed, "removed historical IDs need no live membership");
		state.[Friend]Publish(overflow,.()); state.Clear();
		Check(state.LastError == .None && state.Tick == 0 && state.PairCount == 0 && state.TransitionCount == 0,
			"Clear resets diagnostics and retained state");
		Console.WriteLine(scope $"D3b contact-validation RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void Snapshots()
	{
		let world = scope World();
		let state = scope PhysicsContacts2D(world);
		PhysicsContact2D[2] endpoints = .(
			.() { bodyA = 9, bodyB = 4, normal = .(0,1), point = .(3,4), impulse = 2 },
			.() { bodyA = 4, bodyB = 9, normal = .(0,-1), point = .(5,6), impulse = 3 });
		PhysicsPairEvent2D[2] starts = .(
			.() { bodyA = 9, bodyB = 4, started = 1 },
			.() { bodyA = 4, bodyB = 9, started = 1 });
		state.[Friend]Publish(endpoints,starts);
		Check(state.PairCount == 1 && state.TransitionCount == 1, "deduplicate pair events and manifold points");
		let enter = Transition(world,state,0);
		Check(enter.phase == .Enter && enter.hasEndpoint && enter.contact.bodyA == 4 && enter.contact.bodyB == 9 &&
			enter.contact.impulse == 5 && enter.contact.normal.y == -1 && enter.contact.point.x == 3,
			"canonical endpoints, first geometry, summed impulse");
		let priorTransition = state.TransitionAt(0);
		Entity pairEntity = .Null;
		for (var chunk in world.EntitiesWith<PhysicsContactPair2D>()) pairEntity = chunk.Entities[0];
		Check(!pairEntity.IsNull && world.Count<PhysicsContactPair2D>() == 1, "typed pairs live in Flecs");
		state.[Friend]Publish(endpoints,.());
		Check(state.PairCount == 1 && state.TransitionCount == 1 && Transition(world,state,0).phase == .Stay,
			"persistent endpoint emits one Stay without provider transitions");
		Check(world.IsAlive(pairEntity) && !world.IsAlive(priorTransition), "stable active pair and expired transition generation");
		Check(world.Get<PhysicsContactPair2D>(pairEntity).tick == 2 &&
			world.Get<PhysicsContactPair2D>(pairEntity).enteredTick == 1, "pair tick advances without resetting entry");
		Check(!state.Capture(null) && state.Tick == 2 && state.PairCount == 1 && state.TransitionCount == 1,
			"invalid capture preserves publication");
		state.[Friend]Publish(.(),.());
		Check(state.PairCount == 0 && state.TransitionCount == 1 && !world.IsAlive(pairEntity) &&
			Transition(world,state,0).phase == .Exit && !Transition(world,state,0).hasEndpoint,
			"missing endpoint synthesizes Exit without invented geometry");
		state.[Friend]Publish(.(),.());
		Check(state.TransitionCount == 0 && world.Count<PhysicsContactTransition2D>() == 0, "Exit is not repeated");

		PhysicsPairEvent2D[5] sweep = .(
			.() { bodyA = 1, bodyB = 2, started = 1, sensor = 1 },
			.() { bodyA = 2, bodyB = 1, started = 0, sensor = 1 },
			.() { bodyA = 2, bodyB = 1, started = 1, sensor = 1 },
			.() { bodyA = 2, bodyB = 1, started = 0, sensor = 1, removed = 1 },
			.() { bodyA = 2, bodyB = 1, started = 0, sensor = 1, removed = 1 });
		state.[Friend]Publish(.(),sweep);
		Check(state.PairCount == 0 && state.TransitionCount == 4, "two swept crossings preserve ordered transitions, duplicate stop ignored");
		for (int i < 4)
		{
			let t = Transition(world,state,i);
			let phase = (i % 2 == 0) ? PhysicsContactPhase2D.Enter : PhysicsContactPhase2D.Exit;
			Check(t.phase == phase && !t.hasEndpoint && t.contact.sensor == 1 &&
				t.removed == (i == 3), "swept ordering/removal provenance");
		}

		// A stop followed by a start in one tick is a fresh Enter, not Stay.
		state.[Friend]Publish(endpoints,starts);
		PhysicsPairEvent2D[2] restart = .(
			.() { bodyA = 4, bodyB = 9, started = 0 },
			.() { bodyA = 4, bodyB = 9, started = 1 });
		state.[Friend]Publish(endpoints,restart);
		Check(state.TransitionCount == 2 && Transition(world,state,0).phase == .Exit &&
			Transition(world,state,1).phase == .Enter, "stop/restart while endpoint touching");
		state.Clear();
		PhysicsContact2D[2] kinds = .(
			.() { bodyA = 1, bodyB = 2 },
			.() { bodyA = 1, bodyB = 2, sensor = 1 });
		state.[Friend]Publish(kinds,.());
		Check(state.PairCount == 2 && state.TransitionCount == 2 &&
			Transition(world,state,0).contact.sensor == 0 && Transition(world,state,1).contact.sensor == 1,
			"solid and sensor lifecycle keys are distinct");
		state.Clear();

		let many = scope List<PhysicsContact2D>();
		for (int i = 128; i > 0; i--)
			many.Add(.() { bodyA = (uint32)i, bodyB = 1000, sensor = (int32)(i % 2) });
		state.[Friend]Publish(.(many.Ptr,many.Count),.());
		Check(state.PairCount == 128 && state.TransitionCount == 128, "unbounded pair collection");
		for (int i < 128)
			Check(Transition(world,state,i).contact.bodyA == (uint32)(i+1), "deterministic fallback pair ordering");
		state.Clear();
		Check(state.Tick == 0 && world.Count<PhysicsContactPair2D>() == 0 && world.Count<PhysicsContactTransition2D>() == 0,
			"Clear releases all transient entities");
	}

	static void FollowerRefresh()
	{
		let world = scope World();
		let state = scope PhysicsContacts2D(world);
		let physics = PhysicsBackends.CreateWorld2D();
		if (physics == null) { Check(false,"refresh provider"); return; }
		defer delete physics;
		Check(physics.SetGravity(.Zero), "refresh gravity");
		PhysicsBodyDesc2D d = .(); d.sensor = 1;
		let sensor = physics.CreateBody(d);
		d.sensor = 0; d.motion = .Kinematic;
		let follower = physics.CreateBody(d);
		Check(sensor != 0 && follower != 0 && physics.Step(1.0f/60), "solve tick-start follower overlap");
		Check(physics.SetPose(follower,.() { position = .(20,0) }) && physics.RefreshContacts() && physics.RefreshContacts(),
			"post-solve follower leaves overlap without another integration");
		Check(state.Capture(physics) && state.PairCount == 0 && state.TransitionCount == 2,
			"reconcile after all refreshes retains solve Enter and refresh Exit exactly once");
		if (state.TransitionCount == 2)
			Check(Transition(world,state,0).phase == .Enter && Transition(world,state,1).phase == .Exit &&
				!Transition(world,state,0).hasEndpoint, "refresh transitions have no invented endpoint manifold");
		Check(physics.Step(1.0f/60) && state.Capture(physics) && state.TransitionCount == 0,
			"refresh transitions expire on next valid step");
	}

	static void SceneIntegration()
	{
		let scene = scope Scene(); let peer = scope Scene();
		scene.StartPlay(); peer.StartPlay();
		if (scene.Physics2D == null || peer.Physics2D == null)
		{ Check(false,"linked provider"); return; }
		let w = scene.Physics2D;
		Check(w.SetGravity(.Zero),"scene gravity");
		PhysicsBodySettings2D settings = .(); settings.continuous = 1;
		PhysicsBodyDesc2D d = .(); d.sensor = 1; d.halfExtents = .(0.1f,10);
		let sensor = w.CreateConfiguredBody(d,.Zero,settings);
		d.sensor = 0; d.motion = .Dynamic; d.shape = .Circle; d.radius = 0.2f; d.pose.position = .(-3,0);
		let ball = w.CreateConfiguredBody(d,.Zero,settings);
		Check(w.SetVelocity(ball,.() { linear = .(400,0) }),"CCD projectile");
		scene.FixedUpdate(); peer.FixedUpdate();
		Check(scene.Contacts2D.Tick == 1 && scene.Contacts2D.PairCount == 0 && scene.Contacts2D.TransitionCount == 2,
			"Tick.Physics preserves swept sensor Enter/Exit in ECS");
		if (scene.Contacts2D.TransitionCount == 2)
		{
			let enter = Transition(scene.World,scene.Contacts2D,0);
			let exit = Transition(scene.World,scene.Contacts2D,1);
			Check(enter.phase == .Enter && exit.phase == .Exit && !enter.hasEndpoint && !exit.hasEndpoint &&
				enter.contact.bodyA == sensor && enter.contact.bodyB == ball, "real swept transition data");
		}
		Check(peer.Contacts2D.PairCount == 0 && peer.Contacts2D.TransitionCount == 0 &&
			peer.World.Count<PhysicsContactTransition2D>() == 0, "independent scene contact storage");
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		Check(!saved.Contains("PhysicsContact"), "runtime contact entities are not scene authoring data");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 0,"next fixed tick expires swept transitions");
		Check(w.SetPose(ball,.() { position = .Zero }) && w.SetVelocity(ball,.()), "park projectile inside trigger");
		scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 1 && scene.Contacts2D.TransitionCount == 1 &&
			Transition(scene.World,scene.Contacts2D,0).phase == .Enter, "real endpoint Enter");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 1 && Transition(scene.World,scene.Contacts2D,0).phase == .Stay,
			"real endpoint Stay");
		Check(w.DestroyBody(ball),"remove touching body");
		scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 0 && scene.Contacts2D.TransitionCount == 1 &&
			Transition(scene.World,scene.Contacts2D,0).phase == .Exit && Transition(scene.World,scene.Contacts2D,0).removed,
			"real removal Exit retains historical ID");
		scene.StopPlay();
		Check(scene.Contacts2D.Tick == 0 && scene.World.Count<PhysicsContactTransition2D>() == 0,
			"StopPlay clears contact entities before disposing provider");
		scene.StartPlay(); scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 0 && scene.Contacts2D.TransitionCount == 0, "restart does not reuse contact history");
		d = .(); d.sensor = 1;
		Check(scene.Physics2D.CreateBody(d) != 0, "clear fixture sensor");
		d.sensor = 0; d.motion = .Dynamic;
		Check(scene.Physics2D.CreateBody(d) != 0, "clear fixture body");
		scene.FixedUpdate();
		Check(scene.Contacts2D.PairCount == 1, "clear fixture has an active pair");
		scene.Clear();
		Check(scene.IsPlaying && scene.Physics2D != null && scene.Contacts2D.Tick == 0 &&
			scene.World.Count<PhysicsContactPair2D>() == 0 && scene.World.Count<PhysicsContactTransition2D>() == 0,
			"Clear while playing releases old contact entities and recreates provider");
		for (int i < 10)
		{
			let unloading = scope Scene(); unloading.StartPlay();
			d = .(); d.sensor = 1; unloading.Physics2D.CreateBody(d);
			d.sensor = 0; d.motion = .Dynamic; unloading.Physics2D.CreateBody(d);
			unloading.FixedUpdate();
			Check(unloading.Contacts2D.PairCount == 1, "destructor with live ECS contact state");
		}
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0; Snapshots(); InvalidBuffers(provider); FollowerRefresh(); SceneIntegration();
		Console.WriteLine(sFailed == 0 ? "D3b contact-state RESULT PASS" : scope $"D3b contact-state RESULT FAIL ({sFailed})");
		return sFailed;
	}
}
