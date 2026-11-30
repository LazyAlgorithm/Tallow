using System;

namespace Tallow;

/// D5f gate: the planar physics debug view is gated by its Scene/Game switches and
/// categories, draws nothing without a live world, and draws the provider's lines
/// for live colliders, joints and contacts in their category colours.
static class PhysicsDebug2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5f debug lines: {what}"); }
	}

	static int Colored(LineBatch batch, PhysicsDebugCategory2D category)
	{
		let abgr = PhysicsDebug2D.ColorOf(category).ToABGR();
		int n = 0;
		for (let vertex in batch.Vertices)
			if (vertex.color == abgr) n++;
		return n / 2;
	}

	static void Reset()
	{
		DebugDraw.Lines.Clear();
		Gizmos.Lines.Clear();
	}

	public static int Run()
	{
		sFailed = 0;
		let savedScene = PhysicsDebug2D.InScene, savedGame = PhysicsDebug2D.InGame, savedCategories = PhysicsDebug2D.Categories;
		defer { PhysicsDebug2D.InScene = savedScene; PhysicsDebug2D.InGame = savedGame; PhysicsDebug2D.Categories = savedCategories; Reset(); }

		let scene = scope Scene();
		let ground = scene.CreateGameObject("ground");
		ground.AddComponent<Rigidbody2D>().bodyType = .Static;
		ground.AddComponent<Collider2D>().halfExtents = .(5, 0.5f);
		let faller = scene.CreateGameObject("falling box");
		faller.Transform.Position = .(0, 0.98f, 0);
		faller.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		faller.AddComponent<Collider2D>().halfExtents = .(0.5f, 0.5f);
		let anchor = scene.CreateGameObject("anchor");
		anchor.Transform.Position = .(3, 4, 0);
		anchor.AddComponent<Rigidbody2D>().bodyType = .Static;
		anchor.AddComponent<Collider2D>().halfExtents = .(0.1f, 0.1f);
		let bob = scene.CreateGameObject("bob");
		bob.Transform.Position = .(4, 4, 0);
		bob.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		let bobCollider = bob.AddComponent<Collider2D>();
		bobCollider.shape = .Circle; bobCollider.radius = 0.25f;
		let rope = bob.AddComponent<Joint2D>();
		rope.kind = .Rope; rope.distance = 1;
		rope.ConnectedTo = anchor.GetComponent<Rigidbody2D>();

		Reset();
		PhysicsDebug2D.InScene = PhysicsDebug2D.InGame = true;
		Check(PhysicsDebug2D.Frame(scene) == 0 && DebugDraw.Lines.Vertices.IsEmpty && Gizmos.Lines.Vertices.IsEmpty,
			"an edit-mode scene has no live world and draws nothing");
		Check(PhysicsDebug2D.Frame(null) == 0, "no scene draws nothing");

		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar provider"); return 1; }
		for (int i < 10) scene.FixedUpdate();

		PhysicsDebug2D.InScene = PhysicsDebug2D.InGame = false;
		PhysicsDebug2D.Categories = .All;
		Reset();
		Check(PhysicsDebug2D.Frame(scene) == 0 && DebugDraw.Lines.Vertices.IsEmpty && Gizmos.Lines.Vertices.IsEmpty,
			"switches off draw nothing for a live world");

		PhysicsDebug2D.InScene = true;
		let sceneLines = PhysicsDebug2D.Frame(scene);
		Check(sceneLines > 0 && Gizmos.Lines.Vertices.Count == sceneLines * 2 && DebugDraw.Lines.Vertices.IsEmpty,
			"the Scene switch draws editor gizmo lines only");
		Check(Colored(Gizmos.Lines, .Colliders) > 0, "live colliders are drawn");
		Check(Colored(Gizmos.Lines, .Joints) > 0, "live joints are drawn");
		Check(Colored(Gizmos.Lines, .Contacts) > 0, "the resting box's contacts are drawn");
		Check(Colored(Gizmos.Lines, .BodyAxes) > 0, "body axes are drawn");

		Reset();
		PhysicsDebug2D.InGame = true;
		let gameLines = PhysicsDebug2D.Frame(scene);
		Check(gameLines == sceneLines && DebugDraw.Lines.Vertices.Count == gameLines * 2 && Gizmos.Lines.Vertices.IsEmpty,
			"the Game switch draws the same lines once, for every view");

		Reset();
		PhysicsDebug2D.Categories = .Colliders;
		let colliderLines = PhysicsDebug2D.Frame(scene);
		Check(colliderLines > 0 && colliderLines < gameLines && Colored(DebugDraw.Lines, .Colliders) == colliderLines,
			"a category subset draws only that category");
		Reset();
		PhysicsDebug2D.Categories = .None;
		Check(PhysicsDebug2D.Frame(scene) == 0 && DebugDraw.Lines.Vertices.IsEmpty, "no categories draw nothing");

		// The lines follow the live simulation, not the authored transform.
		Reset();
		PhysicsDebug2D.Categories = .Colliders;
		let boxBody = scene.World.Get<PhysicsOwnedBody2D>(faller.Entity).reference.body;
		PhysicsPose2D pose = default;
		Check(scene.Physics2D.GetPose(boxBody, out pose), "live box pose");
		pose.position.x += 20;
		Check(scene.Physics2D.SetPose(boxBody, pose) && scene.Physics2D.PrepareQueries(), "move live box");
		PhysicsDebug2D.Frame(scene);
		var far = false;
		for (let vertex in DebugDraw.Lines.Vertices)
			if (vertex.position.x > 15 && vertex.position.z == 0) far = true;
		Check(far, "collider lines follow the provider pose on the z = 0 plane");

		scene.StopPlay();
		Reset();
		PhysicsDebug2D.Categories = .All;
		Check(PhysicsDebug2D.Frame(scene) == 0 && DebugDraw.Lines.Vertices.IsEmpty, "a stopped scene draws nothing");

		Console.WriteLine(sFailed == 0 ? "D5f physics debug lines RESULT PASS" : "D5f physics debug lines RESULT FAIL");
		return sFailed;
	}
}
