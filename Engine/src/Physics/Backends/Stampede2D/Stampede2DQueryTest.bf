using System;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	/// Query contract coverage while the adapter is still unregistered.
	public static class QueryTest
	{
		static int sFailed, sPassed;
		static void Check(bool ok, StringView what)
		{
			if (ok) sPassed++;
			else { sFailed++; Console.WriteLine(scope $"FAIL: Stampede2D query: {what}"); }
		}
		static bool Near(float a, float b, float tolerance = 0.0001f) => Math.Abs(a - b) <= tolerance;
		static PhysicsBodyDesc2D Desc(PhysicsShape2D shape, float x = 0, float y = 0)
		{
			PhysicsBodyDesc2D d = .(); d.shape = shape; d.pose.position = .(x, y); return d;
		}
		static uint32 Body(Stampede2DPhysicsWorld w, float x, PhysicsShape2D shape, PhysicsMotion motion,
			bool sensor, uint32 layer)
		{
			var d = Desc(shape, x); d.motion = motion; d.sensor = sensor ? 1 : 0;
			PhysicsBodySettings2D s = .(); s.gravityScale = 0; s.membership = layer; s.mask = 0;
			return w.CreateConfiguredBody(d, .Zero, s);
		}
		public static int Run(PhysicsBackend2D provider)
		{
			sFailed = sPassed = 0;
			Rays(provider);
			Shapes(provider);
			ShapeOrdering(provider);
			Debug(provider);
			Console.WriteLine(scope $"Stampede2D queries: {sPassed} passed, {sFailed} failed");
			return sFailed;
		}

		// Mirrors PhysicsRayAll2DTest including its geometry tolerance and caller-buffer contract.
		static void Rays(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider), other = Stampede2DPhysicsBackend.NewWorld(provider);
			defer { delete w; delete other; }
			Check(w.SetGravity(.Zero), "zero gravity");
			let far = Body(w, 7, .Capsule, .Dynamic, false, 0x80000000);
			let sensor = Body(w, 4, .Circle, .Kinematic, true, 2);
			let first = Body(w, 2, .Box, .Static, false, 1), tied = Body(w, 2, .Box, .Static, false, 1);
			let foreign = Body(other, 1, .Box, .Static, false, 1);
			PhysicsQueryHit2D[6] hits = default;
			Check(w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, default) == 4, "ray count only");
			Check(w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, .(&hits[1],1)) == 4 &&
				hits[1].body == first && hits[0].body == 0 && hits[2].body == 0, "ray bounded prefix");
			Check(w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, hits) == 4 &&
				hits[0].body == first && hits[1].body == tied && hits[2].body == sensor && hits[3].body == far,
				"ray order and equal-distance ties");
			for (int i < 4)
			{
				let distance = i < 2 ? 1.5f : i == 2 ? 3.5f : 6.5f;
				Check(Near(hits[i].distance, distance) && Near(hits[i].point.x, distance) &&
					Near(hits[i].point.y, 0) && Near(hits[i].normal.x, -1) && Near(hits[i].normal.y, 0) &&
					hits[i].collider == 0, "ray geometry");
			}
			Check(w.RaycastAll(.Zero, .(1,0), 10, 1, 0, true, hits) == 2 &&
				w.RaycastAll(.Zero, .(1,0), 10, 0x80000000, 0, true, hits) == 1 && hits[0].body == far &&
				w.RaycastAll(.Zero, .(1,0), 10, 0, 0, true, hits) == 0, "membership ignores physical masks");
			Check(w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, first, true, hits) == 3 && hits[0].body == tied &&
				w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, false, hits) == 3 && hits[2].body == far,
				"ray exclude/sensors");
			Check(other.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, hits) == 1 && hits[0].body == foreign,
				"world isolation");
			PhysicsQueryHit2D interior = default;
			float missDistance = 0;
			Check(w.RaycastAll(.Zero, .(1,0), 1.5f, 1, 0, true, hits) == 2 &&
				w.RaycastHit(.(2,0), .(1,0), 1, 1, 0, true, out interior) && interior.distance == 0,
				"ray endpoint and solid interior");
			Check(w.Raycast(.Zero, .(1,0), 10, let distance) == first && Near(distance, 1.5f) &&
				w.Raycast(.(30,0), .(1,0), 10, out missDistance) == 0 && missDistance == 0, "legacy closest/miss");
			hits[0].body = 123;
			Check(w.RaycastAll(.Zero, .Zero, 10, 1, 0, true, hits) == -1 && hits[0].body == 123 &&
				w.RaycastAll(.Zero, .(2,0), 10, 1, 0, true, hits) == -1 && hits[0].body == 123 &&
				w.RaycastAll(.Zero, .(1,0), 0, 1, 0, true, hits) == -1 && hits[0].body == 123 &&
				w.RaycastAll(.Zero, .(1,0), 10, 1, foreign, true, hits) == -1 && hits[0].body == 123 &&
				w.RaycastAll(.(float.MaxValue,0), .(1,0), float.MaxValue, 1, 0, true, hits) == -1 &&
				hits[0].body == 123 && w.RaycastAll(.Zero, .(float.NaN,0), 10, 1, 0, true, hits) == -1 &&
				hits[0].body == 123, "invalid rays preserve output");
			Check(!w.RaycastHit(.Zero, .Zero, 10, 1, 0, true, let invalid) && invalid.body == 0 &&
				invalid.distance == 0 && invalid.point == .Zero && invalid.normal == .Zero && invalid.collider == 0,
				"invalid closest zeroes hit");
			Check(w.SetPose(far, .() { position = .(3,0) }) &&
				w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, hits) == 4 && hits[2].body == far &&
				w.SetCollisionFilter(first, 8, 0) && w.RaycastAll(.Zero, .(1,0), 10, 1, 0, true, hits) == 1 &&
				hits[0].body == tied && w.SetSensor(sensor, false) &&
				w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, false, hits) == 4, "immediate live edits");
			Check(w.Step(1.0f/60) && w.SleepOperation(far, 0), "ray sleep setup");
			let events = w.mWorld.PairEvents(default);
			Check(w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, hits) == 4 &&
				w.SleepOperation(far, 2) && w.mWorld.PairEvents(default) == events, "rays preserve sleep/events");
			Check(w.DestroyBody(first) && w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, hits) == 3 &&
				w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, first, true, hits) == -1, "destroy and stale exclude");
			Check(w.DestroyBody(tied) && w.DestroyBody(sensor) && w.DestroyBody(far) &&
				w.RaycastAll(.Zero, .(1,0), 10, uint32.MaxValue, 0, true, default) == 0, "empty ray query");
		}

		static void Shapes(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider), other = Stampede2DPhysicsBackend.NewWorld(provider);
			defer { delete w; delete other; }
			var d = Desc(.Box, 10, 3); d.pose.angle = Math.PI_f * 0.5f; d.halfExtents = .(0.5f, 0.25f);
			let compound = w.CreateBody(d);
			var extra = Desc(.Box); extra.halfExtents = .(1,0.25f);
			PhysicsColliderSettings2D s = .(); s.membership = 2; s.mask = 0;
			Check(w.AddCollider(compound, extra, .(2,0), s, Math.PI_f * 0.5f) == 1, "rotated offset compound");
			PhysicsQueryHit2D[5] hits = default;
			Check(w.RaycastHit(.(5,5), .(1,0), 10, 2, 0, false, let ray) && ray.body == compound &&
				ray.collider == 1 && Near(ray.distance, 4) && Near(ray.point.x, 9) && Near(ray.point.y, 5) &&
				Near(ray.normal.x, -1) && Near(ray.normal.y, 0), "compound ray transforms and index");
			var query = Desc(.Circle, 10, 4); query.radius = 3;
			Check(w.QueryShape(query, .Zero, 0, uint32.MaxValue, 0, true, default) == 2 &&
				w.QueryShape(query, .Zero, 0, uint32.MaxValue, 0, true, .(&hits[1],1)) == 2 &&
				hits[0].body == 0 && hits[2].body == 0 && hits[1].body == compound && hits[1].collider == 0 &&
				hits[1].distance == 0 && hits[1].point == query.pose.position && hits[1].normal == .Zero,
				"overlap count/truncated output geometry");
			Check(w.QueryShape(query, .Zero, 0, uint32.MaxValue, 0, true, hits) == 2 &&
				hits[0].collider == 0 && hits[1].collider == 1, "overlaps keep collider identities");
			Check(w.SetColliderSensor(compound, 1, true) && w.QueryShape(query, .Zero, 0, 2, 0, false, hits) == 0 &&
				w.QueryShape(query, .Zero, 0, 2, 0, true, hits) == 1 && hits[0].collider == 1 &&
				w.QueryShape(query, .Zero, 0, 2, compound, true, hits) == 0 && w.SetColliderSensor(compound, 1, false),
				"overlap sensor/filter/exclusion");
			query = Desc(.Circle, 5, 5); query.radius = 0.5f;
			hits[0].body = hits[2].body = 123;
			Check(w.QueryShape(query, .(1,0), 10, 2, 0, false, default) == 1 &&
				w.QueryShape(query, .(1,0), 10, 2, 0, false, .(&hits[1],1)) == 1 && hits[1].body == compound &&
				hits[0].body == 123 && hits[2].body == 123 &&
				hits[1].collider == 1 && Near(hits[1].distance, 3.5f, 0.002f) && Near(hits[1].point.x, 9, 0.002f) &&
				Near(hits[1].point.y, 5, 0.002f) && Near(hits[1].normal.x, -1, 0.002f), "compound cast witness/normal");
			query.shape = .Box; query.halfExtents = .(0.25f,0.75f); query.pose.angle = Math.PI_f * 0.5f;
			Check(w.QueryShape(query, .(1,0), 10, 2, 0, false, hits) == 1 && Near(hits[0].distance, 3.25f, 0.002f),
				"rotated box cast");
			query.shape = .Capsule; query.radius = 0.25f; query.halfExtents.y = 1;
			Check(w.QueryShape(query, .(1,0), 10, 2, 0, false, hits) == 1 && Near(hits[0].distance, 2.75f, 0.002f),
				"capsule orientation cast");
			query.pose.angle = 0;
			Check(w.QueryShape(query, .(1,0), 10, 2, 0, false, hits) == 1 && Near(hits[0].distance, 3.75f, 0.002f),
				"vertical capsule cast");
			query.pose.position = .(10,5);
			Check(w.QueryShape(query, .(1,0), 10, 2, 0, false, hits) == 1 && hits[0].distance == 0,
				"cast starting inside");
			let foreign = other.CreateBody(Desc(.Box));
			hits[0].body = 123;
			Check(w.QueryShape(query, .Zero, 1, 2, 0, false, hits) == -1 && hits[0].body == 123 &&
				w.QueryShape(query, .(2,0), 1, 2, 0, false, hits) == -1 && hits[0].body == 123 &&
				w.QueryShape(query, .Zero, -1, 2, 0, false, hits) == -1 && hits[0].body == 123 &&
				w.QueryShape(query, .Zero, 0, 2, foreign, false, hits) == -1 && hits[0].body == 123,
				"invalid shape queries retain output");
			query.shape = .Polygon;
			Check(w.QueryShape(query, .Zero, 0, 2, 0, false, hits) == -1 && hits[0].body == 123, "unsupported query shape");
			query = Desc(.Circle); query.radius = float.NaN;
			Check(w.QueryShape(query, .Zero, 0, 2, 0, false, hits) == -1 && hits[0].body == 123, "nonfinite query size");
			query.radius = 1; query.pose.position.x = float.MaxValue;
			Check(w.QueryShape(query, .(1,0), float.MaxValue, 2, 0, false, hits) == -1 && hits[0].body == 123,
				"nonfinite cast endpoint");
			query = Desc(.Circle, 10, 4); query.radius = 3;
			Check(w.mInsertPending && w.QueryShape(query, .Zero, 0, uint32.MaxValue, 0, true, hits) == 2 &&
				w.mInsertPending && w.DestroyBody(compound) && w.QueryShape(query, .Zero, 0, uint32.MaxValue, 0, true, hits) == 0 &&
				w.QueryShape(query, .Zero, 0, uint32.MaxValue, compound, true, hits) == -1,
				"shape queries preserve pending insertion and see destruction");
		}

		static void ShapeOrdering(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			let far = Body(w, 7, .Box, .Static, false, 1);
			let first = Body(w, 2, .Box, .Static, false, 1), tied = Body(w, 2, .Box, .Static, false, 1);
			var query = Desc(.Circle); query.radius = 0.25f;
			PhysicsQueryHit2D[3] hits = default;
			Check(w.QueryShape(query, .(1,0), 10, 1, 0, false, hits) == 1 && hits[0].body == first &&
				Near(hits[0].distance, 1.25f, 0.002f) && hits[1].body == 0 && hits[2].body == 0 &&
				w.QueryShape(query, .(1,0), 10, 1, first, false, hits) == 1 && hits[0].body == tied,
				"cast nearest and stable ties write only one hit");
			Check(w.SetSensor(first, true) && w.SetSensor(tied, true) &&
				w.QueryShape(query, .(1,0), 10, 1, 0, false, hits) == 1 && hits[0].body == far &&
				w.QueryShape(query, .(1,0), 10, 1, 0, true, hits) == 1 && hits[0].body == first &&
				w.QueryShape(query, .(1,0), 10, 0, 0, true, hits) == 0,
				"cast masks/sensors and zero mask");
			Check(w.SetPose(far, .() { position = .(20,0) }) &&
				w.QueryShape(query, .(1,0), 10, 1, 0, false, hits) == 0 &&
				w.SetColliderFilter(first, 0, 2, 0) &&
				w.QueryShape(query, .(1,0), 10, 2, 0, true, hits) == 1 && hits[0].body == first,
				"casts see live pose and collider filters");
			let sleeper = Body(w, 30, .Circle, .Dynamic, false, 1);
			Check(w.SetGravity(.Zero) && w.Step(1.0f/60) && w.SleepOperation(sleeper, 0), "shape sleep setup");
			let events = w.mWorld.PairEvents(default);
			query.pose.position = .(30,0);
			Check(w.QueryShape(query, .Zero, 0, 1, 0, false, hits) == 1 && hits[0].body == sleeper &&
				w.QueryShape(query, .(1,0), 10, 1, 0, false, hits) == 1 && hits[0].body == sleeper &&
				w.SleepOperation(sleeper, 2) && w.mWorld.PairEvents(default) == events, "shape queries preserve sleep/events");
		}

		static void Debug(PhysicsBackend2D provider)
		{
			let w = Stampede2DPhysicsBackend.NewWorld(provider);
			defer delete w;
			PhysicsBodySettings2D settings = .();
			w.CreateEmptyBody(Desc(.Box), settings);
			PhysicsDebugLine2D[8] lines = default;
			Check(w.DebugLines(1, default) == 0, "reserved disc hidden from debug");
			let crate = w.CreateBody(Desc(.Box, 10));
			Check(w.DebugLines(1, default) == 4 && w.DebugLines(1, .(&lines[1],1)) == 4 &&
				lines[0].a == .Zero && lines[2].a == .Zero && lines[1].a.x > 9, "debug count/prefix bounds");
			Check(w.DebugLines(3, lines) == 8 && w.DebugLines(128, lines) == -1 && w.DestroyBody(crate) &&
				w.DebugLines(1, lines) == 0, "debug modes and live destruction");
		}
	}
}
