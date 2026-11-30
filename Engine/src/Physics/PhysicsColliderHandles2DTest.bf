using System;
using System.Collections;

namespace Tallow;

/// D5c gate: the 2D collider Scene-view handles' data model — where each handle sits, what a
/// drag writes (with snapping), and that an unchanged drag writes nothing while a changed one
/// changes the saved scene, which is what makes a whole drag one undo step.
static class PhysicsColliderHandles2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5c collider handles: {what}"); }
	}
	static bool Near(float a, float b) => Math.Abs(a - b) < 0.0001f;

	static bool Has(List<PhysicsColliderHandle2D> handles, PhysicsColliderHandle2DKind kind, Vector2 local)
	{
		for (let handle in handles)
			if (handle.kind == kind && (handle.local - local).Length < 0.0001f)
				return true;
		return false;
	}

	static void Positions()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("actor");
		let collider = actor.AddComponent<Collider2D>();
		List<PhysicsColliderHandle2D> handles = scope .();

		collider.shape = .Box; collider.halfExtents = .(1, 0.5f); collider.center = .(0.25f, -0.5f);
		Check(PhysicsAuthoring2D.Handles(collider.Data, handles) && handles.Count == 5, "a box has its centre and four corners");
		Check(Has(handles, .Center, .(0.25f, -0.5f)) && Has(handles, .Corner, .(1.25f, 0)) && Has(handles, .Corner, .(-0.75f, -1)),
			"box handles sit at the authored centre and half-extents");

		collider.shape = .Circle; collider.center = .Zero; collider.radius = 0.75f;
		Check(PhysicsAuthoring2D.Handles(collider.Data, handles) && handles.Count == 2 && Has(handles, .CircleRim, .(0.75f, 0)),
			"a circle has its centre and rim");

		collider.shape = .Capsule; collider.halfExtents.y = 0.5f; collider.radius = 0.25f;
		Check(PhysicsAuthoring2D.Handles(collider.Data, handles) && handles.Count == 5 &&
			Has(handles, .CapsuleCap, .(0, 0.75f)) && Has(handles, .CapsuleCap, .(0, -0.75f)) &&
			Has(handles, .CapsuleSide, .(0.25f, 0)) && Has(handles, .CapsuleSide, .(-0.25f, 0)),
			"a capsule has its centre, two caps and both sides");

		collider.halfExtents = .(0, 0.5f);
		Check(!PhysicsAuthoring2D.Handles(collider.Data, handles) && handles.Count == 0, "invalid authoring has no handles");
	}

	static void Editing()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("actor");
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Box; collider.halfExtents = .(1, 0.5f);

		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Center, .(0.5f, -0.25f), 0) &&
			collider.center == Vector2(0.5f, -0.25f), "dragging the centre drops it on the point");
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Center, .(0.62f, 0.1f), 0.25f) &&
			collider.center == Vector2(0.5f, 0), "a centre drag snaps to the move step");
		Check(!PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Center, .(0.6f, 0.1f), 0.25f),
			"a drag that snaps back onto the same value writes nothing");

		collider.center = .Zero;
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Corner, .(1.4f, -0.9f), 0) &&
			Near(collider.halfExtents.x, 1.4f) && Near(collider.halfExtents.y, 0.9f),
			"a corner drag re-sizes the box to the point");
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Corner, .(0.1f, 0.1f), 0);
		Check(collider.halfExtents.x > 0 && collider.halfExtents.y > 0 && collider.ValidationError == .None,
			"a corner dragged onto the centre keeps the box valid");
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Corner, .(2.1f, 1.1f), 0.25f);
		Check(Near(collider.halfExtents.x, 2) && Near(collider.halfExtents.y, 1), "box extents snap to the move step");

		collider.shape = .Circle; collider.center = .(0.5f, 0); collider.radius = 0.5f;
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CircleRim, .(1.6f, 0), 0) && Near(collider.radius, 1.1f),
			"a rim drag sets the radius from the centre");
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CircleRim, .(0.5f, 0), 0);
		Check(collider.radius > 0 && collider.ValidationError == .None, "a rim dragged onto the centre keeps a positive radius");

		collider.shape = .Capsule; collider.center = .Zero; collider.halfExtents.y = 0.25f; collider.radius = 0.5f;
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CapsuleCap, .(0, 1.0f), 0) && Near(collider.halfExtents.y, 0.5f),
			"a cap drag sets the straight section beyond the radius");
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CapsuleCap, .(0, 1.1f), 0.25f);
		Check(Near(collider.halfExtents.y, 0.5f), "a cap drag snaps to the move step");
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CapsuleCap, .(0, 0.2f), 0);
		Check(collider.halfExtents.y == 0 && collider.ValidationError == .None, "a cap dragged inside the radius flattens the capsule, still valid");
		Check(PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .CapsuleSide, .(0.75f, 0), 0) && Near(collider.radius, 0.75f),
			"a side drag sets the radius");

		collider.halfExtents = .(0, 0.5f);
		var invalid = collider.Data;
		Check(!PhysicsAuthoring2D.ApplyHandle(ref invalid, .Center, .(1, 1), 0) && invalid.center == .Zero,
			"invalid authoring is not edited by a drag");
	}

	static void Undoable()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("actor");
		let collider = actor.AddComponent<Collider2D>();
		collider.halfExtents = .(1, 1);
		let before = new String();
		defer delete before;
		SceneSerializer.Save(scene, before);
		PhysicsAuthoring2D.ApplyHandle(ref collider.Data, .Corner, .(2, 0.5f), 0);
		let after = new String();
		defer delete after;
		SceneSerializer.Save(scene, after);
		Check(before != after, "a handle edit changes the saved scene, so a drag is recorded as an undo step");
	}

	public static int Run()
	{
		sFailed = 0;
		Positions();
		Editing();
		Undoable();
		Console.WriteLine(sFailed == 0 ? "D5c collider handles RESULT PASS" : scope $"D5c collider handles RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
