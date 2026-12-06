using System;
using Stampede2D;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	/// `--stampede2d-adapter-test`: lifecycle, geometry and live edits of the unregistered adapter.
	public static class AdapterTest
	{
		static int sFailed, sPassed;
		static void Check(bool ok, StringView what)
		{
			if (ok) sPassed++;
			else { sFailed++; Console.WriteLine(scope $"FAIL: {what}"); }
		}
		static bool Near(float a, float b, float tolerance = 0.001f) => Math.Abs(a - b) <= tolerance;

		static PhysicsBodyDesc2D Desc(PhysicsShape2D shape, PhysicsMotion motion = .Dynamic, float x = 0, float y = 0)
		{
			PhysicsBodyDesc2D d = .();
			d.shape = shape;
			d.motion = motion;
			d.pose.position = .(x, y);
			return d;
		}

		static PhysicsBodyDesc2D Points(PhysicsShape2D shape, params Vector2[] points)
		{
			var d = Desc(shape);
			d.points.count = (.)points.Count;
			for (int i < points.Count) d.points.points[i] = points[i];
			return d;
		}

		static float Mass(Stampede2DPhysicsWorld w, uint32 b) => w.mWorld.TryGetMass(w.Find(b).id, let m) ? m : -1;
		static float Inertia(Stampede2DPhysicsWorld w, uint32 b) => w.mWorld.TryGetInertia(w.Find(b).id, let i) ? i : -1;

		static void Bounds(Stampede2DPhysicsWorld w, uint32 b, float minX, float minY, float maxX, float maxY, StringView what)
		{
			let found = w.Find(b);
			if (found == null) { Check(false, what); return; }
			let aabb = w.mWorld.GetBodyAABB(found.id);
			Check(Near(aabb.min.x, minX, 0.02f) && Near(aabb.min.y, minY, 0.02f) &&
				Near(aabb.max.x, maxX, 0.02f) && Near(aabb.max.y, maxY, 0.02f), what);
		}

		public static int Run()
		{
			sFailed = sPassed = 0;
			let provider = PhysicsBackends.Find("Stampede2D", .Two) as Stampede2DPhysicsBackend;
			Check(provider != null && provider.Available && provider.Dimension == .Two &&
				provider.LibraryVersion.Contains(Stampede2D.Version.Text), "identity");
			if (provider == null)
				return 1;
			Geometry();
			Rejection(provider);
			Compound(provider);
			Lifetime(provider);
			Invalid(provider);
			PointForces(provider);
			Transitions(provider);
			Compounds(provider);
			Resting(provider);
			Continuous(provider);
			sFailed += QueryTest.Run(provider);
			sFailed += ContactTest.Run();
			sFailed += Physics2DTest.RunJointContract(provider);
			sFailed += JointTest.Run(provider);
			Console.WriteLine(scope $"Stampede2D adapter: {sPassed} passed, {sFailed} failed");
			return sFailed == 0 ? 0 : 1;
		}

		static void Geometry()
		{
			Vector2D com = default, v = default;
			PhysicsPose2D pose = default;
			BodyExtras extras = default;
			let w = Stampede2DPhysicsBackend.NewWorld(null);
			defer delete w;
			Check(!w.mWorld.useWorldBounds && w.mWorld.reportFixedPairs && w.mWorld.fixedOnlyAutomaticCcd &&
				w.mWorld.solverSettings.restitutionThreshold == 1 && w.mWorld.gravity.y == -9.81f, "world setup");

			var d = Desc(.Box, .Dynamic, 10, 0);
			d.halfExtents = .(1, 0.25f);
			PhysicsBodySettings2D s = .();
			s.mass = 3;
			let slab = w.CreateConfiguredBody(d, .(0, 0), s);
			Bounds(w, slab, 9, -0.25f, 11, 0.25f, "box full extents");
			Check(Near(Mass(w, slab), 3) && Near(Inertia(w, slab), 3 * (4 + 0.25f) / 12), "box mass/inertia");
			Check(w.mWorld.TryGetShapeDensity(w.Find(slab).colliders[0].shape, let density) && Near(density, 3), "density = mass/area");
			Check(w.mWorld.TryGetAngularDamping(w.Find(slab).id, let damping) && damping == 0, "angular damping default");

			d = Desc(.Capsule, .Static, 20, 0);
			d.halfExtents = .(9, 1);
			d.radius = 0.5f;
			Bounds(w, w.CreateBody(d), 19.5f, -1.5f, 20.5f, 1.5f, "capsule along +Y");

			d = Desc(.Box, .Static, 30, 0);
			d.halfExtents = .(1, 0.25f);
			d.pose.angle = Math.PI_f * 0.5f;
			let turned = w.CreateConfiguredBody(d, .(2, 0), .());
			Bounds(w, turned, 29.75f, 1, 30.25f, 3, "centre in body axes");
			Check(w.GetPose(turned, out pose) && Near(pose.position.x, 30) && Near(pose.angle, d.pose.angle), "pose");
			d.pose.angle = 0;
			Bounds(w, w.CreateConfiguredBody(d, .(0, 0), .(), Math.PI_f * 0.5f), 29.75f, -1, 30.25f, 1, "collider local angle");

			d = Desc(.Circle, .Kinematic, 40, 0);
			let circle = w.CreateBody(d);
			Bounds(w, circle, 39.5f, -0.5f, 40.5f, 0.5f, "circle radius");
			Check(w.mWorld.TryGetMotion(w.Find(circle).id, let motion) && motion == .Kinematic, "kinematic");

			var hull = Points(.Polygon, .(0, 0), .(2, 0), .(2, 2), .(0, 2), .(1, 1));
			s.mass = 8;
			let polygon = w.CreateConfiguredPolygonBody(hull, .(0, 0), s, 0);
			Bounds(w, polygon, 0, 0, 2, 2, "polygon hull");
			Check(Near(Mass(w, polygon), 8) && w.mWorld.TryGetCenterOfMass(w.Find(polygon).id, out com) &&
				Near(com.x, 1) && Near(com.y, 1), "hull mass/centre");

			PhysicsBodyDesc2D many = Desc(.Polygon, .Static, 50, 0);
			many.points.count = PhysicsPoints2D.Capacity;
			for (int i < many.points.count)
			{
				let a = Math.PI_f * 2 * i / many.points.count;
				many.points.points[i] = .(Math.Cos(a) * 2, Math.Sin(a) * 2);
			}
			Bounds(w, w.CreateConfiguredPolygonBody(many, .(0, 0), .(), 0), 48, -2, 52, 2, "64 point polygon");
			many.shape = .EdgeChain;
			Check(w.CreateConfiguredPolygonBody(many, .(0, 0), .(), 0) != 0, "64 point chain");

			var chain = Points(.EdgeChain, .(-1, 0), .(1, 0));
			chain.pose.position = .(60, 5);
			s.mass = 4;
			let moving = w.CreateConfiguredPolygonBody(chain, .(0, 1), s, Math.PI_f * 0.5f);
			Bounds(w, moving, 60, 5, 60, 7, "chain points transformed");
			Check(w.mWorld.TryGetBodyExtras(w.Find(moving).id, out extras) && extras.additionalMass == 4, "chain mass");
			Check(w.Step(1.0f / 60) && w.GetPose(moving, out pose) && pose.position.y < 5, "dynamic chain falls");
			w.mWorld.ApplyImpulse(w.Find(moving).id, .(8, 0));
			Check(w.mWorld.TryGetVelocity(w.Find(moving).id, out v) && Near(v.x, 2), "chain impulse uses its mass");
		}

		static void Rejection(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			Check(w.BackendProvider == provider, "provider");
			let good = w.CreateBody(Desc(.Circle, .Static));
			Check(w.Step(1.0f / 60), "step");
			let nan = float.NaN;
			let inf = float.PositiveInfinity;
			Check(!w.Step(0) && !w.Step(-1) && !w.Step(nan) && !w.Step(inf), "dt validation");
			Check(!w.SetGravity(.(nan, 0)) && !w.SetGravity(.(0, inf)) && w.mWorld.gravity.y == -9.81f &&
				w.SetGravity(.(1, 2)) && w.mWorld.gravity.x == 1, "gravity validation");

			var d = Desc(.Box);
			d.pose.position.x = nan;
			Check(w.CreateBody(d) == 0 && w.CreateEmptyBody(d, .()) == 0, "NaN pose");
			d = Desc(.Box); d.pose.angle = inf;
			Check(w.CreateBody(d) == 0, "infinite angle");
			d = Desc(.Box); d.motion = (.)3;
			Check(w.CreateBody(d) == 0 && w.CreateEmptyBody(d, .()) == 0, "motion range");
			d = Desc((.)9);
			Check(w.CreateBody(d) == 0, "shape range");
			d = Desc(.Box); d.halfExtents.x = 0;
			Check(w.CreateBody(d) == 0, "box extent");
			d = Desc(.Circle); d.radius = -1;
			Check(w.CreateBody(d) == 0, "radius");
			d = Desc(.Capsule); d.halfExtents.y = -1;
			Check(w.CreateBody(d) == 0, "capsule length");
			d = Desc(.Box); d.halfExtents = .(1e30f, 1e30f);
			Check(w.CreateBody(d) == 0, "area overflow");
			d = Desc(.Box); d.halfExtents = .(0.0003f, 0.0003f);
			Check(w.CreateConfiguredBody(d, .(0, 0), .(), 0.3f) == 0, "rotated sliver");
			d = Desc(.Box);
			Check(w.CreateConfiguredBody(d, .(nan, 0), .()) == 0 && w.CreateConfiguredBody(d, .(0, 0), .(), nan) == 0 &&
				w.CreateConfiguredBody(d, .(1e30f, 0), .()) == 0, "centre/angle");
			Check(w.CreateConfiguredPolygonBody(d, .(0, 0), .(), 0) == 0, "primitive on polygon path");
			Check(w.CreateBody(Points(.Polygon, .(0, 0), .(1, 0), .(0, 1))) == 0, "polygon on primitive path");

			for (int i < 7)
			{
				PhysicsBodySettings2D s = .();
				switch (i)
				{
				case 0: s.mass = 0;
				case 1: s.gravityScale = nan;
				case 2: s.linearDamping = -1;
				case 3: s.angularDamping = inf;
				case 4: s.friction = -1;
				case 5: s.restitution = 2;
				default: s.mass = nan;
				}
				Check(w.CreateConfiguredBody(d, .(0, 0), s) == 0 && w.CreateEmptyBody(d, s) == 0, scope $"settings {i}");
			}

			PhysicsBodyDesc2D[?] bad = .(Points(.Polygon, .(0, 0), .(1, 0)), Points(.Polygon, .(0, 0), .(1, 0), .(2, 0)),
				Points(.EdgeChain, .(0, 0)), Points(.EdgeChain, .(0, 0), .(nan, 0)), Points(.Polygon, .(0, 0), .(1, 0), .(0, 1)));
			bad[4].points.count = PhysicsPoints2D.Capacity + 1;
			for (int i < bad.Count)
				Check(w.CreateConfiguredPolygonBody(bad[i], .(0, 0), .(), 0) == 0 &&
					w.AddPolygonCollider(good, bad[i], .(0, 0), .(), 0) == -1, scope $"points {i}");

			PhysicsColliderSettings2D c = .();
			c.mass = -1;
			Check(w.AddCollider(good, d, .(0, 0), c, 0) == -1, "collider mass");
			c = .(); c.restitution = nan;
			Check(w.AddCollider(good, d, .(0, 0), c, 0) == -1, "collider restitution");
			var flag = d; flag.sensor = 2;
			Check(w.AddCollider(good, flag, .(0, 0), .(), 0) == -1 && w.CreateBody(flag) == 0, "sensor flag");
			d.halfExtents = .(0.0003f, 0.0003f);
			Check(w.AddCollider(good, d, .(0, 0), .(), 0.3f) == -1, "rotated sliver collider");
			d = Desc(.Box);
			c = .(); c.mass = float.MaxValue;
			let heavy = w.CreateBody(Desc(.Circle, .Static));
			Check(w.AddCollider(heavy, d, .(0, 0), c, 0) == 1 && w.AddCollider(heavy, d, .(0, 0), c, 0) == -1 &&
				w.ColliderCount(heavy) == 2 && w.DestroyBody(heavy) && w.Step(1.0f / 60), "total mass overflow");
			Check(!w.SetPose(good, .() { position = .(nan, 0) }), "pose validation");
			// Stampede refuses a refresh while any new body is pending, so this proves nothing leaked.
			Check(w.mBodies.Count == 1 && w.ColliderCount(good) == 1 && !w.mInsertPending && w.mWorld.RefreshContacts(), "no residue");
		}

		static void Compound(PhysicsBackend2D provider)
		{
			Vector2D com = default;
			BodyExtras extras = default;
			PhysicsPose2D fallen = default, moved = default;
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			let d = Desc(.Box);
			PhysicsBodySettings2D s = .();
			s.mass = 2;
			let b = w.CreateConfiguredBody(d, .(0, 0), s);
			PhysicsColliderSettings2D c = .();
			c.mass = 6;
			Check(w.AddCollider(b, Desc(.Circle), .(4, 0), c, 0) == 1 && w.ColliderCount(b) == 2 && Near(Mass(w, b), 8) &&
				w.mWorld.TryGetCenterOfMass(w.Find(b).id, out com) && Near(com.x, 3), "compound mass/centre");
			Check(w.AddPolygonCollider(b, Points(.EdgeChain, .(-1, 0), .(1, 0)), .(0, -2), c, 0) == 2 &&
				w.AddPolygonCollider(b, Points(.EdgeChain, .(-1, 0), .(1, 0)), .(0, 2), c, 0) == 3 &&
				w.mWorld.TryGetBodyExtras(w.Find(b).id, out extras) && extras.additionalMass == 12, "chain colliders add mass");
			var sensor = Desc(.Circle); sensor.sensor = 1;
			Check(w.AddCollider(b, sensor, .(0, 0), c, 0) == 4 && w.mWorld.IsShapeSensor(w.Find(b).colliders[4].shape), "sensor");
			for (int i < w.ColliderCount(b))
				Check(w.mWorld.GetColliderShape(w.Find(b).id, i) == w.Find(b).colliders[i].shape, "stable indices");

			s.mass = 3;
			var at = Desc(.Box, .Dynamic, 20, 0);
			let empty = w.CreateEmptyBody(at, s);
			Check(w.ColliderCount(empty) == 1 && w.Find(empty).colliders[0].reserved && Near(Mass(w, empty), 3) &&
				Near(Inertia(w, empty), 0.125f * 3), "empty body mass");
			var wall = Desc(.Box, .Static, 20, 0);
			let overlapping = w.CreateBody(wall);
			Stampede2D.RayHit[4] hits = default;
			Check(w.PrepareQueries() && w.mInsertPending &&
				w.mWorld.RaycastAll(.(18, 0), .(1, 0), 4, .(&hits[0], 4)) == 1 && hits[0].bodyToken == overlapping, "empty body unqueryable");
			Check(w.Step(1.0f / 60) && !w.mInsertPending && !w.mWorld.PairTouching(empty, overlapping, false) &&
				w.GetPose(empty, out fallen) && fallen.position.x == 20 && fallen.position.y < 0, "empty body touches nothing");
			Check(w.AddCollider(empty, Desc(.Box), .(0, 0), c, 0) == 1 && Near(Mass(w, empty), 9) && w.mInsertPending, "empty first added index");

			PhysicsColliderSettings2D none = .();
			none.membership = none.mask = 0;
			let ghost = w.CreateBody(Desc(.Circle, .Static, 100, 0));
			Check(w.AddCollider(ghost, Desc(.Circle), .(0, 5), none, 0) == 1 && w.PrepareQueries() &&
				w.mWorld.RaycastAll(.(98, 5), .(1, 0), 4, .(&hits[0], 4)) == 0, "zero filter means nothing");

			Check(w.SetPose(b, .() { position = .(1, 2), angle = 0.5f }) && w.GetPose(b, out moved) &&
				Near(moved.position.x, 1) && Near(moved.position.y, 2) && Near(moved.angle, 0.5f), "set pose");
		}

		static void Lifetime(PhysicsBackend2D provider)
		{
			PhysicsPose2D pose = default;
			let w = Stampede2DPhysicsBackend.NewWorld(provider), peer = Stampede2DPhysicsBackend.NewWorld(provider);
			let d = Desc(.Box);
			let a = w.CreateBody(d), b = w.CreateBody(d), foreign = peer.CreateBody(d);
			Check(a != 0 && b != 0 && foreign != 0 && a != foreign && b != foreign, "unique tokens");
			Check(!w.DestroyBody(foreign) && !w.DestroyBody(0) && w.ColliderCount(foreign) == -1 && !w.GetPose(foreign, out pose) &&
				!w.SetPose(foreign, pose) && w.AddCollider(foreign, d, .(0, 0), .(), 0) == -1 && peer.ColliderCount(foreign) == 1, "foreign world");
			let joint = w.mWorld.CreateHingeJoint(w.Find(a).id, w.Find(b).id, .(0, 0), .(0, 0));
			let id = w.Find(a).id;
			Check(w.mWorld.IsJointValid(joint), "joint");
			Check(w.DestroyBody(a) && !w.mWorld.IsBodyValid(id) && !w.mWorld.IsJointValid(joint) && !w.DestroyBody(a), "destroy cascades once");
			let reused = w.CreateBody(d);
			Check(reused != a && w.ColliderCount(a) == -1 && !w.GetPose(a, out pose) && pose.position.x == 0 &&
				w.ColliderCount(reused) == 1, "stale token after slot reuse");
			delete w;
			delete peer;

			// A new play session: nothing from the old one resolves.
			for (int i < 50)
			{
				let next = Stampede2DPhysicsBackend.NewWorld(provider);
				let body = next.CreateBody(d);
				Check(next.ColliderCount(b) == -1 && next.ColliderCount(reused) == -1 && body > reused &&
					next.Step(1.0f / 60) && next.DestroyBody(body) && !next.DestroyBody(body), "repeated disposal");
				delete next;
			}
		}

		const float Dt = 1.0f / 60;

		static PhysicsVelocity2D Velocity(Stampede2DPhysicsWorld w, uint32 b) => w.GetVelocity(b, let v) ? v : default;
		static PhysicsVelocity2D Moving(float x, float y, float angular = 0) => .() { linear = .(x, y), angular = angular };
		static bool Asleep(Stampede2DPhysicsWorld w, uint32 b) => w.SleepOperation(b, 2);

		static void Invalid(PhysicsBackend2D provider)
		{
			float nan = float.NaN, inf = float.PositiveInfinity;
			let w = Stampede2DPhysicsBackend.NewWorld(provider), peer = Stampede2DPhysicsBackend.NewWorld(provider);
			defer { delete w; delete peer; }
			let b = w.CreateBody(Desc(.Circle)), foreign = peer.CreateBody(Desc(.Circle));
			Check(w.SetVelocity(b, Moving(1, 2, 3)) && w.SleepOperation(b, 0), "sleep before rejections");
			uint32[3] stale = .(0, foreign, b + 100000);
			for (let h in stale)
				Check(!w.SetColliderMass(h, 0, 1) && !w.SetColliderFriction(h, 0, 1) && !w.SetColliderRestitution(h, 0, 1) &&
					!w.SetColliderFrictionCombine(h, 0, .Maximum) && !w.SetColliderRestitutionCombine(h, 0, .Maximum) &&
					!w.SetColliderFilter(h, 0, 1, 1) && !w.SetColliderSensor(h, 0, true) && !w.SetMass(h, 1) &&
					!w.SetGravityScale(h, 1) && !w.SetLinearDamping(h, 1) && !w.SetAngularDamping(h, 1) &&
					!w.SetContinuous(h, true) && !w.SetFreezeRotation(h, true) && !w.SetAllowSleep(h, false) &&
					!w.SetMotion(h, .Static) && w.BodyStatus(h) == -1 && !w.GetVelocity(h, ?) && !w.SetVelocity(h, default) &&
					!w.Push(h, 1, .(1, 0)) && !w.PushAtPoint(h, 1, .(1, 0), .(0, 0)) && !w.SleepOperation(h, 1) &&
					!w.WakeBody(h) && !w.SetKinematicTarget(h, default), "stale/foreign/zero handle");
			Check(!w.SetColliderMass(b, 1, 1) && !w.SetColliderFriction(b, 1, 1) && !w.SetColliderSensor(b, uint32.MaxValue, true), "bad index");
			Check(!w.SetMass(b, 0) && !w.SetMass(b, nan) && !w.SetMass(b, inf) && !w.SetFriction(b, -1) && !w.SetFriction(b, nan) &&
				!w.SetRestitution(b, 1.1f) && !w.SetRestitution(b, nan) && !w.SetFrictionCombine(b, (.)4) &&
				!w.SetRestitutionCombine(b, (.)(-1)) && !w.SetGravityScale(b, inf) && !w.SetLinearDamping(b, -1) &&
				!w.SetAngularDamping(b, nan) && !w.SetMotion(b, (.)7) && !w.SetVelocity(b, Moving(nan, 0)) &&
				!w.SetVelocity(b, Moving(0, 0, inf)) && !w.Push(b, 4, .(1, 0)) && !w.Push(b, 1, .(nan, 0)) &&
				!w.PushAtPoint(b, 1, .(0, 1e30f), .(1e30f, 0)) && !w.SleepOperation(b, 3) && !w.SetKinematicTarget(b, default), "invalid values");
			Check(Asleep(w, b) && Near(Mass(w, b), 1) && Velocity(w, b).linear.x == 0, "rejections change nothing");

			Check(w.SetMass(b, 1) && w.SetFriction(b, 0.5f) && w.SetRestitution(b, 0) && w.SetFrictionCombine(b, .Average) &&
				w.SetRestitutionCombine(b, .Average) && w.SetCollisionFilter(b, 1, uint32.MaxValue) && w.SetSensor(b, false) &&
				w.SetGravityScale(b, 1) && w.SetLinearDamping(b, 0) && w.SetAngularDamping(b, 0) && w.SetContinuous(b, false) &&
				w.SetFreezeRotation(b, false) && w.SetAllowSleep(b, true) && w.SetMotion(b, .Dynamic) && Asleep(w, b), "equal values keep sleep");
			Check(w.SetGravityScale(b, -2) && !Asleep(w, b) && w.SleepOperation(b, 0) && w.SetLinearDamping(b, 1) && !Asleep(w, b), "changes wake");
			Check(w.SleepOperation(b, 0) && w.SetContinuous(b, true) && !Asleep(w, b) && w.BodyStatus(b) == 6, "CCD wakes, status bits");
			Check(w.SleepOperation(b, 0) && w.BodyStatus(b) == 7 && w.SetFreezeRotation(b, true) && !Asleep(w, b), "lock wakes");
			Check(w.SleepOperation(b, 0) && w.SetAllowSleep(b, false) && !Asleep(w, b) && !w.SleepOperation(b, 0) &&
				w.SetAllowSleep(b, true) && w.SleepOperation(b, 0) && w.SleepOperation(b, 1) && !Asleep(w, b), "sleep policy");

			let fixedBody = w.CreateBody(Desc(.Box, .Static, 10, 0)), kinematic = w.CreateBody(Desc(.Box, .Kinematic, 20, 0));
			Check(w.BodyStatus(fixedBody) == 16 && w.BodyStatus(kinematic) == 8 && w.WakeBody(fixedBody) && w.WakeBody(kinematic), "static/kinematic status");
			uint32[2] still = .(fixedBody, kinematic);
			for (let h in still)
				Check(!w.SetVelocity(h, default) && !w.Push(h, 0, .(1, 0)) && !w.PushAtPoint(h, 1, .(1, 0), .(0, 0)) &&
					!w.SleepOperation(h, 2) && w.SetGravityScale(h, 2) && w.SetMass(h, 5) && w.GetVelocity(h, ?), "nondynamic");
			Check(!w.SetKinematicTarget(fixedBody, default) && !w.SetKinematicTarget(kinematic, .() { position = .(nan, 0) }), "target validation");
		}

		/// The PhysicsPointForce2DTest cases; the shared one runs once the adapter is a PhysicsWorld2D.
		static void PointForces(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider), reference = Stampede2DPhysicsBackend.NewWorld(provider);
			defer { delete w; delete reference; }
			w.SetGravity(.(0, 0)); reference.SetGravity(.(0, 0));
			var d = Desc(.Circle, .Dynamic, 3, 4);
			d.pose.angle = Math.PI_f / 2;
			PhysicsBodySettings2D s = .();
			s.mass = 2;
			let b = w.CreateConfiguredBody(d, .(2, 0), s), other = reference.CreateConfiguredBody(d, .(2, 0), s);
			bool Is(float x, float angular) => Near(Velocity(w, b).linear.x, x, 0.0002f) && Near(Velocity(w, b).angular, angular, 0.0002f);
			Check(w.PushAtPoint(b, 1, .(2, 0), .(3, 6)) && Is(1, 0), "impulse at rotated centre of mass");
			Check(w.SetVelocity(b, default) && w.PushAtPoint(b, 1, .(2, 0), .(3, 7)) && Is(1, -8), "lever arm");
			Check(w.SetMass(b, 4) && w.SetVelocity(b, default) && w.PushAtPoint(b, 1, .(2, 0), .(3, 7)) && Is(0.5f, -4), "live mass");
			Check(w.SetMass(b, 2) && w.SetVelocity(b, default) && w.PushAtPoint(b, 0, .(2, 0), .(3, 7)) &&
				reference.Push(other, 0, .(2, 0)) && reference.Push(other, 2, .(-2, 0)), "point force");
			Check(!w.PushAtPoint(b, 2, .(1, 2), .(3, 4)) && !w.PushAtPoint(b, 0, .(float.NaN, 0), .(3, 4)) &&
				!w.PushAtPoint(b, 1, .(1, 0), .(float.PositiveInfinity, 0)) && w.SetGravityScale(b, 1) && w.PrepareQueries(), "queued force kept");
			for (int tick < 5)
				Check(w.Step(Dt) && reference.Step(Dt) && Is(Dt, -8 * Dt) &&
					Near(Velocity(reference, other).linear.x, Dt, 0.0002f) && Near(Velocity(reference, other).angular, -8 * Dt, 0.0002f),
					"force and torque last one tick");
			Check(w.SetVelocity(b, default) && w.SleepOperation(b, 0) && !w.PushAtPoint(b, -1, default, default) && Asleep(w, b) &&
				w.PushAtPoint(b, 1, .(2, 0), .(3, 7)) && !Asleep(w, b), "point impulse wakes");
			Check(w.SetFreezeRotation(b, true) && Velocity(w, b).angular == 0 && w.PushAtPoint(b, 1, .(2, 0), .(3, 7)) &&
				w.Push(b, 3, .(5, 0)) && w.Push(b, 2, .(5, 0)) && w.SetVelocity(b, Moving(1, 0, 4)) && w.Step(Dt) && Is(1, 0), "angular lock");
			Check(w.SetFreezeRotation(b, false) && w.Step(Dt) && Is(1, 0) && w.Push(b, 3, .(1, 0)) && Velocity(w, b).angular > 0, "unlock keeps spin cleared");
		}

		static void Transitions(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			w.SetGravity(.(0, 0));
			PhysicsBodySettings2D s = .();
			s.mass = 3;
			let b = w.CreateConfiguredBody(Desc(.Box), .(0, 0), s), anchor = w.CreateBody(Desc(.Box, .Static, 0, 5));
			let joint = w.mWorld.CreateHingeJoint(w.Find(b).id, w.Find(anchor).id, .(0, 0), .(0, 0));
			let shape = w.Find(b).colliders[0].shape;
			Check(w.Step(Dt) && w.SetMotion(b, .Kinematic) && w.mInsertPending && w.BodyStatus(b) == 8, "to kinematic");
			Check(w.Step(Dt) && w.SetKinematicTarget(b, .() { position = .(1, 0) }) && w.Step(Dt) && Velocity(w, b).linear.x > 50, "target drives");
			Check(w.SetKinematicTarget(b, .() { position = .(9, 0) }) && w.SetMotion(b, .Dynamic) && Velocity(w, b).linear.x == 0 &&
				w.Push(b, 0, .(100, 0)) && w.Push(b, 2, .(100, 0)) && w.SetMotion(b, .Static) && w.SetMotion(b, .Dynamic) &&
				w.mWorld.IsJointValid(joint) && w.DestroyBody(anchor), "motion clears velocity");
			PhysicsPose2D before = default, after = default, held = default;
			Check(w.GetPose(b, out before) && w.Step(Dt) && w.GetPose(b, out after) && Near(after.position.x, before.position.x) &&
				Velocity(w, b).linear.x == 0 && Velocity(w, b).angular == 0, "forces and target cleared");
			Check(w.SetMotion(b, .Kinematic) && w.Step(Dt) && w.GetPose(b, out held) && Near(held.position.x, before.position.x) &&
				Near(Mass(w, b), 3) && w.Find(b).colliders[0].shape == shape && w.ColliderCount(b) == 1, "abandoned target, identity");
			// Joints with no dynamic end are the owner's to destroy.
			let c = w.CreateBody(Desc(.Box, .Dynamic, 30, 0)), e = w.CreateBody(Desc(.Box, .Dynamic, 32, 0));
			let kept = w.mWorld.CreateHingeJoint(w.Find(c).id, w.Find(e).id, .(1, 0), .(-1, 0));
			Check(w.SetMotion(c, .Static) && w.SetMotion(e, .Kinematic) && w.Step(Dt) && w.mWorld.IsJointValid(kept), "joint retained");
		}

		/// Mass as the solver sees it; TryGetMass leaves out the chains' additional mass.
		static float Total(Stampede2DPhysicsWorld w, uint32 b) =>
			w.SetVelocity(b, default) && w.Push(b, 1, .(1, 0)) ? 1 / Velocity(w, b).linear.x : -1;

		static void Compounds(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			PhysicsBodySettings2D s = .();
			s.mass = 2;
			let b = w.CreateConfiguredBody(Desc(.Box), .(0, 0), s);
			PhysicsColliderSettings2D c = .();
			c.mass = 6;
			Check(w.AddCollider(b, Desc(.Circle), .(4, 0), c, 0) == 1 &&
				w.AddPolygonCollider(b, Points(.EdgeChain, .(-1, 0), .(1, 0)), .(0, -2), c, 0) == 2, "compound");
			let found = w.Find(b);
			bool Density(int i, float expected) => w.mWorld.TryGetShapeDensity(found.colliders[i].shape, let d) && Near(d, expected);
			Check(w.SetMass(b, 4) && Near(Total(w, b), 16) && Density(0, 4) && Density(1, 6 / (Math.PI_f * 0.25f)), "SetMass is collider 0");
			BodyExtras extras = default;
			Check(w.SetColliderMass(b, 1, 3) && Near(Total(w, b), 13) && w.SetColliderMass(b, 2, 1) && Near(Total(w, b), 8) &&
				w.mWorld.TryGetBodyExtras(found.id, out extras) && extras.additionalMass == 1, "per-collider mass");
			Check(!w.SetColliderMass(b, 1, float.MaxValue) && !w.SetColliderMass(b, 2, -1) && Near(Total(w, b), 8), "atomic mass rejection");
			for (uint32 i < 3)
				Check(w.SetColliderFriction(b, i, 2) && w.SetColliderRestitution(b, i, 0.25f) && w.SetColliderFrictionCombine(b, i, .Maximum) &&
					w.SetColliderRestitutionCombine(b, i, .Multiply) && w.SetColliderFilter(b, i, 0x80000000, 0) &&
					w.SetColliderSensor(b, i, true) && w.mWorld.IsShapeSensor(found.colliders[(int)i].shape) &&
					w.SetColliderSensor(b, i, false), "every collider kind accepts edits");
			Check(w.SetFriction(b, 3) && w.SetSensor(b, true) && found.colliders[0].friction == 3 && found.colliders[1].friction == 2 &&
				!w.mWorld.IsShapeSensor(found.colliders[1].shape) && w.SetSensor(b, false), "body setters touch collider 0 only");

			// Zero membership and mask must mean "nothing", not the engine default.
			let ball = w.CreateBody(Desc(.Circle, .Static, 50, 0));
			Stampede2D.RayHit[4] hits = default;
			int Hits() => w.PrepareQueries() ? w.mWorld.RaycastAll(.(48, 0), .(1, 0), 4, .(&hits[0], 4)) : -1;
			Check(Hits() == 1 && w.SetCollisionFilter(ball, 0, 0) && Hits() == 0 && w.SetCollisionFilter(ball, 1, 1) && Hits() == 1, "live zero filter");

			s.mass = 3;
			let empty = w.CreateEmptyBody(Desc(.Box, .Dynamic, 50, 0), s);
			Check(w.SetCollisionFilter(empty, uint32.MaxValue, uint32.MaxValue) && w.SetSensor(empty, true) && w.SetFriction(empty, 1) &&
				w.SetColliderMass(empty, 0, 9) && Near(Mass(w, empty), 3) && !w.mWorld.IsShapeSensor(w.Find(empty).colliders[0].shape) &&
				Hits() == 1, "reserved slot stays inert");
			Check(w.SetMass(empty, 5) && Near(Mass(w, empty), 5) && Near(Inertia(w, empty), 0.125f * 5), "empty body SetMass");
		}

		static void Continuous(PhysicsBackend2D provider)
		{
			for (bool sensor in bool[2](false, true))
			{
				let w = Stampede2DPhysicsBackend.NewWorld(provider);
				defer delete w;
				w.SetGravity(.Zero);
				var bar = Desc(.Box);
				bar.halfExtents = .(2, 0.05f);
				var pin = Desc(.Circle, .Static, 0, 1.5f);
				pin.radius = 0.1f;
				let rotor = w.CreateBody(bar), target = w.CreateBody(pin);
				float turn = 2 * Math.PI_f;
				Check(rotor != 0 && target != 0 && w.SetSensor(target, sensor) &&
					w.SetVelocity(rotor, Moving(0, 0, turn / Dt)) && w.Step(Dt), "rotation-only CCD setup");
				w.mWorld.GetCcdDiagnostics(let impacts, let unresolved, let exhausted, let first);
				if (sensor)
				{
					PairEvent[2] events = default;
					PhysicsPose2D pose = default;
					Check(w.mWorld.PairEvents(events) == 2 && events[0].isSensor && events[0].started &&
						events[1].isSensor && !events[1].started && !w.mWorld.PairTouching(rotor, target, true) &&
						impacts == 0 && unresolved == 0 && !exhausted &&
						w.GetPose(rotor, out pose) && Near(pose.angle, turn, 0.0001f) &&
						Near(Velocity(w, rotor).angular, turn / Dt), "rotation-only sensor transit preserves motion");
					PhysicsPairEvent2D[2] published = default;
					Check(w.PairEvents(published) == 2 && published[0].bodyA == rotor && published[0].bodyB == target &&
						published[0].sensor == 1 && published[0].started == 1 && published[0].removed == 0 &&
						published[1].sensor == 1 && published[1].started == 0 && published[1].removed == 0 &&
						!w.PairTouching(rotor, target, true) && w.Contacts(default) == 0,
						"adapter forwards swept enter and exit without inventing endpoint contact");
				}
				else
					Check(impacts > 0 && !exhausted && Math.Abs(Velocity(w, rotor).angular) < turn / Dt &&
						Near((float)first * turn, (float)Math.Acos(0.15 / 1.5), 0.006f),
						"automatic rotation-only CCD hits fixed geometry at the expected angle");
			}

			for (bool bullet in bool[2](false, true))
			{
				let w = Stampede2DPhysicsBackend.NewWorld(provider);
				defer delete w;
				w.SetGravity(.Zero);
				var platform = Desc(.Box, .Kinematic, 0, -1);
				platform.halfExtents = .(2, 0.25f);
				var ball = Desc(.Circle);
				ball.radius = 0.1f;
				let lift = w.CreateBody(platform), passenger = w.CreateBody(ball);
				Check(lift != 0 && passenger != 0 && w.SetContinuous(passenger, bullet) &&
					w.SetKinematicTarget(lift, .() { position = .(0, 1) }) && w.Step(Dt), "target-driven CCD setup");
				w.mWorld.GetCcdDiagnostics(let impacts, let unresolved, let exhausted, ?);
				Check(w.GetPose(lift, let liftPose) && Near(liftPose.position.y, 1) &&
					Near(Velocity(w, lift).linear.y, 120) && unresolved == 0 && !exhausted,
					"kinematic target retains its path");
				Check(w.GetPose(passenger, let ballPose) && (bullet
					? impacts == 1 && ballPose.position.y > 1 && Velocity(w, passenger).linear.y > 100
					: impacts == 0 && Near(ballPose.position.y, 0) && Near(Velocity(w, passenger).linear.y, 0)),
					"moving target sweeps only against a dynamic bullet");
			}

			for (bool limited in bool[2](false, true))
			{
				let w = Stampede2DPhysicsBackend.NewWorld(provider);
				defer delete w;
				w.SetGravity(.(0, -12));
				PhysicsBodySettings2D elastic = .() { restitution = 1, friction = 0 };
				var wall = Desc(.Box, .Static, -0.55f);
				wall.halfExtents = .(0.05f, 2);
				let left = w.CreateConfiguredBody(wall, .Zero, elastic);
				wall.pose.position.x = 0.55f;
				let right = w.CreateConfiguredBody(wall, .Zero, elastic);
				var circle = Desc(.Circle);
				circle.radius = 0.1f;
				let ball = w.CreateConfiguredBody(circle, .Zero, elastic);
				float speed = limited ? 600 : 120;
				Check(left != 0 && right != 0 && ball != 0 && w.SetVelocity(ball, Moving(speed, 0)) &&
					w.Step(Dt), "multiple-impact CCD setup");
				w.mWorld.GetCcdDiagnostics(let impacts, let unresolved, let exhausted, let first);
				Check(impacts == (limited ? Stampede2D.PhysicsWorld.MaxCcdImpactsPerTick : 2) && unresolved == 0 &&
					exhausted == limited && Math.Abs(first * Dt - 0.4 / speed) <= 0.0101 / speed,
					"ricochet uses residual time and honors the CCD budget");
				Check(w.GetPose(ball, let pose) && Near(pose.position.x, limited ? -0.41f : 0.36f) &&
					Near(Velocity(w, ball).linear.x, speed) && Near(Velocity(w, ball).linear.y, -12 * Dt, 0.00001f),
					"ricochet preserves elastic speed and integrates gravity once");
			}
		}

		static void Resting(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			var ground = Desc(.Box, .Static);
			ground.halfExtents = .(10, 0.5f);
			let floor = w.CreateBody(ground), crate = w.CreateBody(Desc(.Box, .Dynamic, 0, 1));
			bool Settle()
			{
				for (int i < 240) w.Step(Dt);
				return Asleep(w, crate);
			}
			// Edits in the tick a contact starts keep its pending event.
			int Events() => w.mWorld.PairEvents(default(Span<Stampede2D.Collision.PairEvent>));
			for (int i < 240)
			{
				if (!w.Step(Dt) || Events() > 0) break;
			}
			Check(Events() == 1 && w.SetFriction(floor, 0.6f) && w.SetCollisionFilter(crate, 1, 1) && w.SetSensor(floor, true) &&
				w.SetSensor(floor, false) && w.SetMass(crate, 2) && w.SetMotion(crate, .Kinematic) && w.SetMotion(crate, .Dynamic) &&
				Events() == 1, "edits keep pair events");
			Check(w.SetFriction(floor, 0.5f), "restore friction");
			Check(Settle(), "box sleeps on floor");
			let events = Events();
			Check(w.SetFriction(floor, 0.5f) && w.SetSensor(floor, false) && Asleep(w, crate) && w.SetFriction(floor, 0.9f) &&
				!Asleep(w, crate) && Events() == events && w.mWorld.PairTouching(floor, crate, false), "material edit wakes peers only");
			Check(Settle() && w.SetRestitutionCombine(floor, .Maximum) && !Asleep(w, crate), "combine edit wakes peers");
			Check(Settle() && w.SetSensor(floor, true) && !Asleep(w, crate), "sensor edit wakes peers");
			for (int i < 30) w.Step(Dt);
			Check(w.GetPose(crate, let pose) && pose.position.y < 0.5f, "box falls through sensor");
			Check(w.SetSensor(floor, false) && w.SetPose(crate, .() { position = .(0, 1) }) && Settle() &&
				w.SetCollisionFilter(floor, 2, 2) && !Asleep(w, crate), "filter edit wakes peers");
		}
	}
}
