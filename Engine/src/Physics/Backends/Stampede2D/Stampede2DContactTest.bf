using System;
using Stampede2D.Collision;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	public static class ContactTest
	{
		const float Dt = 1.0f / 60;
		static int sPassed, sFailed;

		public static int Run()
		{
			sPassed = sFailed = 0;
			Lifecycle();
			SleepAndImpulse();
			CompoundAndDebug();
			Order();
			Console.WriteLine(scope $"Stampede2D contacts: {sPassed} passed, {sFailed} failed");
			return sFailed;
		}

		static void Check(bool ok, StringView name)
		{
			if (ok) sPassed++;
			else { sFailed++; Console.WriteLine(scope $"FAIL: {name}"); }
		}

		static PhysicsBodyDesc2D Box(PhysicsMotion motion, float x, float y = 0, bool sensor = false) =>
			.() { shape = .Box, motion = motion, halfExtents = .(0.5f, 0.5f),
				pose = .() { position = .(x, y) }, sensor = sensor ? 1 : 0 };

		static void Lifecycle()
		{
			let w = Stampede2DPhysicsBackend.NewWorld(null);
			defer delete w;
			Check(!w.RefreshContacts() && w.Contacts(default) == 0 && w.PairEvents(default) == 0, "refresh refuses unstepped empty world");
			let floor = w.CreateBody(Box(.Static, 0));
			let mover = w.CreateBody(Box(.Kinematic, 3));
			Check(w.PrepareQueries() && !w.RefreshContacts() && w.Step(Dt) && w.RefreshContacts(), "first step enables refresh");
			PhysicsContactPeer2D[2] peers = .(.() { body = 66 }, .() { body = 77 });
			PhysicsPairEvent2D[8] events = default;
			PhysicsContact2D[2] contacts = .(default, .() { bodyA = 77 });
			PhysicsPose2D atContact = .() { position = .(0.75f, 0) };
			Check(w.SetPose(mover, atContact) && w.ProbeBodyContacts(mover, .(&peers[0], 1)) == 0 &&
				peers[0].body == 66 && peers[1].body == 77 && !w.PairTouching(mover, floor, false) &&
				w.PairEvents(default) == 0, "probe reads only the last detection and leaves output untouched");
			uint32[1] geometric = default;
			Check(w.mWorld.ProbeBodyContacts(mover, .(&geometric[0], 1)) == 1 && geometric[0] == floor,
				"native geometric probe sees the current pose without publishing");
			PhysicsPose2D pose = default;
			Check(w.RefreshContacts() && w.PairTouching(mover, floor, false) && !w.PairTouching(floor, floor, false) &&
				w.GetPose(mover, out pose) && pose.position == atContact.position, "static/kinematic refresh leaves poses intact");
			Check(w.ProbeBodyContacts(mover, .(&peers[0], 1)) == 1 && peers[0].body == floor && peers[1].body == 77,
				"probe reads refreshed contact and only writes the returned prefix");
			Check(w.Contacts(.(&contacts[0], 1)) == 1 && contacts[1].bodyA == 77 && contacts[0].bodyA == floor &&
				contacts[0].bodyB == mover && contacts[0].normal.x > 0.99f && contacts[0].impulse == 0,
				"refresh contact summary has canonical normal and no impulse");
			Check(w.PairEvents(.(&events[0], 1)) == 1 && events[0].bodyA == floor && events[0].bodyB == mover &&
				events[0].started == 1 && events[0].removed == 0 && w.RefreshContacts() && w.PairEvents(default) == 1,
				"one nonconsuming enter across repeated refresh");
			let oldPoint = contacts[0].point;
			Check(w.SetPose(mover, .() { position = .(0.65f, 0.2f) }) && w.RefreshContacts() &&
				w.Contacts(contacts) == 1 && contacts[0].point != oldPoint && w.PairEvents(default) == 1,
				"refresh updates the geometry of a stay without appending a transition");
			let spare = w.CreateBody(Box(.Static, 100));
			Check(spare != 0 && w.PrepareQueries() && !w.RefreshContacts() && w.PairEvents(default) == 1,
				"query preparation preserves enter and pending insertion");
			Check(w.Step(Dt) && w.PairEvents(default) == 0 && w.Contacts(default) == 1, "stay has no new event");
			Check(w.SetPose(mover, .() { position = .(3, 0) }), "move contact peer clear of floor");
			Check(w.mWorld.ProbeBodyContacts(mover, geometric) == 0 && w.ProbeBodyContacts(mover, peers) == 1,
				"geometric probe sees separation while provider probe retains last detection");
			Check(w.RefreshContacts() && w.ProbeBodyContacts(mover, peers) == 0 &&
				w.Contacts(default) == 0 && w.PairEvents(events) == 1 &&
				events[0].started == 0 && events[0].removed == 0, "separation exits and clears endpoint");
			Check(w.SetPose(mover, atContact) && w.RefreshContacts() && w.DestroyBody(mover) &&
				w.PrepareQueries() && w.PairEvents(default) == 2 && !w.PairTouching(floor, mover, false) &&
				w.Contacts(default) == 0 && w.ProbeBodyContacts(mover, peers) == -1, "removal preserves published events and invalidates handles");
			Check(w.RefreshContacts() && w.PairEvents(events) == 3 && events[2].bodyB == mover &&
				events[2].started == 0 && events[2].removed == 1, "refresh appends one removed stop");
			let other = Stampede2DPhysicsBackend.NewWorld(null);
			defer delete other;
			let foreign = other.CreateBody(Box(.Dynamic, 0));
			Check(w.ProbeBodyContacts(foreign, peers) == -1 && !w.PairTouching(floor, foreign, false) &&
				w.ProbeBodyContacts(0, peers) == -1, "probe and touching reject foreign and zero handles");
		}

		static void SleepAndImpulse()
		{
			let w = Stampede2DPhysicsBackend.NewWorld(null);
			defer delete w;
			let removed = w.CreateBody(Box(.Static, 99));
			let floor = w.CreateBody(Box(.Static, 0));
			Check(w.DestroyBody(removed), "make a lower slot available for token order test");
			let crate = w.CreateBody(Box(.Dynamic, 0, 0.99f));
			PhysicsContact2D[2] contacts = default;
			Check(w.Step(Dt) && w.Contacts(contacts) == 1 && contacts[0].bodyA == floor &&
				contacts[0].bodyB == crate && contacts[0].normal.y > 0.99f, "solved normal follows ascending tokens across slot reuse");
			let points = new Contact2D[w.mWorld.Contacts(default(Span<Contact2D>))];
			defer delete points;
			w.mWorld.Contacts(points);
			float impulse = 0;
			for (let point in points) impulse += point.normalImpulse;
			Check(points.Count == 2 && impulse > 0 && Math.Abs(contacts[0].impulse - impulse) < 0.0001f,
				"two solved points contribute their normal impulse exactly once");
			Check(w.SleepOperation(crate, 0) && w.Step(Dt) && w.RefreshContacts() && w.SleepOperation(crate, 2) &&
				w.PairEvents(default) == 0 && w.PairTouching(floor, crate, false) && w.Contacts(contacts) == 1 &&
				contacts[0].impulse == 0, "sleeping solid stays without a fresh impulse or transition");
			PhysicsPairEvent2D[2] events = default;
			Check(w.SetSensor(floor, true) && w.RefreshContacts() && w.PairEvents(events) == 2 &&
				events[0].sensor == 0 && events[0].started == 0 && events[1].sensor == 1 && events[1].started == 1 &&
				w.Contacts(contacts) == 1 && contacts[0].sensor == 1 &&
				contacts[0].point == .Zero && contacts[0].normal == .Zero && contacts[0].impulse == 0 &&
				w.ProbeBodyContacts(crate, default) == 0, "sensor switch exits solid then enters sensor");
			Check(w.SleepOperation(crate, 0) && w.Step(Dt) && w.PairEvents(default) == 0 &&
				w.PairTouching(crate, floor, true) && w.Contacts(contacts) == 1, "sleeping sensor overlap stays");
			Check(w.SetCollisionFilter(floor, 2, 2) && w.PrepareQueries() && w.PairEvents(default) == 0 &&
				w.RefreshContacts() && w.PairEvents(events) == 1 && events[0].sensor == 1 &&
				events[0].started == 0 && events[0].removed == 0 && w.Contacts(default) == 0, "static filter edit reconciles sleeping sensor exit");
			Check(w.SleepOperation(crate, 0) && w.SetCollisionFilter(floor, 1, uint32.MaxValue) &&
				w.RefreshContacts() && w.PairEvents(events) == 2 && events[1].sensor == 1 && events[1].started == 1,
				"static filter edit finds a newly eligible sleeping sensor peer");
			Check(w.SetPose(floor, .() { position = .(3, 0) }) && w.RefreshContacts() &&
				w.SleepOperation(crate, 0) && w.SetPose(floor, default) && w.RefreshContacts() &&
				w.PairTouching(floor, crate, true), "moving a static sensor onto a sleeping body detects the new overlap");
			let extra = w.CreateBody(Box(.Static, 0, 0.25f, sensor: true));
			Check(w.SleepOperation(crate, 0) && w.PrepareQueries() && !w.RefreshContacts() &&
				w.SleepOperation(crate, 2) && w.Step(Dt) && w.PairTouching(extra, crate, true) &&
				w.PairEvents(events) == 1 && events[0].started == 1 && events[0].sensor == 1,
				"static insertion detects a sleeping peer on step and preparation never wakes it");
		}

		static void CompoundAndDebug()
		{
			let w = Stampede2DPhysicsBackend.NewWorld(null);
			defer delete w;
			let compound = w.CreateBody(Box(.Kinematic, 0));
			let floor = w.CreateBody(Box(.Static, 0, -0.75f));
			let extra = Box(.Kinematic, 0);
			Check(w.AddCollider(compound, extra, .(0.1f, 0), .(), 0) == 1 &&
				w.AddCollider(compound, Box(.Kinematic, 0, sensor: true), .(0.2f, 0), .(), 0) == 2 &&
				w.Step(Dt) && w.PairEvents(default) == 3, "compound keeps one event per collider pair");
			PhysicsContact2D[4] contacts = default;
			PhysicsContactPeer2D[1] peers = default;
			Check(w.Contacts(contacts) == 3 && contacts[0].colliderA == 0 && contacts[1].colliderA == 1 &&
				contacts[2].colliderA == 2 && contacts[2].sensor == 1 && contacts[1].colliderB == 0 &&
				w.ProbeBodyContacts(floor, peers) == 1 && peers[0].body == compound, "contact sorting, collider mapping and deduped probe");
			PhysicsDebugLine2D[2] lines = .(default, .() { a = .(99, 99) });
			let solver = w.DebugLines(16, default);
			Check(w.DebugLines(1, default) == 16 && w.DebugLines(2, default) == 4 && solver > 0 &&
				w.DebugLines(19, .(&lines[0], 1)) == 20 + solver && lines[0].a != lines[0].b &&
				lines[1].a.x == 99 && w.DebugLines(128, lines) == -1, "debug modes report total and preserve unwritten suffix");
			let dynamicBody = w.CreateBody(Box(.Dynamic, 3));
			let joint = w.mWorld.CreateHingeJoint(w.Find(floor).id, w.Find(dynamicBody).id, .(0, 0), .(0, 0));
			Check(w.mWorld.IsJointValid(joint) && w.DebugLines(8, default) > 0, "debug joint mode maps independently");
			Check(!w.RefreshContacts() && w.Step(Dt), "later insertion resumes at step");
			let shape = w.Find(compound).colliders[1].shape;
			PhysicsPairEvent2D[2] events = default;
			Check(w.mWorld.RemoveShape(shape) && w.RefreshContacts() && w.Contacts(contacts) == 2 &&
				contacts[1].colliderA == 2 && w.PairEvents(events) == 1 &&
				events[0].bodyA == compound && events[0].bodyB == floor && events[0].removed == 1 &&
				events[0].started == 0 && w.PairTouching(compound, floor, false), "collider removal keeps sibling contacts and marks only its stop");
			let empty = w.CreateEmptyBody(Box(.Kinematic, 20), .());
			let target = w.CreateBody(Box(.Static, 20));
			uint32[1] geometric = default;
			Check(w.Step(Dt) && w.Contacts(default) == 2 && w.AddCollider(empty, extra, .Zero, .(), 0) == 1 &&
				w.PrepareQueries() && !w.RefreshContacts() && w.ProbeBodyContacts(empty, peers) == 0 &&
				w.mWorld.ProbeBodyContacts(empty, geometric) == 1 && geometric[0] == target &&
				w.Step(Dt) && w.ProbeBodyContacts(empty, peers) == 1 && peers[0].body == target &&
				w.PairTouching(empty, target, false) &&
				w.Contacts(contacts) == 3 && contacts[1].bodyA == empty && contacts[1].colliderA == 1,
				"added collider bypasses the hidden disc filter and participates after the next step");
		}

		static void Order()
		{
			let serial = scope Stampede2DPhysicsWorld(null, 0);
			let threaded = scope Stampede2DPhysicsWorld(null, 4);
			Check(serial.Configure() && threaded.Configure() &&
				serial.mWorld.WorkerCount == 0 && threaded.mWorld.WorkerCount == 4, "configure ST and MT worlds");
			let count = 48;
			uint32[48] sa = default, sb = default, ma = default, mb = default;
			for (int i < count)
			{
				let x = (float)i * 4;
				sa[i] = serial.CreateBody(Box(.Static, x, sensor: i % 2 == 0));
				ma[i] = threaded.CreateBody(Box(.Static, x, sensor: i % 2 == 0));
				sb[i] = serial.CreateBody(Box(.Kinematic, x + 0.5f));
				mb[i] = threaded.CreateBody(Box(.Kinematic, x + 0.5f));
			}
			Check(serial.Step(Dt) && threaded.Step(Dt), "ST and MT contact solve");
			for (int i = 0; i < count; i += 3)
			{
				serial.SetPose(sb[i], .() { position = .((float)i * 4 + 1.5f, 0) });
				threaded.SetPose(mb[i], .() { position = .((float)i * 4 + 1.5f, 0) });
			}
			PhysicsPairEvent2D[64] st = default, mt = default;
			Check(serial.RefreshContacts() && threaded.RefreshContacts() &&
				serial.PairEvents(st) == 64 && threaded.PairEvents(mt) == 64, "ST and MT publish 48 enters plus 16 exits");
			bool same = true;
			for (int i < 64)
			{
				int pair = i < count ? i : (i - count) * 3;
				same &= st[i].bodyA == sa[pair] && st[i].bodyB == sb[pair] &&
					mt[i].bodyA == ma[pair] && mt[i].bodyB == mb[pair] &&
					st[i].sensor == mt[i].sensor && st[i].started == (i < count ? 1 : 0) &&
					mt[i].started == st[i].started && st[i].removed == 0 && mt[i].removed == 0;
			}
			Check(same, "ST and MT preserve transition order and append chronology");
		}
	}
}
