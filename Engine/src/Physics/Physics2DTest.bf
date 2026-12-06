using System;
using System.IO;

namespace Tallow;

/// D3a host integration gate. Uses real scene Tick.Physics, provider selection and stop/unload paths.
/// Bodies are made through the planar contract until D3b supplies authoring components.
static class Physics2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: {what}"); }
	}

	static uint32 Ball(PhysicsWorld2D w, float y)
	{
		PhysicsBodyDesc2D d = .();
		d.motion = .Dynamic; d.shape = .Circle; d.radius = 0.25f; d.pose.position = .(0,y);
		return w.CreateBody(d);
	}

	static void LiveSensor(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b sensor worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		let ecs = scope World();
		let contacts = scope PhysicsContacts2D(ecs);
		Check(w.SetGravity(.Zero), "D3b sensor gravity");
		PhysicsBodyDesc2D d = .();
		let a = w.CreateBody(d);
		d.motion = .Kinematic;
		let b = w.CreateBody(d), foreign = peer.CreateBody(d);
		Check(w.SetCollisionFilter(b,2,uint32.MaxValue) && w.Step(1.0f/60) &&
			contacts.Capture(w) && contacts.PairCount == 1 && contacts.TransitionCount == 1,
			"D3b sensor initial solid ECS pair");
		PhysicsPairEvent2D[16] events = default;
		PhysicsQueryHit2D hit = default;
		PhysicsQueryHit2D[4] hits = default;
		for (int i < 4)
		{
			let sensor = i % 2 == 0;
			let count = w.PairEvents(events);
			Check(w.SetSensor(a,sensor) && w.PairEvents(events) == count,
				"D3b sensor edit preserves published events");
			Check(w.RaycastHit(.(0,4),.(0,-1),8,1,0,false,out hit) == !sensor &&
				w.RaycastHit(.(0,4),.(0,-1),8,1,0,true,out hit) && hit.body == a &&
				w.QueryShape(d,.Zero,0,1,0,false,hits) == (sensor ? 0 : 1),
				"D3b sensor immediate dimension-local query filtering");
			Check(w.PrepareQueries() && w.RefreshContacts() && w.PairTouching(a,b,sensor) &&
				!w.PairTouching(a,b,!sensor) && contacts.Capture(w) &&
				contacts.PairCount == 1 && contacts.TransitionCount == 2,
				"D3b sensor refresh reclassifies ECS pair");
			if (contacts.TransitionCount == 2)
			{
				let exit = ecs.Get<PhysicsContactTransition2D>(contacts.TransitionAt(0));
				let enter = ecs.Get<PhysicsContactTransition2D>(contacts.TransitionAt(1));
				Check(exit.phase == .Exit && exit.contact.sensor == (sensor ? 0 : 1) &&
					enter.phase == .Enter && enter.contact.sensor == (sensor ? 1 : 0) &&
					!exit.removed && !enter.removed, "D3b sensor ordered ECS Exit/Enter");
			}
			Check(w.Step(1.0f/60) && contacts.Capture(w) && contacts.PairCount == 1 &&
				contacts.TransitionCount == 1 &&
				ecs.Get<PhysicsContactTransition2D>(contacts.TransitionAt(0)).phase == .Stay,
				"D3b sensor following tick emits one Stay");
		}
		Check(!w.SetSensor(foreign,true) && !w.SetSensor(0,true) && peer.PairEvents(events) == 0,
			"D3b sensor invalid handles and world isolation");
		Check(w.DestroyBody(a) && !w.SetSensor(a,true) && w.Step(1.0f/60) &&
			contacts.Capture(w) && contacts.PairCount == 0, "D3b sensor teardown");
		Console.WriteLine(sFailed == before ? "D3b live-sensor RESULT PASS" : "D3b live-sensor RESULT FAIL");
	}

	static void CombineRules(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b combine worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		PhysicsBodyDesc2D d = .(); d.halfExtents = .(100,0.5f);
		PhysicsBodySettings2D settings = .(); settings.friction = 0.2f; settings.restitution = 0.2f;
		settings.freezeRotation = 1;
		let floor = w.CreateConfiguredBody(d,.Zero,settings);
		d.halfExtents = .(0.5f,0.5f); d.motion = .Dynamic; d.pose.position = .(0,1);
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		let foreign = peer.CreateConfiguredBody(d,.Zero,settings);
		PhysicsPose2D pose = default; PhysicsVelocity2D velocity = default, actual = default;
		PhysicsPairEvent2D[8] events = default;
		for (int ar < 4) for (int br < 4)
		{
			let rule = Math.Max(ar,br);
			float coefficient = rule == 0 ? 0.5f : rule == 1 ? 0.2f : rule == 2 ? 0.16f : 0.8f;
			Check(w.SetGravity(.(0,-10)) && w.SetFriction(b,0.8f), "D3b combine friction setup");
			pose.position = .(0,1); velocity.linear = .Zero;
			Check(w.SetPose(b,pose) && w.SetVelocity(b,velocity), "D3b combine reset");
			for (int i < 180) Check(w.Step(1.0f/60), "D3b combine settle");
			Check(w.SleepOperation(b,2), "D3b combine sleeping contact");
			Check(w.SetFrictionCombine(floor,(.)ar) && w.SetFrictionCombine(b,(.)br) &&
				w.SetRestitutionCombine(floor,.Maximum) && w.SetRestitutionCombine(b,.Maximum) &&
				w.SetFriction(b,0.7f) && w.SetFriction(b,0.8f), "D3b independent friction rules");
			velocity.linear = .(4,0); Check(w.SetVelocity(b,velocity), "D3b combine slide");
			for (int i < 12) Check(w.Step(1.0f/60), "D3b combine friction solve");
			Check(w.GetVelocity(b,out actual) && Math.Abs(actual.linear.x - (4-coefficient*2)) < 0.035f &&
				w.PairTouching(floor,b,false) && w.PairEvents(events) == 0, "D3b combine friction priority/cache");
			Check(w.SetGravity(.Zero) && w.SetRestitution(b,0.8f) &&
				w.SetRestitutionCombine(floor,(.)ar) && w.SetRestitutionCombine(b,(.)br) &&
				w.SetFrictionCombine(floor,.Average) && w.SetFrictionCombine(b,.Average) &&
				w.SetRestitution(b,0.7f) && w.SetRestitution(b,0.8f), "D3b independent restitution rules");
			pose.position = .(0,3); velocity.linear = .(0,-5);
			Check(w.SetPose(b,pose) && w.SetVelocity(b,velocity), "D3b combine reimpact");
			float peak = 0;
			for (int i < 60)
			{
				Check(w.Step(1.0f/60) && w.GetVelocity(b,out actual), "D3b combine rebound solve");
				peak = Math.Max(peak,actual.linear.y);
			}
			Check(Math.Abs(peak - coefficient*5) < 0.035f, "D3b combine restitution priority");
			Check(!w.SetFrictionCombine(b,(.)4) && !w.SetRestitutionCombine(b,(.)(-1)), "D3b combine validation");
		}
		// No-op synchronization retains an existing sleeper and its ordered events.
		Check(w.SleepOperation(b,0), "D3b combine explicit sleep");
		let count = w.PairEvents(events);
		for (int i < 60)
			Check(w.SetFrictionCombine(b,.Average) && w.SetRestitutionCombine(b,.Maximum) &&
				w.SleepOperation(b,2) && w.PairEvents(events) == count, "D3b combine no-op sleep/events");
		Check(!w.SetFrictionCombine(foreign,.Average) && !w.SetRestitutionCombine(0,.Average) &&
			peer.PairEvents(events) == 0, "D3b combine world isolation");
		Check(w.DestroyBody(b) && !w.SetRestitutionCombine(b,.Average), "D3b combine teardown");
		Console.WriteLine(sFailed == before ? "D3b combine-rules RESULT PASS" : "D3b combine-rules RESULT FAIL");
	}

	static void LiveSleepPolicy(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), reference = provider.CreateWorld2D();
		Check(w != null && reference != null, "D3b sleep-policy worlds");
		defer { delete w; delete reference; }
		if (w == null || reference == null) return;
		Check(w.SetGravity(.Zero) && reference.SetGravity(.Zero), "D3b sleep-policy gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Dynamic; d.pose.position = .(0,10);
		PhysicsBodySettings2D settings = .(); settings.continuous = 1;
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		settings.allowSleep = 0;
		let other = reference.CreateConfiguredBody(d,.Zero,settings);
		Check(w.SetAllowSleep(b,false), "D3b sleep-policy disable");
		for (int i < 120)
			Check(w.SetAllowSleep(b,false) && w.Step(1.0f/60) && reference.Step(1.0f/60) &&
				!w.SleepOperation(b,2) && !reference.SleepOperation(other,2), "D3b sleep-policy creation equivalence");
		Check(!w.SleepOperation(b,0) && !reference.SleepOperation(other,0) && w.SetAllowSleep(b,true),
			"D3b sleep-policy explicit refusal/enable");
		for (int i < 120)
			Check(w.SetAllowSleep(b,true) && w.Step(1.0f/60), "D3b sleep-policy no-op timer");
		Check(w.SleepOperation(b,2) && w.SetAllowSleep(b,true) && w.SleepOperation(b,2) &&
			!w.SetAllowSleep(0,false) && !w.SetAllowSleep(other,false) && !reference.SetAllowSleep(b,false) &&
			w.SleepOperation(b,2), "D3b sleep-policy no-op sleep/validation/isolation");
		Check(w.SetAllowSleep(b,false) && !w.SleepOperation(b,2), "D3b sleep-policy disable wakes");
		PhysicsVelocity2D initial = .() { linear = .(3,2), angular = 4 }, v = default;
		Check(w.SetVelocity(b,initial) && w.Push(b,0,.(12,6)) && w.Push(b,2,.(5,0)) &&
			w.SetAllowSleep(b,true) && w.GetVelocity(b,out v) && v.linear == initial.linear && v.angular == initial.angular &&
			w.Step(1.0f/60) && w.GetVelocity(b,out v) && v.linear.x > 3 && v.angular > 4 &&
			w.BodyStatus(b) == 6, "D3b sleep-policy retains forces/motion/CCD");
		PhysicsPose2D pose = default;
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.8f }) &&
			w.SetAllowSleep(b,false) && w.Step(1.0f/60) && w.GetPose(b,out pose) &&
			pose.position == Vector2(5,7) && Math.Abs(pose.angle-0.8f) < 0.0001f && w.SetMotion(b,.Static) &&
			w.SetAllowSleep(b,true) && w.SetAllowSleep(b,false) && w.SetMotion(b,.Dynamic),
			"D3b sleep-policy target/type transitions");
		for (int i < 120) Check(w.Step(1.0f/60), "D3b sleep-policy transitioned solve");
		Check(!w.SleepOperation(b,2) && !w.SleepOperation(b,0), "D3b sleep-policy stored through transitions");
		d.motion = .Static; d.sensor = 1; d.pose = pose;
		let sensor = w.CreateBody(d);
		PhysicsPairEvent2D[4] events = default;
		Check(w.Step(1.0f/60) && w.PairEvents(events) == 1 && events[0].started == 1 && events[0].sensor == 1 &&
			w.SetAllowSleep(b,true) && w.PrepareQueries() && w.RefreshContacts() && w.PairEvents(events) == 1 &&
			w.PairTouching(b,sensor,true), "D3b sleep-policy events/refresh");
		PhysicsQueryHit2D hit = default;
		Check(w.RaycastHit(.(2,7),.(1,0),6,uint32.MaxValue,0,false,out hit) && hit.body == b,
			"D3b sleep-policy query identity");
		Check(w.DestroyBody(b) && !w.SetAllowSleep(b,true) && w.DestroyBody(sensor) && reference.DestroyBody(other),
			"D3b sleep-policy teardown");
		Console.WriteLine(sFailed == before ? "D3b live-sleep-policy RESULT PASS" : "D3b live-sleep-policy RESULT FAIL");
	}

	static void LiveMass(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), reference = provider.CreateWorld2D();
		Check(w != null && reference != null, "D3b mass worlds");
		defer { delete w; delete reference; }
		if (w == null || reference == null) return;
		Check(w.SetGravity(.Zero) && reference.SetGravity(.Zero), "D3b mass gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Dynamic; d.pose.position = .(0,10);
		PhysicsBodySettings2D settings = .(); settings.continuous = 1;
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		settings.mass = 4;
		let other = reference.CreateConfiguredBody(d,.Zero,settings);
		Check(w.Step(1.0f/60) && reference.Step(1.0f/60), "D3b mass initial solve");
		PhysicsVelocity2D initial = .() { linear = .(3,2), angular = 4 };
		PhysicsVelocity2D v = default, expected = default;
		PhysicsPose2D pose = default, refPose = default;
		Check(w.SetVelocity(b,initial) && reference.SetVelocity(other,initial) && w.Push(b,0,.(12,6)) &&
			reference.Push(other,0,.(12,6)) && w.Push(b,2,.(5,0)) && reference.Push(other,2,.(5,0)) &&
			w.SetMass(b,4) && w.GetVelocity(b,out v) && v.linear == initial.linear && v.angular == initial.angular &&
			w.BodyStatus(b) == 6, "D3b mass retains motion/CCD");
		Check(w.Push(b,1,.(8,0)) && reference.Push(other,1,.(8,0)) && w.GetVelocity(b,out v) &&
			Math.Abs(v.linear.x-5) < 0.0001f && w.Push(b,3,.(2,0)) && reference.Push(other,3,.(2,0)),
			"D3b mass immediate impulse/inertia");
		for (int i < 3)
			Check(w.Step(1.0f/60) && reference.Step(1.0f/60) && w.GetPose(b,out pose) && reference.GetPose(other,out refPose) &&
				w.GetVelocity(b,out v) && reference.GetVelocity(other,out expected) &&
				(pose.position-refPose.position).Length < 0.0001f && Math.Abs(pose.angle-refPose.angle) < 0.0001f &&
				(v.linear-expected.linear).Length < 0.0001f && Math.Abs(v.angular-expected.angular) < 0.0001f,
				"D3b mass creation equivalence/force retention");
		Check(w.SleepOperation(b,0) && !w.SetMass(b,0) && !w.SetMass(b,-1) && !w.SetMass(0,1) &&
			!w.SetMass(other,1) && !reference.SetMass(b,1) && w.SleepOperation(b,2), "D3b mass validation/isolation");
		for (int i < 3)
			Check(w.SetMass(b,4) && w.Step(1.0f/60) && w.SleepOperation(b,2), "D3b mass no-op sleep");
		Check(w.SetMass(b,2) && !w.SleepOperation(b,2), "D3b mass changes wake");
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.8f }) &&
			w.SetMass(b,4) && w.Step(1.0f/60) && w.GetPose(b,out pose) &&
			pose.position == Vector2(5,7) && Math.Abs(pose.angle-0.8f) < 0.0001f &&
			w.SetMotion(b,.Dynamic) && w.Push(b,1,.(8,0)) && w.GetVelocity(b,out v) && Math.Abs(v.linear.x-2) < 0.0001f,
			"D3b mass pending target/dynamic transition");
		Check(w.SetVelocity(b,.()) && w.GetPose(b,out pose), "D3b mass stop before sensor");
		d.motion = .Static; d.sensor = 1; d.pose = pose;
		let sensor = w.CreateBody(d);
		PhysicsPairEvent2D[4] events = default;
		Check(w.Step(1.0f/60) && w.PairEvents(events) == 1 && events[0].started == 1 && events[0].sensor == 1 &&
			w.SetMass(b,2) && w.SetMass(b,4) && w.PrepareQueries() && w.RefreshContacts() &&
			w.PairEvents(events) == 1 && w.PairTouching(b,sensor,true), "D3b mass events/refresh");
		PhysicsQueryHit2D hit = default;
		Check(w.RaycastHit(.(2,7),.(1,0),6,uint32.MaxValue,0,false,out hit) && hit.body == b,
			"D3b mass query identity");
		Check(w.DestroyBody(b) && !w.SetMass(b,1) && w.DestroyBody(sensor) && reference.DestroyBody(other), "D3b mass teardown");
		Console.WriteLine(sFailed == before ? "D3b live-mass RESULT PASS" : "D3b live-mass RESULT FAIL");
	}

	static void LiveRotationLock(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), reference = provider.CreateWorld2D();
		Check(w != null && reference != null, "D3b rotation-lock worlds");
		defer { delete w; delete reference; }
		if (w == null || reference == null) return;
		Check(w.SetGravity(.Zero) && reference.SetGravity(.Zero), "D3b rotation-lock gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Dynamic; d.pose.position = .(0,10); d.pose.angle = 0.3f;
		PhysicsBodySettings2D settings = .(); settings.continuous = 1;
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		settings.freezeRotation = 1;
		let other = reference.CreateConfiguredBody(d,.Zero,settings);
		PhysicsVelocity2D initial = .() { linear = .(3,2), angular = 4 };
		PhysicsVelocity2D v = default, expected = default;
		PhysicsPose2D pose = default, refPose = default;
		Check(w.SetVelocity(b,initial) && reference.SetVelocity(other,initial) && w.Push(b,0,.(12,6)) &&
			reference.Push(other,0,.(12,6)) && w.Push(b,2,.(5,0)) && reference.Push(other,2,.(5,0)) &&
			w.SetFreezeRotation(b,true) && w.GetVelocity(b,out v) && v.angular == 0 &&
			v.linear == initial.linear && w.BodyStatus(b) == 6, "D3b rotation-lock retains motion/CCD");
		for (int i < 3)
			Check(w.Step(1.0f/60) && reference.Step(1.0f/60) && w.GetPose(b,out pose) && reference.GetPose(other,out refPose) &&
				w.GetVelocity(b,out v) && reference.GetVelocity(other,out expected) &&
				(pose.position-refPose.position).Length < 0.0001f && Math.Abs(pose.angle-0.3f) < 0.0001f &&
				(v.linear-expected.linear).Length < 0.0001f && Math.Abs(v.angular) < 0.0001f,
				"D3b rotation-lock creation equivalence/force retention");
		Check(w.SetFreezeRotation(b,false) && w.Push(b,3,.(2,0)) && w.Step(1.0f/60) &&
			w.GetPose(b,out pose) && pose.angle > 0.3f, "D3b rotation unlock restores inertia");
		Check(w.SetFreezeRotation(b,true) && w.Step(1.0f/60) && w.GetPose(b,out refPose) &&
			w.Step(1.0f/60) && w.GetPose(b,out pose) && Math.Abs(pose.angle-refPose.angle) < 0.0001f,
			"D3b rotation relock stops spin");
		Check(w.SleepOperation(b,0), "D3b rotation-lock sleep");
		for (int i < 3)
			Check(w.SetFreezeRotation(b,true) && w.Step(1.0f/60) && w.SleepOperation(b,2), "D3b rotation-lock no-op sleep");
		Check(w.SetFreezeRotation(b,false) && !w.SleepOperation(b,2) && w.SleepOperation(b,0) &&
			w.SetFreezeRotation(b,true) && !w.SleepOperation(b,2), "D3b rotation-lock changes wake");
		Check(!w.SetFreezeRotation(other,true) && !reference.SetFreezeRotation(b,false) &&
			!w.SetFreezeRotation(0,true), "D3b rotation-lock world isolation");
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.8f }) &&
			w.SetFreezeRotation(b,false) && w.SetFreezeRotation(b,true) && w.Step(1.0f/60) && w.GetPose(b,out pose) &&
			pose.position == Vector2(5,7) && Math.Abs(pose.angle-0.8f) < 0.0001f &&
			w.SetMotion(b,.Dynamic) && w.Push(b,3,.(2,0)) && w.GetVelocity(b,out v) && Math.Abs(v.angular) < 0.0001f,
			"D3b rotation-lock pending target/dynamic transition");
		pose.angle = 1.2f;
		Check(w.SetPose(b,pose) && w.Step(1.0f/60) && w.GetPose(b,out pose) && Math.Abs(pose.angle-1.2f) < 0.0001f,
			"D3b rotation-lock teleport");
		d.motion = .Static; d.sensor = 1; d.pose = pose;
		let sensor = w.CreateBody(d);
		PhysicsPairEvent2D[4] events = default;
		Check(w.Step(1.0f/60) && w.PairEvents(events) == 1 && events[0].started == 1 && events[0].sensor == 1 &&
			w.SetFreezeRotation(b,false) && w.SetFreezeRotation(b,true) && w.PrepareQueries() && w.RefreshContacts() &&
			w.PairEvents(events) == 1 && w.PairTouching(b,sensor,true), "D3b rotation-lock events/refresh");
		Check(w.DestroyBody(b) && !w.SetFreezeRotation(b,true) && w.DestroyBody(sensor) && reference.DestroyBody(other),
			"D3b rotation-lock teardown");
		Console.WriteLine(sFailed == before ? "D3b live-rotation-lock RESULT PASS" : "D3b live-rotation-lock RESULT FAIL");
	}

	static void LiveContinuous(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		let reference = provider.CreateWorld2D();
		Check(w != null && reference != null, "D3b continuous worlds");
		defer { delete w; delete reference; }
		if (w == null || reference == null) return;
		Check(w.SetGravity(.Zero) && reference.SetGravity(.Zero), "D3b continuous gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Kinematic; d.sensor = 1; d.halfExtents = .(0.1f,10);
		let sensor = w.CreateBody(d), refSensor = reference.CreateBody(d);
		d.motion = .Dynamic; d.sensor = 0; d.shape = .Circle; d.radius = 0.2f; d.pose.position = .(-3,0);
		PhysicsBodySettings2D settings = .();
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		settings.continuous = 1;
		let other = reference.CreateConfiguredBody(d,.Zero,settings);
		PhysicsVelocity2D initial = .() { linear = .(400,0) };
		PhysicsVelocity2D v = default, expected = default;
		PhysicsPose2D pose = default, refPose = default;
		Check(w.SetVelocity(b,initial) && reference.SetVelocity(other,initial) &&
			w.SetContinuous(b,true) && (w.BodyStatus(b) & 2) != 0 && w.GetPose(b,out pose) &&
			pose.position == d.pose.position && w.GetVelocity(b,out v) && v.linear == initial.linear,
			"D3b live continuous retains pose/motion");
		Check(w.Step(1.0f/60) && reference.Step(1.0f/60) && w.GetPose(b,out pose) && reference.GetPose(other,out refPose) &&
			(pose.position-refPose.position).Length < 0.0001f && pose.position.x > 3,
			"D3b continuous creation-equivalent sensor sweep");
		PhysicsPairEvent2D[4] events = default;
		Check(w.PairEvents(events) == 2 && events[0].started == 1 && events[1].started == 0 &&
			events[0].sensor == 1 && events[0].bodyA == sensor && events[0].bodyB == b &&
			!w.PairTouching(sensor,b,true), "D3b live continuous swept transitions");
		Check(w.SetContinuous(b,false) && (w.BodyStatus(b) & 2) == 0 && w.PairEvents(events) == 2 &&
			w.PrepareQueries() && w.RefreshContacts() && w.PairEvents(events) == 2,
			"D3b continuous edits/refresh retain events");
		for (int i < 4)
		{
			bool enabled = (i % 2) != 0;
			Check(w.SetPose(b,d.pose) && w.SetVelocity(b,initial) && w.SetContinuous(b,enabled) &&
				w.Step(1.0f/60) && w.PairEvents(events) == (enabled ? 2 : 0) &&
				w.GetPose(b,out pose) && pose.position.x > 3,
				"D3b repeated continuous toggles change moving-sensor detection");
		}
		Check(w.SetContinuous(b,false), "D3b continuous disable before sleep");
		Check(!w.SetContinuous(other,true) && !reference.SetContinuous(b,false) && !w.SetContinuous(0,true),
			"D3b continuous world isolation");
		Check(w.SleepOperation(b,0), "D3b continuous sleep");
		for (int i < 3)
			Check(w.SetContinuous(b,false) && w.Step(1.0f/60) && w.SleepOperation(b,2),
				"D3b unchanged continuous preserves sleep");
		Check(w.SetContinuous(b,true) && !w.SleepOperation(b,2) && w.SleepOperation(b,0) &&
			w.SetContinuous(b,false) && !w.SleepOperation(b,2), "D3b changed continuous wakes");
		// A stored switch survives kinematic targets and a later dynamic transition.
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.4f }) &&
			w.SetContinuous(b,true) && w.Step(1.0f/60) && w.GetPose(b,out pose) &&
			pose.position == Vector2(5,7) && Math.Abs(pose.angle-0.4f) < 0.0001f &&
			w.SetMotion(b,.Dynamic) && (w.BodyStatus(b) & 2) != 0, "D3b continuous pending target/transition");
		// In unobstructed motion a CCD edit must preserve queued force/torque.
		Check(reference.SetPose(other,pose) && reference.SetVelocity(other,.()) &&
			w.SetVelocity(b,.()) && w.Push(b,0,.(12,6)) && reference.Push(other,0,.(12,6)) &&
			w.Push(b,2,.(5,0)) && reference.Push(other,2,.(5,0)) &&
			w.SetContinuous(b,false) && w.SetContinuous(b,true) && w.Step(1.0f/60) && reference.Step(1.0f/60) &&
			w.GetVelocity(b,out v) && reference.GetVelocity(other,out expected) &&
			(v.linear-expected.linear).Length < 0.0001f && Math.Abs(v.angular-expected.angular) < 0.0001f,
			"D3b continuous retains force/torque");
		Check(w.DestroyBody(b) && !w.SetContinuous(b,true) && w.DestroyBody(sensor) &&
			reference.DestroyBody(other) && reference.DestroyBody(refSensor), "D3b continuous teardown");
		Console.WriteLine(sFailed == before ? "D3b live-continuous RESULT PASS" : "D3b live-continuous RESULT FAIL");
	}

	static void LiveDamping(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		let reference = provider.CreateWorld2D();
		Check(w != null && reference != null, "D3b damping worlds");
		defer { delete w; delete reference; }
		if (w == null || reference == null) return;
		Check(w.SetGravity(.Zero) && reference.SetGravity(.Zero), "D3b damping gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Dynamic; d.pose.position = .(0,10);
		PhysicsBodySettings2D settings = .(); settings.linearDamping = 3; settings.angularDamping = 5;
		let b = w.CreateBody(d), other = reference.CreateConfiguredBody(d,.Zero,settings);
		PhysicsVelocity2D initial = .() { linear = .(6,-3), angular = 4 };
		PhysicsPose2D pose = default, after = default;
		PhysicsVelocity2D v = default, expected = default;
		Check(w.SetVelocity(b,initial) && reference.SetVelocity(other,initial) && w.GetPose(b,out pose) &&
			w.SetLinearDamping(b,3) && w.SetAngularDamping(b,5) && w.GetPose(b,out after) &&
			after.position == pose.position && w.GetVelocity(b,out v) && v.linear == initial.linear && v.angular == initial.angular,
			"D3b damping edit retains motion");
		for (int i < 6)
		{
			Check(w.PrepareQueries() && w.Step(1.0f/60) && reference.Step(1.0f/60) &&
				w.GetVelocity(b,out v) && reference.GetVelocity(other,out expected) &&
				(v.linear-expected.linear).Length < 0.0001f && Math.Abs(v.angular-expected.angular) < 0.0001f,
				"D3b live damping matches creation integration");
		}
		Check(v.linear.x < 6 && v.angular < 4 && !w.SetLinearDamping(other,1) && !reference.SetAngularDamping(b,1),
			"D3b damping decay/world isolation");
		Check(w.SetLinearDamping(b,0) && w.SetVelocity(b,initial) && w.Step(1.0f/60) &&
			w.GetVelocity(b,out v) && Math.Abs(v.linear.x-6) < 0.0001f && v.angular < 4,
			"D3b linear edit retains angular damping");
		Check(w.SetLinearDamping(b,3) && w.SetAngularDamping(b,0) && w.SetVelocity(b,initial) && w.Step(1.0f/60) &&
			w.GetVelocity(b,out v) && v.linear.x < 6 && Math.Abs(v.angular-4) < 0.0001f,
			"D3b angular edit retains linear damping");
		Check(w.SleepOperation(b,0) && !w.SetLinearDamping(b,-1) && !w.SetAngularDamping(b,float.NaN) &&
			!w.SetLinearDamping(b,float.PositiveInfinity) && !w.SetAngularDamping(b,float.NegativeInfinity) &&
			!w.SetLinearDamping(0,1) && !w.SetAngularDamping(0,1) && w.SleepOperation(b,2),
			"D3b damping validation preserves sleep");
		for (int i < 3)
			Check(w.SetLinearDamping(b,3) && w.SetAngularDamping(b,0) && w.Step(1.0f/60) && w.SleepOperation(b,2),
				"D3b unchanged damping preserves sleep");
		Check(w.SetLinearDamping(b,2) && !w.SleepOperation(b,2) && w.SleepOperation(b,0) &&
			w.SetAngularDamping(b,5) && !w.SleepOperation(b,2), "D3b changed damping wakes");
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.4f }) &&
			w.SetLinearDamping(b,3) && w.SetAngularDamping(b,5) && w.Step(1.0f/60) && w.GetPose(b,out after) &&
			after.position == Vector2(5,7) && Math.Abs(after.angle-0.4f) < 0.0001f, "D3b damping pending target");
		Check(w.SetMotion(b,.Dynamic) && w.SetVelocity(b,initial) && reference.SetVelocity(other,initial) &&
			w.Step(1.0f/60) && reference.Step(1.0f/60) && w.GetVelocity(b,out v) && reference.GetVelocity(other,out expected) &&
			(v.linear-expected.linear).Length < 0.0001f && Math.Abs(v.angular-expected.angular) < 0.0001f,
			"D3b damping survives motion transition");
		Check(w.DestroyBody(b) && !w.SetLinearDamping(b,1) && !w.SetAngularDamping(b,1) && reference.DestroyBody(other),
			"D3b damping teardown");
		Console.WriteLine(sFailed == before ? "D3b live-damping RESULT PASS" : "D3b live-damping RESULT FAIL");
	}

	static void LiveGravityScale(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		let peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b gravity-scale worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		Check(w.SetGravity(.(0,-12)) && peer.SetGravity(.(0,-12)), "D3b gravity-scale gravity");
		let b = Ball(w,10), other = Ball(peer,10);
		float[4] scales = .(0,2,-1,0.5f);
		for (let scale in scales)
		{
			PhysicsPose2D p = default, after = default;
			PhysicsVelocity2D v = default;
			Check(w.SetVelocity(b,.() { linear = .(3,2), angular = 1 }) && w.GetPose(b,out p) &&
				w.SetGravityScale(b,scale) && w.GetPose(b,out after) && after.position == p.position &&
				w.GetVelocity(b,out v) && v.linear == Vector2(3,2), "D3b gravity-scale retains pose/velocity");
			Check(w.PrepareQueries() && w.Step(1.0f/60) && w.GetVelocity(b,out v) &&
				Math.Abs(v.linear.x-3) < 0.0001f && Math.Abs(v.linear.y-(2-12*scale/60)) < 0.0001f &&
				Math.Abs(v.angular-1) < 0.0001f, "D3b gravity-scale signed acceleration");
		}
		PhysicsVelocity2D v = default;
		Check(peer.Step(1.0f/60) && peer.GetVelocity(other,out v) && Math.Abs(v.linear.y+0.2f) < 0.0001f &&
			!w.SetGravityScale(other,2) && !peer.SetGravityScale(b,2), "D3b gravity-scale world isolation");
		Check(w.SleepOperation(b,0) && !w.SetGravityScale(b,float.NaN) &&
			!w.SetGravityScale(b,float.PositiveInfinity) && !w.SetGravityScale(b,float.NegativeInfinity) &&
			!w.SetGravityScale(0,1) && w.SleepOperation(b,2), "D3b gravity-scale invalid edits retain sleep");
		for (int i < 3)
			Check(w.SetGravityScale(b,0.5f) && w.Step(1.0f/60) && w.SleepOperation(b,2),
				"D3b unchanged gravity-scale preserves sleep");
		Check(w.SetGravityScale(b,-1) && !w.SleepOperation(b,2) && w.Step(1.0f/60) &&
			w.GetVelocity(b,out v) && Math.Abs(v.linear.y-0.2f) < 0.0001f, "D3b changed gravity-scale wakes");
		Check(w.SetMotion(b,.Kinematic) && w.SetKinematicTarget(b,.() { position = .(5,7), angle = 0.4f }) &&
			w.SetGravityScale(b,-3) && w.Step(1.0f/60), "D3b gravity-scale pending target");
		PhysicsPose2D target = default;
		Check(w.GetPose(b,out target) && target.position == Vector2(5,7) && Math.Abs(target.angle-0.4f) < 0.0001f &&
			w.SetMotion(b,.Dynamic) && w.Step(1.0f/60) && w.GetVelocity(b,out v) &&
			Math.Abs(v.linear.y-0.6f) < 0.0001f, "D3b gravity-scale survives motion transition");
		Check(w.DestroyBody(b) && !w.SetGravityScale(b,1) && peer.DestroyBody(other), "D3b gravity-scale teardown");
		Console.WriteLine(sFailed == before ? "D3b live-gravity-scale RESULT PASS" : "D3b live-gravity-scale RESULT FAIL");
	}

	static void LiveMaterials(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		let peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b material worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		PhysicsBodyDesc2D d = .(); d.halfExtents = .(100,0.5f);
		PhysicsBodySettings2D settings = .(); settings.friction = 0; settings.freezeRotation = 1;
		let floor = w.CreateConfiguredBody(d,.Zero,settings);
		d.halfExtents = .(0.5f,0.5f); d.motion = .Dynamic; d.pose.position = .(0,1);
		let b = w.CreateConfiguredBody(d,.Zero,settings);
		let foreign = peer.CreateConfiguredBody(d,.Zero,settings);
		Check(floor != 0 && b != 0 && foreign != 0, "D3b material bodies");
		for (int i < 180) Check(w.Step(1.0f/60), "D3b material settle");
		Check(w.PairTouching(floor,b,false), "D3b material existing contact");
		PhysicsVelocity2D v = .(); v.linear = .(4,0);
		Check(w.SetVelocity(b,v), "D3b material slide");
		for (int i < 20) Check(w.Step(1.0f/60), "D3b material frictionless solve");
		PhysicsVelocity2D actual;
		Check(w.GetVelocity(b,out actual) && actual.linear.x > 3.99f, "D3b zero friction slides");
		PhysicsPose2D pose = default, afterPose = default;
		Check(w.GetPose(b,out pose), "D3b material input pose");
		PhysicsPairEvent2D[8] events = default;
		let count = w.PairEvents(events);
		Check(w.SetFriction(floor,2) && w.SetFriction(b,2) &&
			w.GetPose(b,out afterPose) && afterPose.position == pose.position &&
			w.GetVelocity(b,out actual) && actual.linear.x > 3.99f && w.PairEvents(events) == count,
			"D3b live friction retains pose velocity events");
		Check(w.RefreshContacts() && w.PrepareQueries(), "D3b material refresh");
		for (int i < 20) Check(w.Step(1.0f/60), "D3b material friction solve");
		Check(w.GetVelocity(b,out actual) && Math.Abs(actual.linear.x) < 0.1f, "D3b live friction stops slide");
		Check(w.SetFriction(floor,0) && w.SetFriction(b,0) && w.SetVelocity(b,v), "D3b remove friction");
		for (int i < 20) Check(w.Step(1.0f/60), "D3b material resumed slide");
		Check(w.GetVelocity(b,out actual) && actual.linear.x > 3.99f, "D3b zero friction restored");
		for (int trial < 2)
		{
			Check(w.SetRestitution(floor,(float)trial) && w.SetRestitution(b,(float)trial), "D3b restitution edit");
			Check(!w.SetRestitution(b,-1) && !w.SetRestitution(b,1.01f) && !w.SetFriction(b,-1),
				"D3b invalid material coefficients rejected");
			pose.position = .(0,3); pose.angle = 0; v.linear = .(0,-5);
			Check(w.SetPose(b,pose) && w.SetVelocity(b,v), "D3b material reimpact");
			float peak = 0;
			for (int i < 60)
			{
				Check(w.Step(1.0f/60) && w.GetVelocity(b,out actual), "D3b material bounce solve");
				peak = Math.Max(peak,actual.linear.y);
			}
			Check(trial == 0 ? peak < 0.1f : peak > 5, "D3b live restitution changes rebound");
		}
		Check(!w.SetFriction(foreign,1) && !w.SetRestitution(foreign,1) &&
			!w.SetFriction(0,1) && !w.SetRestitution(0,1) && peer.PairEvents(events) == 0,
			"D3b material world isolation");
		Check(w.DestroyBody(b) && !w.SetFriction(b,1) && !w.SetRestitution(b,1), "D3b material teardown");
		// Repeated component synchronization cannot wake an unchanged sleeper.
		Check(w.SetGravity(.Zero), "D3b material sleep gravity");
		let sleeper = Ball(w,10);
		Check(w.Step(1.0f/60) && w.SleepOperation(sleeper,0), "D3b material sleeper");
		for (int i < 180)
			Check(w.SetFriction(sleeper,0.5f) && w.SetRestitution(sleeper,0) &&
				w.Step(1.0f/60) && w.SleepOperation(sleeper,2), "D3b unchanged material preserves sleep");
		Console.WriteLine(sFailed == before ? "D3b live-materials RESULT PASS" : "D3b live-materials RESULT FAIL");
	}

	static void LiveFilters(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		let peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b live filter worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		Check(w.SetGravity(.Zero) && peer.SetGravity(.Zero), "D3b live filter gravity");
		uint32 high = 0x80000000;
		for (int32 sensor < 2)
		{
			PhysicsBodyDesc2D d = .(); d.sensor = sensor;
			let a = w.CreateBody(d);
			d.sensor = 0; d.motion = .Kinematic;
			let b = w.CreateBody(d);
			let foreign = peer.CreateBody(d);
			Check(a != 0 && b != 0 && foreign != 0 && w.SetCollisionFilter(a,high,2) &&
				w.SetCollisionFilter(b,2,high) && w.Step(1.0f/60), "D3b live filter insertion");
			PhysicsPairEvent2D[8] events = default;
			Check(w.PairTouching(a,b,sensor != 0) && w.PairEvents(events) == 1 && events[0].started == 1,
				"D3b live filter high-bit contact");
			Check(w.SetCollisionFilter(a,high,0) && w.PairEvents(events) == 1 && w.RefreshContacts() &&
				!w.PairTouching(a,b,sensor != 0) && w.PairEvents(events) == 2 && events[1].started == 0 &&
				events[1].removed == 0 && events[1].sensor == sensor, "D3b live filter Exit preserves Enter");
			Check(w.RefreshContacts() && w.PairEvents(events) == 2, "D3b live filter idempotent refresh");
			PhysicsQueryHit2D hit = default;
			Check(w.RaycastHit(.(0,4),.(0,-1),8,high,0,true,out hit) && hit.body == a,
				"D3b zero physical mask remains queryable");
			Check(w.SetCollisionFilter(a,4,0) && !w.RaycastHit(.(0,4),.(0,-1),8,high,0,true,out hit) &&
				w.RaycastHit(.(0,4),.(0,-1),8,4,0,true,out hit) && hit.body == a,
				"D3b membership edit reaches queries immediately");
			Check(w.SetCollisionFilter(a,high,2) && w.RefreshContacts() && w.PairTouching(a,b,sensor != 0) &&
				w.PairEvents(events) == 3 && events[2].started == 1, "D3b live filter recontact");
			Check(!w.SetCollisionFilter(foreign,1,1) && !w.SetCollisionFilter(0,1,1) &&
				w.PairEvents(events) == 3 && peer.PairEvents(events) == 0, "D3b live filter world isolation");
			Check(w.SetCollisionFilter(b,0,uint32.MaxValue) && w.PrepareQueries() && w.Step(1.0f/60) &&
				!w.PairTouching(a,b,sensor != 0) && w.PairEvents(events) == 1 && events[0].started == 0,
				"D3b query refresh retains pending filter edit");
			Check(w.DestroyBody(b) && !w.SetCollisionFilter(b,1,1) && w.DestroyBody(a) && peer.DestroyBody(foreign),
				"D3b live filter teardown");
		}
		// A no-op filter sync must not reset sleeping state on every component tick.
		let sleeper = Ball(w,10);
		Check(w.Step(1.0f/60) && w.SleepOperation(sleeper,0) &&
			w.SetCollisionFilter(sleeper,1,uint32.MaxValue) && w.Step(1.0f/60) && w.SleepOperation(sleeper,2),
			"D3b unchanged filter preserves sleep");
		Console.WriteLine(sFailed == before ? "D3b live-filters RESULT PASS" : "D3b live-filters RESULT FAIL");
	}

	// Verify the expanded provider ABI through Beef's real CRepr types, not just C++ callers.
	/// Multiple colliders on one body: per-collider identity in queries/contacts,
	/// material, mass, filtering, sensor state and body-level compatibility.
	static void CompoundColliders(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D(), peer = provider.CreateWorld2D();
		Check(w != null && peer != null, "D3b compound worlds");
		defer { delete w; delete peer; }
		if (w == null || peer == null) return;
		Check(w.SetGravity(.Zero), "D3b compound gravity");
		PhysicsBodyDesc2D d = .(); d.halfExtents = .(0.5f,0.5f);
		PhysicsBodySettings2D config = .(); config.mass = 2;
		let compound = w.CreateConfiguredBody(d,.Zero,config);
		PhysicsColliderSettings2D extra = .(); extra.mass = 2;
		d.shape = .Circle; d.radius = 0.5f;
		let added = w.AddCollider(compound,d,.(2,0),extra,0);
		let foreign = peer.CreateConfiguredBody(d,.Zero,config);
		Check(compound != 0 && added == 1 && w.ColliderCount(compound) == 2 &&
			peer.ColliderCount(foreign) == 1 && w.ColliderCount(foreign) == -1,"D3b additional collider ABI");
		var invalid = extra; invalid.mass = 0;
		Check(w.AddCollider(compound,d,.(4,0),invalid,0) == -1 && w.AddCollider(compound,d,.(4,0),extra,float.NaN) == -1 &&
			w.AddCollider(0,d,.Zero,extra,0) == -1 && w.AddCollider(foreign,d,.(2,0),extra,0) == -1 &&
			w.ColliderCount(0) == -1 && w.ColliderCount(compound) == 2,"D3b invalid collider input leaves the body unchanged");
		PhysicsQueryHit2D hit = default;
		PhysicsQueryHit2D[4] hits = default;
		Check(w.RaycastHit(.(0,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) && hit.body == compound && hit.collider == 0 &&
			w.RaycastHit(.(2,10),.(0,-1),20,uint32.MaxValue,0,false,out hit) && hit.body == compound && hit.collider == 1,
			"D3b query hits identify the collider within a body");
		d.pose.position = .(1,0); d.radius = 3;
		Check(w.QueryShape(d,.Zero,0,uint32.MaxValue,0,true,hits) == 2 &&
			((hits[0].collider == 0 && hits[1].collider == 1) || (hits[0].collider == 1 && hits[1].collider == 0)) &&
			((hits[0].body == compound) && (hits[1].body == compound)),"D3b overlap reports one hit per collider");
		Check(w.SetColliderMass(compound,1,3) && !w.SetColliderMass(compound,2,3) && !w.SetColliderMass(compound,1,0) &&
			w.SetColliderFriction(compound,1,0.7f) && !w.SetColliderFriction(compound,1,-1) &&
			w.SetColliderRestitution(compound,1,0.2f) && w.SetColliderFrictionCombine(compound,1,.Maximum) &&
			w.SetColliderRestitutionCombine(compound,1,.Minimum) && !w.SetColliderFrictionCombine(compound,1,(.)4),
			"D3b per-collider material and mass ABI");
		Check(w.SetColliderFilter(compound,1,2,uint32.MaxValue) && w.SetColliderSensor(compound,1,true) &&
			!w.RaycastHit(.(2,10),.(0,-1),20,1,0,false,out hit) &&
			w.RaycastHit(.(2,10),.(0,-1),20,2,0,true,out hit) && hit.body == compound && hit.collider == 1,
			"D3b per-collider filtering and sensor state reach queries");
		Check(w.SetColliderFilter(compound,1,1,uint32.MaxValue) && w.SetColliderSensor(compound,1,false),
			"D3b restore per-collider state");
		// Per-collider mass is the body's total; impulses see the recomputed mass.
		d.motion = .Dynamic; d.shape = .Box; d.halfExtents = .(0.5f,0.5f); d.radius = 0.5f; d.pose.position = .(10,0);
		let mover = w.CreateConfiguredBody(d,.Zero,config);
		Check(w.AddCollider(mover,d,.(12,0),extra,0) == 1 && w.SetVelocity(mover,.()) &&
			w.Push(mover,1,.(8,0)), "D3b compound mass setup");
		PhysicsVelocity2D velocity = default;
		Check(w.GetVelocity(mover,out velocity) && Math.Abs(velocity.linear.x - 2) < 0.001f,"D3b collider masses sum");
		Check(w.SetColliderMass(mover,1,6) && w.SetVelocity(mover,.()) && w.Push(mover,1,.(8,0)) &&
			w.GetVelocity(mover,out velocity) && Math.Abs(velocity.linear.x - 1) < 0.001f,
			"D3b live per-collider mass recomputes the body total");
		// Contacts identify the collider on each side of a compound body pair.
		Check(w.SetGravity(.(0,-9.81f)),"D3b compound contact gravity");
		d.motion = .Dynamic; d.shape = .Circle; d.radius = 0.4f; d.pose.position = .(2,2);
		let ball = w.CreateConfiguredBody(d,.Zero,config);
		for (int i < 240) Check(w.Step(1.0f/60),"D3b compound contact step");
		PhysicsContact2D[8] contacts = default;
		let count = w.Contacts(contacts);
		bool found = false;
		for (int i < count)
		{
			let c = contacts[i];
			if (c.bodyA == compound && c.bodyB == ball && c.sensor == 0 && c.colliderA == 1) found = true;
			if (c.bodyB == compound && c.bodyA == ball && c.sensor == 0 && c.colliderB == 1) found = true;
		}
		Check(found,"D3b contacts identify the compound collider");
		// A settled pair may sleep; waking it refreshes the active-contact query.
		Check(w.SleepOperation(ball,1) && w.Step(1.0f/60) && w.PairTouching(compound,ball,false),
			"D3b compound body-pair touching spans its colliders");
		Check(w.DestroyBody(compound) && w.BodyStatus(compound) < 0 && w.ColliderCount(compound) == -1 &&
			w.Step(1.0f/60),"D3b compound teardown removes every collider");
		Console.WriteLine(sFailed == before ? "D3b compound-provider RESULT PASS" : "D3b compound-provider RESULT FAIL");
	}

	static void ProviderSurface(PhysicsBackend2D provider)
	{
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b create provider world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.Zero), "D3b provider gravity");
		PhysicsBodyDesc2D d = .(); d.motion = .Dynamic; d.shape = .Circle;
		PhysicsBodySettings2D config = .(); config.mass = 2; config.continuous = 1;
		let ball = w.CreateConfiguredBody(d, .Zero, config);
		Check(ball != 0 && (w.BodyStatus(ball) & 6) == 6, "D3b mass/CCD descriptor ABI");
		PhysicsVelocity2D v = default;
		Check(w.Push(ball, 1, .(4,0)) && w.GetVelocity(ball, out v) && Math.Abs(v.linear.x - 2) < 0.001f,
			"D3b impulse and velocity ABI");
		Check(w.SetVelocity(ball, .() { linear = .(3,0), angular = 1 }), "D3b velocity setter ABI");
		Check(w.Step(1.0f/60) && w.GetVelocity(ball, out v) && Math.Abs(v.angular - 1) < 0.001f,
			"D3b angular scalar ABI");
		Check(w.SleepOperation(ball, 0) && w.SleepOperation(ball, 2) && w.SleepOperation(ball, 1), "D3b sleep ABI");
		Check(w.SetMotion(ball, .Kinematic) && !w.Push(ball, 1, .(1,0)), "D3b kinematic force rejection");
		PhysicsPose2D target = .() { position = .(4,3), angle = 0.7f };
		PhysicsPose2D p = default;
		Check(w.SetKinematicTarget(ball, target) && w.Step(1.0f/60) && w.GetPose(ball, out p) &&
			Math.Abs(p.position.x - 4) < 0.001f && Math.Abs(p.angle - 0.7f) < 0.001f, "D3b kinematic target ABI");
		Check(w.RaycastHit(.(4,6), .(0,-1), 10, uint32.MaxValue, 0, false, var hit) && hit.body == ball &&
			hit.normal.y > 0.9f, "D3b detailed ray ABI");
		PhysicsQueryHit2D[4] hits = default;
		d.pose = target; d.radius = 1;
		Check(w.QueryShape(d, .Zero, 0, uint32.MaxValue, 0, true, hits) == 1 && hits[0].body == ball,
			"D3b overlap buffer ABI");
		Check(w.SetMotion(ball, .Dynamic), "D3b restore dynamic");
		d.motion = .Static; d.sensor = 1;
		let trigger = w.CreateConfiguredBody(d, .Zero, config);
		Check(trigger != 0 && w.Step(1.0f/60), "D3b trigger creation");
		PhysicsContact2D[4] contacts = default;
		Check(w.Contacts(contacts) == 1 && contacts[0].sensor == 1 &&
			(contacts[0].bodyA == ball || contacts[0].bodyB == ball), "D3b typed contact buffer ABI");
		PhysicsDebugLine2D[128] lines = default;
		Check(w.DebugLines(1, lines) > 0, "D3b debug line buffer ABI");
		let joint = w.CreateJoint(ball, trigger, .Hinge, .Zero, .Zero, 1, 10, 1, false);
		Check(joint != 0 && w.DestroyJoint(joint) && !w.DestroyJoint(joint), "D3b joint ABI and stale rejection");
		Check(w.DestroyBody(trigger) && w.DestroyBody(ball) && w.BodyStatus(ball) == -1, "D3b body teardown ABI");
		Console.WriteLine("D3b provider ABI checks executed (ECS/ownership/persistence gates remain separate).");
	}

	static void JointControls(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b joint control world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.Zero), "D3b joint control gravity");
		for (int kind = 1; kind <= 2; kind++)
		{
			PhysicsBodyDesc2D d = .();
			let anchor = w.CreateBody(d);
			d.motion = .Dynamic;
			let moving = w.CreateBody(d);
			let joint = w.CreateJoint(anchor, moving, (PhysicsJointKind2D)kind, .Zero, .Zero, 0, 0, 0, false);
			PhysicsJointControls2D c = .() { limitEnabled = 1, motorEnabled = 1, minimum = -0.3f,
				maximum = 0.4f, targetVelocity = 2, damping = 20, maxForce = 100 };
			Check(joint != 0 && w.ConfigureJoint(joint, c) == .None, "D3b live joint control descriptor ABI");
			for (int i < 120) Check(w.Step(1.0f/60), "D3b joint control step");
			PhysicsPose2D p = default;
			Check(w.GetPose(moving, out p) && Math.Abs((kind == 1 ? p.angle : p.position.x)-0.4f) < 0.02f,
				"D3b hinge/slider upper limit and velocity motor");
			Check(!w.PairTouching(anchor, moving, false), "D3b joint controls preserve contact exclusion");
			c.targetVelocity = -2;
			Check(w.ConfigureJoint(joint, c) == .None, "D3b reverse joint motor");
			for (int i < 120) Check(w.Step(1.0f/60), "D3b reverse joint step");
			Check(w.GetPose(moving, out p) && Math.Abs((kind == 1 ? p.angle : p.position.x)+0.3f) < 0.02f,
				"D3b hinge/slider lower limit");
			c.targetPosition = 0.1f; c.targetVelocity = 0; c.stiffness = 50; c.damping = 10;
			Check(w.SleepOperation(moving, 0) && w.ConfigureJoint(joint, c) == .None, "D3b edit sleeping joint motor");
			Check(w.Step(1.0f/60) && !w.SleepOperation(moving, 2), "D3b joint edit wakes at next solve");
			for (int i < 239) Check(w.Step(1.0f/60), "D3b position motor step");
			Check(w.GetPose(moving, out p) && Math.Abs((kind == 1 ? p.angle : p.position.x)-0.1f) < 0.02f,
				"D3b hinge/slider position motor");
			c.motorEnabled = 2;
			Check(w.ConfigureJoint(joint, c) == .InvalidSettings, "D3b typed invalid joint settings");
			Check(w.DestroyBody(moving) && w.ConfigureJoint(joint, c) == .InvalidJoint,
				"D3b typed stale joint error after body teardown");
			Check(w.DestroyBody(anchor), "D3b joint anchor teardown");
		}
		Console.WriteLine(sFailed == before ? "D3b joint-controls RESULT PASS" : "D3b joint-controls RESULT FAIL");
	}

	static void FixedFrames(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b fixed frame world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.(0,-9.81f)), "D3b fixed frame gravity");
		PhysicsBodyDesc2D d = .();
		d.pose.position = .(2,3);
		let anchor = w.CreateBody(d);
		d.motion = .Dynamic; d.pose.position = .(3,3); d.pose.angle = Math.PI_f/2;
		let moving = w.CreateBody(d);
		PhysicsPose2D fa = .() { position = .(1,0), angle = Math.PI_f/2 };
		PhysicsPose2D fb = default;
		let joint = w.CreateFixedJoint(anchor, moving, fa, fb, false);
		Check(joint != 0, "D3b independent fixed local frames ABI");
		PhysicsPose2D p = default;
		Check(w.GetPose(moving, out p) && p.position.x == 3 && p.position.y == 3 &&
			Math.Abs(p.angle-Math.PI_f/2) < 0.0001f, "D3b fixed frame creation preserves input pose");
		Check(w.Push(moving, 1, .(1,2)) && w.Push(moving, 3, .(1,0)), "D3b fixed frame impulses");
		for (int i < 120) Check(w.Step(1.0f/60), "D3b fixed frame constrained step");
		Check(w.GetPose(moving, out p) && Math.Abs(p.position.x-3) < 0.003f &&
			Math.Abs(p.position.y-3) < 0.003f && Math.Abs(p.angle-Math.PI_f/2) < 0.003f,
			"D3b fixed local frames retain relative pose under gravity and impulses");
		Check(w.SetMotion(anchor, .Kinematic), "D3b fixed frame carrier transition");
		for (int i = 1; i <= 120; i++)
		{
			PhysicsPose2D target = .() { position = .(2+i*0.002f,3), angle = i*0.001f };
			Check(w.SetKinematicTarget(anchor, target) && w.Step(1.0f/60), "D3b fixed frame carrier target");
		}
		PhysicsPose2D carrier = default;
		Check(w.GetPose(anchor, out carrier) && w.GetPose(moving, out p) &&
			Math.Abs(p.position.x-carrier.position.x-Math.Cos(carrier.angle)) < 0.003f &&
			Math.Abs(p.position.y-carrier.position.y-Math.Sin(carrier.angle)) < 0.003f &&
			Math.Abs(p.angle-carrier.angle-Math.PI_f/2) < 0.003f,
			"D3b fixed relative pose follows rotating kinematic anchor");
		Check(w.CreateFixedJoint(anchor, moving, .() { angle = float.NaN }, fb, false) == 0,
			"D3b fixed invalid frame rejection");
		Check(w.DebugLines(8, .()) > 0 && !w.PairTouching(anchor, moving, false),
			"D3b fixed frame debug and contact exclusion");
		Check(w.ConfigureJoint(joint, .()) == .UnsupportedKind, "D3b fixed motor rejection");
		Check(w.DestroyBody(moving) && !w.DestroyJoint(joint) && w.DestroyBody(anchor),
			"D3b fixed frame endpoint teardown");
		Console.WriteLine(sFailed == before ? "D3b fixed-frames RESULT PASS" : "D3b fixed-frames RESULT FAIL");
	}

	static void SliderAxes(PhysicsBackend2D provider)
	{
		let before = sFailed;
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b slider axis world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.Zero), "D3b slider axis gravity");
		PhysicsBodyDesc2D d = .();
		let anchor = w.CreateBody(d);
		d.motion = .Dynamic; d.pose.angle = Math.PI_f/2;
		let moving = w.CreateBody(d);
		// A's local Y and rotated B's local X both point toward world +Y.
		let joint = w.CreateSliderJoint(anchor, moving, .Zero, .Zero, .(0,3), .(7,0), false);
		PhysicsJointControls2D c = .() { limitEnabled = 1, motorEnabled = 1, minimum = -0.3f,
			maximum = 0.4f, targetVelocity = 2, damping = 20, maxForce = 100 };
		Check(joint != 0 && w.ConfigureJoint(joint, c) == .None, "D3b slider axis ABI");
		for (int i < 120) Check(w.Step(1.0f/60), "D3b slider axis upper step");
		PhysicsPose2D p = default;
		Check(w.GetPose(moving, out p) && Math.Abs(p.position.y-0.4f) < 0.02f &&
			Math.Abs(p.position.x) < 0.002f && Math.Abs(p.angle-Math.PI_f/2) < 0.002f,
			"D3b independent local frames retain rotation and constrain world axis");
		c.targetVelocity = -2;
		Check(w.ConfigureJoint(joint, c) == .None, "D3b slider axis reverse motor");
		for (int i < 120) Check(w.Step(1.0f/60), "D3b slider axis lower step");
		Check(w.GetPose(moving, out p) && Math.Abs(p.position.y+0.3f) < 0.02f,
			"D3b slider axis signed lower limit");
		Check(w.CreateSliderJoint(anchor, moving, .Zero, .Zero, .Zero, .(1,0), false) == 0,
			"D3b slider axis zero direction refusal");
		Check(!w.PairTouching(anchor, moving, false), "D3b slider axis contact exclusion");
		Check(w.DestroyBody(moving) && !w.DestroyJoint(joint) && w.DestroyBody(anchor),
			"D3b slider axis teardown");
		Console.WriteLine(sFailed == before ? "D3b slider-axes RESULT PASS" : "D3b slider-axes RESULT FAIL");
	}

	static void MotionTransitions(PhysicsBackend2D provider)
	{
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b planar motion world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.Zero), "D3b planar motion gravity");
		for (int initial < 3)
		{
			PhysicsBodyDesc2D d = .(); d.motion = (PhysicsMotion)initial; d.shape = .Circle;
			d.pose.position = .(initial*10,0);
			PhysicsBodySettings2D settings = .(); settings.mass = 2;
			let body = w.CreateConfiguredBody(d,.Zero,settings);
			PhysicsVelocity2D v = default;
			PhysicsPose2D p = default;
			Check(body != 0 && w.SetMotion(body,.Dynamic) &&
				w.SetVelocity(body,.() { linear = .(3,4), angular = 2 }) &&
				w.Push(body,0,.(120,60)) && w.Push(body,2,.(12,0)), "D3b planar departing owner setup");
			Check(w.SetMotion(body,.Kinematic) && w.GetVelocity(body,out v) &&
				v.linear.Length < 0.001f && Math.Abs(v.angular) < 0.001f, "D3b planar departing owner velocity cleared");
			Check(w.Step(1.0f/60) && w.GetPose(body,out p) &&
				(p.position-d.pose.position).Length < 0.001f, "D3b planar transition holds current pose");
			let target = PhysicsPose2D() { position = .(initial*10+1,2), angle = 0.2f };
			Check(w.SetKinematicTarget(body,target) && w.Step(1.0f/60) &&
				w.GetVelocity(body,out v) && v.linear.x > 50, "D3b planar follower derives velocity");
			Check(w.SetMotion(body,.Dynamic) && w.Step(1.0f/60) && w.GetVelocity(body,out v) &&
				v.linear.Length < 0.001f && Math.Abs(v.angular) < 0.001f && w.GetPose(body,out p) &&
				(p.position-target.position).Length < 0.001f, "D3b planar follower velocity and pending force/torque cleared");
			Check(w.Push(body,1,.(4,0)) && w.GetVelocity(body,out v) && Math.Abs(v.linear.x-2) < 0.001f,
				"D3b planar transition retains mass");
			Check(w.SetMotion(body,.Kinematic) && w.SetKinematicTarget(body,d.pose) &&
				w.SetMotion(body,.Static) && w.SetMotion(body,.Kinematic) && w.Step(1.0f/60) &&
				w.GetPose(body,out p) && (p.position-target.position).Length < 0.001f,
				"D3b planar abandoned target cleared");
			Check(w.DestroyBody(body) && !w.SetMotion(body,.Dynamic), "D3b planar motion stale handle");
		}
		Console.WriteLine("D3b planar motion transition ABI checks executed (coordinator not installed).");
	}

	static void ProviderEvents(PhysicsBackend2D provider)
	{
		let w = provider.CreateWorld2D();
		Check(w != null, "D3b event world");
		if (w == null) return;
		defer delete w;
		Check(w.SetGravity(.Zero), "D3b event gravity");
		PhysicsPairEvent2D[4] events = default;
		Check(w.PairEvents(events) == 0, "D3b event buffer initially empty");
		PhysicsBodySettings2D settings = .(); settings.continuous = 1;
		PhysicsBodyDesc2D d = .(); d.halfExtents = .(0.1f,10); d.sensor = 1;
		let sensor = w.CreateConfiguredBody(d, .Zero, settings);
		d.motion = .Dynamic; d.shape = .Circle; d.radius = 0.2f; d.sensor = 0; d.pose.position = .(-3,0);
		let ball = w.CreateConfiguredBody(d, .Zero, settings);
		Check(sensor != 0 && ball != 0 && w.SetVelocity(ball, .() { linear = .(400,0) }), "D3b swept event setup");
		Check(w.Step(1.0f/60), "D3b swept event step");
		Check(w.PairEvents(events) == 2 && events[0].started == 1 && events[1].started == 0 &&
			events[0].sensor == 1 && events[1].sensor == 1 && events[0].removed == 0 &&
			events[0].bodyA == sensor && events[0].bodyB == ball, "D3b swept start/stop ABI");
		PhysicsContact2D[4] contacts = default;
		Check(w.Contacts(contacts) == 0 && !w.PairTouching(sensor, ball, true), "D3b swept events exist without endpoint overlap");
		Check(w.PrepareQueries() && w.RefreshContacts() && w.RefreshContacts() && w.PairEvents(events) == 2,
			"D3b refresh preserves sweep without duplicate events");
		Check(!w.Step(0) && w.PairEvents(events) == 2, "D3b invalid step preserves events");
		Check(w.Step(1.0f/60) && w.PairEvents(events) == 0, "D3b next tick replaces event buffer");
		Console.WriteLine("D3b swept pair-event ABI checks executed.");
	}

	public static int RunJointContract(PhysicsBackend2D provider)
	{
		let before = sFailed;
		JointControls(provider);
		SliderAxes(provider);
		FixedFrames(provider);
		return sFailed - before;
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0;
		ProjectConfig.EnsureLoaded();
		let saved = scope String(); ProjectConfig.Write(saved);
		defer { ProjectConfig.Parse(saved); PhysicsBackends.Override2D(""); }
		PhysicsBackends.Override2D("");
		Console.WriteLine(scope $"D3a provider {provider.Id}");
		ProjectConfig.SetPhysics2DBackend(provider.Id);
		Check(EngineDataVersionTest.Run() == 0, "D3b minimum-engine metadata gate");
		Check(ProjectMetadataTest.Run() == 0, "D3b transactional project metadata");
		Check(SceneMigrationsTest.Run() == 0, "D3b ordered document migrations");
		Check(SceneFormatTest.Run() == 0, "D3b shared scene/prefab format gate");
		Check(WorldSavePreflightTest.Run() == 0, "D3b streamed world save preflight");
		Check(PhysicsPoseTest.Run(provider) == 0, "D3b shared pose mathematics");
		Check(PhysicsPoseCoordinatorTest.Run() == 0, "D3b shared pose coordinator");
		Check(PhysicsColliderTransform2DTest.Run(provider) == 0, "D3b planar collider Transform preparation");
		Check(PhysicsMotionTest.Run() == 0, "D3b effective 3D body motion");
		Check(PhysicsStepTest.Run() == 0, "D3b split 3D fixed-step facade");
		Check(PhysicsStepMotionTest.Run() == 0, "D3b effective motion facade and pose acknowledgement");
		Check(PhysicsFollowerWakeTest.Run() == 0, "D3b Jolt changed follower peer activation");
		Check(PhysicsContactProbeTest.Run() == 0, "D3b Jolt endpoint contact probe");
		Check(PhysicsContactStreamTest.Run() == 0, "D3b Jolt ordered rigid pair stream");
		Check(PhysicsRigidContactsTest.Run() == 0, "D3b geometric rigid contact reconciliation");
		Check(PhysicsPointForce2DTest.Run(provider) == 0, "D3b world-space point actions");
		Check(PhysicsRayAll2DTest.Run(provider) == 0, "D3b all-hit planar rays");
		RunJointContract(provider);
		LiveSensor(provider);
		CombineRules(provider);
		LiveMaterials(provider);
		LiveContinuous(provider);
		LiveSleepPolicy(provider);
		LiveMass(provider);
		LiveRotationLock(provider);
		LiveDamping(provider);
		LiveGravityScale(provider);
		LiveFilters(provider);
		ProviderSurface(provider);
		CompoundColliders(provider);
		MotionTransitions(provider);
		ProviderEvents(provider);
		Check(PhysicsBackends.Find(provider.Id, .Three) == null, "provider is planar only");
		Check(PhysicsAuthoring2DTest.Run() == 0, "D3b authored planar ECS configuration");
		Check(PhysicsAuthoringGizmos2DTest.Run() == 0, "D5 planar authoring gizmos");
		Check(Scene2DAuthoringTest.Run() == 0, "D5b 2D template, picking and framing");
		Check(PhysicsColliderHandles2DTest.Run() == 0, "D5c 2D collider handle editing");
		Check(PhysicsPolygonColliders2DTest.Run() == 0, "D5d 2D polygon and edge-chain colliders");
		Check(PhysicsComposite2DTest.Run() == 0, "D5e 2D composite collider generation");
		Check(PhysicsDebug2DTest.Run() == 0, "D5f 2D physics debug visualization");
		Check(PlayableFixture2DTest.Run() == 0, "D5g playable 2D fixture and mixed prefab");
		Check(PhysicsBodyPreparation2DTest.Run(provider) == 0, "D3b authored body provider preparation");
		Check(PhysicsBodyCreation2DTest.Run() == 0, "D3b transactional planar body creation and assignment");
		Check(PhysicsBodyOwnership2DTest.Run() == 0, "D3b scene-owned planar body lifetime and recovery");
		Check(PhysicsJointPreparation2DTest.Run(provider) == 0, "D3b authored joint provider preparation");
		Check(PhysicsJointCreation2DTest.Run() == 0, "D3b transactional scoped joint creation");
		Check(PhysicsJointOwnership2DTest.Run() == 0, "D3b owned planar joint lifetime and recovery");
		Check(PhysicsJointResolution2DTest.Run() == 0, "D3b authored joint endpoint resolution");
		Check(PhysicsBodies2DTest.Run() == 0, "D3b ECS planar body identity");
		Check(PhysicsContacts2DTest.Run(provider) == 0, "D3b ECS contact-state conformance");
		Check(PhysicsCallbacks2DTest.Run() == 0, "D3c planar gameplay callbacks");
		let path = scope String(); path.AppendF("{}tallow-d3a-project.tconfig", Path.GetTempPath(.. scope .()));
		Check(ProjectConfig.Save(path), "save project provider to disk");
		defer File.Delete(path);
		let text = scope String();
		Check(File.ReadAllText(path, text) case .Ok, "read project config from disk");
		ProjectConfig.Parse(""); ProjectConfig.Parse(text);
		Check(ProjectConfig.Physics2DBackendId == provider.Id && PhysicsBackends.Selected2D == provider,
			"provider setting round-trip selects same provider");
		Check(ProjectConfig.Physics3DBackendId == "Jolt", "2D config leaves 3D selection alone");
		ProjectConfig.SetPhysics2DBackend("Missing2D");
		Check(PhysicsBackends.Selected2D == null && ProjectConfig.Physics2DBackendId == "Missing2D", "missing provider retained, no fallback");
		PhysicsBackends.Override2D(provider.Id);
		Check(PhysicsBackends.Selected2D == provider && ProjectConfig.Physics2DBackendId == "Missing2D", "CLI override does not rewrite project");
		PhysicsBackends.Override2D("");
		let unavailable = scope Scene(); unavailable.StartPlay();
		Check(unavailable.Physics2D == null && unavailable.Physics != null, "missing planar provider leaves 3D operational");
		unavailable.StopPlay();
		ProjectConfig.SetPhysics2DBackend("");
		Check(PhysicsBackends.Selected2D != null && PhysicsBackends.Selected2D.Id == "Rapier2D",
			"legacy empty provider uses Rapier2D as the planar default");
		ProjectConfig.SetPhysics2DBackend(provider.Id);

		let a = scope Scene(); let b = scope Scene();
		Check(a.Physics2D == null && b.Physics2D == null, "edit scenes have no planar worlds");
		a.StartPlay(); b.StartPlay();
		Check(a.Physics2D != null && b.Physics2D != null && a.Physics2D != b.Physics2D, "independent worlds on play");
		if (a.Physics2D == null || b.Physics2D == null) return 1;
		Check(a.Physics2D.BackendProvider == provider && a.Physics.BackendProvider.Id == "Jolt", "each scene has selected 2D and 3D providers");
		PhysicsBodyDesc2D d = .();
		d.pose.position = .(0,-0.5f); d.halfExtents = .(5,0.5f);
		let floor = a.Physics2D.CreateBody(d);
		d.pose.position = .(0,1.5f); d.halfExtents = .(1,0.1f); d.sensor = 1;
		let trigger = a.Physics2D.CreateBody(d);
		let ball = Ball(a.Physics2D,3);
		let peer = Ball(b.Physics2D,7);
		Check(floor != 0 && trigger != 0 && ball != 0 && peer != 0, "create bodies through planar contract");
		Check(b.Physics2D.SetGravity(.Zero), "independent gravity");
		Check(!b.Physics2D.GetPose(ball, var wrongPose) && !b.Physics2D.DestroyBody(ball), "cross-world handles rejected");
		Check(a.Physics2D.PrepareQueries() && !a.Physics2D.RefreshContacts(), "queries before solve preserve insertion flags; early contact refresh refused");
		bool touched = false; int enters = 0, exits = 0;
		for (int tick = 0; tick < 240; tick++)
		{
			a.FixedUpdate(); b.FixedUpdate();
			let overlap = a.Physics2D.PairTouching(ball,trigger,true);
			if (overlap && !touched) enters++;
			if (!overlap && touched) exits++;
			touched = overlap;
			if (tick == 29)
			{
				Check(a.Physics2D.GetPose(ball, var pose) && pose.position.y < 2.0f && pose.position.y > 1.5f, "falling in fixed-step scene at tick 30");
				Console.WriteLine(scope $"D3a tick30 y={pose.position.y:F6}");
			}
		}
		Check(a.Physics2D.GetPose(ball, var finalPose) && Math.Abs(finalPose.position.y - 0.25f) < 0.05f, "settled on planar floor");
		Check(a.Physics2D.PairTouching(ball,floor,false) && enters == 1 && exits == 1, "floor contact and one trigger enter/exit");
		Check(b.Physics2D.GetPose(peer, var peerPose) && Math.Abs(peerPose.position.y - 7) < 0.0001f, "other scene remains stationary");
		Check(a.Physics2D.Raycast(.(0,4), .(0,-1), 20, var distance) == ball && distance > 3.4f && distance < 3.6f, "planar ray ignores trigger");
		Check(a.Physics2D.RefreshContacts(), "post-solve contact refresh");
		Console.WriteLine(scope $"D3a tick240 y={finalPose.position.y:F6} enter={enters} exit={exits} peerY={peerPose.position.y:F6}");

		// Late insertion must survive a pre-solve query and fail unsafe full refresh explicitly.
		let late = Ball(a.Physics2D,4);
		Check(a.Physics2D.PrepareQueries() && !a.Physics2D.RefreshContacts(), "late insertion query safe; full refresh guarded");
		for (int tick = 0; tick < 30; tick++) a.FixedUpdate();
		Check(a.Physics2D.GetPose(late, var latePose) && latePose.position.y < 3, "late body falls after query refresh");
		Check(a.Physics2D.DestroyBody(late) && !a.Physics2D.GetPose(late, var gone) && !a.Physics2D.DestroyBody(late), "destroyed body handle rejected");
		a.StopPlay(); a.StopPlay();
		Check(a.Physics2D == null && b.Physics2D.GetPose(peer, var stillThere), "stop disposes one world only");
		a.StartPlay();
		Check(!a.Physics2D.GetPose(ball, var stale), "restart rejects previous run handles");
		let beforeLoad = Ball(a.Physics2D,3);
		let scenePath = scope String(path); scenePath.Append(".tscene");
		Check(File.WriteAllText(scenePath, "scene \"D3a reload\"\n") case .Ok, "write load fixture");
		defer File.Delete(scenePath);
		SceneManager.Load(scenePath);
		Check(SceneManager.ApplyPending(a) && a.IsPlaying && a.Physics2D != null, "scene transition starts a fresh planar world");
		Check(a.Name == "D3a reload", "scene transition read the fixture");
		Check(!a.Physics2D.GetPose(beforeLoad, var unloaded) && b.Physics2D.GetPose(peer, var independent), "load disposes old world and preserves other scene");
		a.Clear();
		Check(a.IsPlaying && a.Physics2D != null, "clear while playing recreates an empty world");
		Check(a.Physics2D.Raycast(.(0,4), .(0,-1), 20, var emptyDistance) == 0, "recreated world is empty");
		// Destruction while playing exercises scene-unload disposal; repeat to expose leaks/stale worlds.
		for (int i = 0; i < 20; i++)
		{
			let reload = scope Scene(); reload.StartPlay();
			Check(Ball(reload.Physics2D,3) != 0, "scene reload body"); reload.FixedUpdate();
		}
		a.StopPlay(); b.StopPlay();
		// A project setting change takes effect on the same scene's next Play.
		StringView nextId = provider.Id == "Rapier2D" ? "Stampede2D" : "Rapier2D";
		let nextProvider = PhysicsBackends.Find(nextId, .Two);
		let restarted = scope Scene();
		restarted.StartPlay();
		let original3D = restarted.Physics.BackendProvider;
		ProjectConfig.SetPhysics2DBackend(nextId);
		Check(nextProvider != null && restarted.Physics2D?.BackendProvider == provider,
			"changing project provider leaves the current play session on its original provider");
		restarted.StopPlay();
		restarted.StartPlay();
		Check(nextProvider != null && restarted.Physics2D?.BackendProvider == nextProvider &&
			restarted.Physics.BackendProvider == original3D, "restarting play uses the new 2D provider and the same 3D provider");
		restarted.StopPlay();
		ProjectConfig.SetPhysics2DBackend(provider.Id);
		Console.WriteLine(sFailed == 0 ? "D3a RESULT PASS" : scope $"D3a RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
