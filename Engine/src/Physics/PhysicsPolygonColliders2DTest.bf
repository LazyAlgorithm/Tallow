using System;
using System.Collections;

namespace Tallow;

/// D5d gate: polygon (convex hull) and edge-chain Collider2D authoring — validation and
/// diagnostics, scaled/mirrored preparation, provider bodies through the automatic scene
/// synchronizer (creation and additional colliders), save/reload, live point edits, and the
/// Scene-view outline, picking, framing and vertex handles.
static class PhysicsPolygonColliders2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5d polygon colliders: {what}"); }
	}
	static bool Near(float a, float b, float tolerance = 0.0001f) => Math.Abs(a - b) < tolerance;
	static bool Near(Vector2 a, Vector2 b) => Near(a.x, b.x) && Near(a.y, b.y);

	static void Set(List<Vector2> list, params Span<Vector2> points)
	{
		list.Clear();
		for (let point in points) list.Add(point);
	}

	static void Validation()
	{
		let scene = scope Scene();
		let collider = scene.CreateGameObject("validated").AddComponent<Collider2D>();
		ref Collider2DData data = ref collider.Data;
		data.shape = .Polygon;
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "a polygon without points is invalid geometry");
		let points = data.points;
		Set(points, .(-0.5f, -0.5f), .(0.5f, -0.5f));
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "a polygon needs three points");
		points.Add(.(1.5f, -0.5f));
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "a polygon of points on one line has no area");
		points[2] = .(0, 0.5f);
		Check(PhysicsAuthoring2D.Validate(data) == .None, "a triangle is a valid polygon");
		data.halfExtents = .(-1, -1); data.radius = 0;
		Check(PhysicsAuthoring2D.Validate(data) == .None, "point shapes ignore primitive extents and radius");
		points[1] = .(float.NaN, 0);
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "a non-finite point is invalid geometry");
		points[1] = .(0.5f, -0.5f);
		data.shape = .EdgeChain;
		Check(PhysicsAuthoring2D.Validate(data) == .None, "an edge chain through distinct points is valid");
		points[1] = points[0];
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "an edge chain cannot repeat a neighbouring point");
		points.RemoveAt(2); points[1] = .(1, 0);
		Check(PhysicsAuthoring2D.Validate(data) == .None, "two points make an edge chain");
		points.Clear();
		for (int i < PhysicsPoints2D.Capacity + 1) points.Add(.((float)i, (float)(i % 2)));
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidGeometry, "more points than the capacity is invalid geometry");
		data.shape = (PhysicsShape2D)5;
		Check(PhysicsAuthoring2D.Validate(data) == .InvalidShape, "unknown shapes stay invalid");
	}

	static void Preparation()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("scaled polygon");
		actor.Transform.Position = .(1, 2, 0);
		actor.Transform.LocalScale = .(-2, 3, 1);
		let body = actor.AddComponent<Rigidbody2D>();
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Polygon; collider.center = .(0.5f, 0);
		Set(collider.points, .(0, 0), .(1, 0), .(0, 1));
		PhysicsPreparedBody2D prepared = default;
		Check(PhysicsBodyPreparation2D.Prepare(actor.Transform, body.Data, collider.Data, out prepared) == .None,
			"a polygon with non-uniform, reflected scale prepares");
		// The shape axes follow the body's right axis; a reflected X scale mirrors the points.
		let c = Math.Cos(prepared.localAngle), s = Math.Sin(prepared.localAngle);
		Vector2 World(Vector2 p) => .(c * p.x - s * p.y, s * p.x + c * p.y);
		Check(prepared.body.shape == .Polygon && prepared.body.points.count == 3 &&
			Near(World(prepared.body.points.points[1]), .(-2, 0)) && Near(World(prepared.body.points.points[2]), .(0, 3)),
			"prepared points carry the signed scale");
		let worldCenter = World(prepared.center);
		Check(Near(worldCenter, .(-1, 0)), "the centre offset is scaled and mirrored too");
	}

	static GameObject Floor(Scene scene)
	{
		let floor = scene.CreateGameObject("chain floor");
		let body = floor.AddComponent<Rigidbody2D>(); body.bodyType = .Static;
		let collider = floor.AddComponent<Collider2D>();
		collider.shape = .EdgeChain;
		Set(collider.points, .(-4, 1), .(0, 0), .(4, 1));
		return floor;
	}

	static GameObject Faller(Scene scene)
	{
		let actor = scene.CreateGameObject("falling triangle");
		actor.Transform.Position = .(0, 3, 0);
		let body = actor.AddComponent<Rigidbody2D>(); body.bodyType = .Dynamic;
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Polygon;
		Set(collider.points, .(-0.5f, -0.4f), .(0.5f, -0.4f), .(0, 0.5f), .(0, 0));
		return actor;
	}

	static bool Pose(Scene scene, GameObject obj, out PhysicsPose2D pose)
	{
		pose = default;
		if (!scene.World.Has<PhysicsOwnedBody2D>(obj.Entity)) return false;
		return scene.Physics2D.GetPose(scene.World.Get<PhysicsOwnedBody2D>(obj.Entity).reference.body, out pose);
	}

	static void Simulation()
	{
		let scene = scope Scene();
		let floor = Floor(scene);
		let actor = Faller(scene);
		// An additional polygon collider on a child joins the faller's body.
		let fin = scene.CreateGameObject("fin");
		fin.Transform.SetParent(actor.Transform, false);
		fin.Transform.LocalPosition = .(0, 0.2f, 0);
		let finCollider = fin.AddComponent<Collider2D>();
		finCollider.shape = .Polygon; finCollider.mass = 0.25f;
		Set(finCollider.points, .(-0.1f, 0), .(0.1f, 0), .(0, 0.4f));
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "provider"); return; }
		scene.FixedUpdate();
		Check(floor.GetComponent<Collider2D>().SimulationStatus == .Synchronized &&
			actor.GetComponent<Collider2D>().SimulationStatus == .Synchronized &&
			finCollider.SimulationStatus == .Synchronized, "polygon, chain and additional polygon colliders synchronize");
		let id = scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference.body;
		Check(scene.Physics2D.ColliderCount(id) == 2, "the child polygon is an additional collider");
		for (int tick < 240) scene.FixedUpdate();
		PhysicsPose2D pose;
		Check(Pose(scene, actor, out pose) && Near(pose.position.x, 0, 0.25f) && pose.position.y > 0.1f && pose.position.y < 1,
			scope $"the triangle falls and rests in the chain's V (x={pose.position.x} y={pose.position.y})");

		// Moving a point replaces the body from current authoring and keeps it synchronized.
		let collider = actor.GetComponent<Collider2D>();
		collider.points[2] = .(0, 0.8f);
		scene.FixedUpdate();
		Check(collider.SimulationStatus == .Synchronized && scene.World.Get<PhysicsOwnedBody2D>(actor.Entity).reference.body != id,
			"a live point edit recreates the body from the new geometry");
		// Invalid points report a diagnostic instead of a body.
		collider.points[2] = .(0, -0.4f);
		collider.points[3] = .(1, -0.4f);
		Check(collider.ValidationError == .InvalidGeometry && collider.SimulationStatus == .InvalidGeometry,
			"flattened points report InvalidGeometry");
		scene.FixedUpdate();
		Check(!scene.World.Has<PhysicsOwnedBody2D>(actor.Entity), "invalid authoring holds no provider body");

		let saved = scope String();
		SceneSerializer.Save(scene, saved);
		scene.StopPlay();
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, saved), "reload a scene with point colliders");
		let loadedFloor = restored.Find("chain floor");
		if (loadedFloor == null) { Check(false, "reloaded chain floor"); return; }
		let loadedCollider = loadedFloor.GetComponent<Collider2D>();
		Check(loadedCollider != null && loadedCollider.shape == .EdgeChain && loadedCollider.points != null &&
			loadedCollider.points.Count == 3 && Near(loadedCollider.points[2], Vector2(4, 1)), "edge-chain points survive save and reload");
		if (loadedCollider == null) return;
		restored.StartPlay();
		restored.FixedUpdate();
		Check(loadedCollider.SimulationStatus == .Synchronized, "the reloaded chain recreates its body");
		restored.StopPlay();
	}

	static void SceneView()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("polygon view");
		actor.Transform.Position = .(1, 0, 2);
		actor.Transform.LocalScale = .(2, 2, 1);
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Polygon;
		Set(collider.points, .(-0.5f, -0.5f), .(0.5f, -0.5f), .(0.5f, 0.5f), .(-0.5f, 0.5f), .(0, 0));
		PhysicsColliderWorld2D world;
		Check(PhysicsAuthoring2D.TryWorldShape(actor, collider.Data, out world) && world.points.count == 5 &&
			Near(world.points.points[2], .(1, 1)), "the prepared outline points are scaled");
		let hull = scope List<Vector2>();
		PhysicsAuthoring2D.Hull(world.points, hull);
		Check(hull.Count == 4, "the outline is the convex hull, dropping the interior point");
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(1.9f, 0.9f, -5), .(0, 0, 1))) > 0 &&
			PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2.1f, 0, -5), .(0, 0, 1))) < 0, "a polygon picks inside its hull only");
		let bounds = PhysicsAuthoring2D.WorldBounds(actor, collider.Data);
		Check(Near(bounds.min.x, 0) && Near(bounds.max.x, 2) && Near(bounds.min.y, -1) && Near(bounds.max.y, 1),
			"framing bounds enclose the points");

		collider.shape = .EdgeChain;
		collider.points.RemoveAt(4);
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(1, -0.98f, -5), .(0, 0, 1))) > 0 &&
			PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(1, 0, -5), .(0, 0, 1))) < 0, "an edge chain picks near its segments only");

		let handles = scope List<PhysicsColliderHandle2D>();
		Check(PhysicsAuthoring2D.Handles(collider.Data, handles) && handles.Count == 5 && handles[3].kind == .Vertex &&
			handles[3].index == 2 && Near(handles[3].local, .(0.5f, 0.5f)), "each point has a vertex handle");
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Vertex, 2, .(0.74f, 0.52f), 0.25f) &&
			Near(collider.points[2], .(0.75f, 0.5f)), "a vertex drag moves that point, snapped");
		Check(!PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Vertex, 2, .(0.5f, -0.5f), 0) &&
			Near(collider.points[2], .(0.75f, 0.5f)), "a drag onto a neighbour is refused and leaves the point");
		Check(!PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Vertex, 9, .Zero, 0), "an out-of-range vertex is not edited");
	}

	public static int Run()
	{
		sFailed = 0;
		Validation();
		Preparation();
		Simulation();
		SceneView();
		Console.WriteLine(sFailed == 0 ? "D5d polygon colliders RESULT PASS" : "D5d polygon colliders RESULT FAIL");
		return sFailed;
	}
}
