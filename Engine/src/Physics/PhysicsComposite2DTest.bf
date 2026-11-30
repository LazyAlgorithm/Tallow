using System;
using System.Collections;

namespace Tallow;

/// D5e gate: one compound provider body is generated from a Rigidbody2D's descendant
/// colliders, each shape keeps its own layers/mask/trigger, edits resynchronize
/// automatically, and the editor draws and frames the same member list.
static class PhysicsComposite2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5e composite: {what}"); }
	}

	static GameObject Part(Scene scene, GameObject parent, StringView name, Vector2 local)
	{
		let part = scene.CreateGameObject(name);
		part.Transform.SetParent(parent.Transform, false);
		part.Transform.LocalPosition = .(local.x, local.y, 0);
		part.AddComponent<Collider2D>().halfExtents = .(0.5f, 0.5f);
		return part;
	}

	static GameObject Ball(Scene scene, StringView name, Vector2 position, uint32 membership)
	{
		let ball = scene.CreateGameObject(name);
		ball.Transform.Position = .(position.x, position.y, 0);
		ball.AddComponent<Rigidbody2D>().bodyType = .Dynamic;
		let collider = ball.AddComponent<Collider2D>();
		collider.shape = .Circle; collider.radius = 0.2f; collider.membership = membership;
		return ball;
	}

	static uint32 BodyId(Scene scene, GameObject obj) =>
		scene.World.Has<PhysicsOwnedBody2D>(obj.Entity) ? scene.World.Get<PhysicsOwnedBody2D>(obj.Entity).reference.body : 0;

	static float Height(Scene scene, GameObject obj)
	{
		PhysicsPose2D pose = default;
		return scene.Physics2D.GetPose(BodyId(scene, obj), out pose) ? pose.position.y : float.NaN;
	}

	/// Member list, gizmo outlines and framing bounds come from the generation rule.
	static void Authoring()
	{
		let scene = scope Scene();
		let root = scene.CreateGameObject("composite root");
		root.AddComponent<Rigidbody2D>().bodyType = .Static;
		root.AddComponent<Collider2D>().halfExtents = .(0.5f, 0.5f);
		let left = Part(scene, root, "left", .(-4, 0));
		let right = Part(scene, root, "right", .(4, 0));
		let holder = scene.CreateGameObject("holder");
		holder.Transform.SetParent(root.Transform, false);
		let grandchild = Part(scene, holder, "grandchild", .(0, 3));
		let nested = Part(scene, root, "nested body", .(0, -6));
		nested.AddComponent<Rigidbody2D>().bodyType = .Static;
		let nestedChild = Part(scene, nested, "nested child", .(1, 0));
		let disabled = Part(scene, root, "disabled", .(8, 0));
		disabled.GetComponent<Collider2D>().enabled = false;
		let inactive = Part(scene, root, "inactive", .(-8, 0));
		inactive.SetActive(false);
		right.GetComponent<Collider2D>().isTrigger = true;

		let members = scope List<GameObject>();
		PhysicsBodyPreparation2D.Members(root, members);
		Check(members.Count == 3 && members[0] == left && members[1] == right && members[2] == grandchild,
			"members are enabled active descendants in object-id order");
		Check(!members.Contains(nested) && !members.Contains(nestedChild) && !members.Contains(disabled) &&
			!members.Contains(inactive), "nested bodies, disabled and inactive colliders stay out");
		PhysicsBodyPreparation2D.Members(nested, members);
		Check(members.Count == 1 && members[0] == nestedChild, "a nested body generates its own composite");
		PhysicsBodyPreparation2D.Members(null, members);
		Check(members.IsEmpty, "no body generates nothing");

		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(root, false);
		Check(Gizmos.Lines.Vertices.Count == 0, "an unselected body draws no composite");
		HandleComponents.DrawGizmos(root, true);
		// Own box (Collider2D) plus three member boxes, four edges each.
		Check(Gizmos.Lines.Vertices.Count == 32, "a selected body outlines its own collider and every member");
		var amber = 0;
		for (let vertex in Gizmos.Lines.Vertices)
			if (vertex.color == Color(1, 0.75f, 0.2f, 1).ToABGR()) amber++;
		Check(amber == 8, "a trigger member keeps its own trigger colour");
		left.GetComponent<Collider2D>().center = .(float.NaN, 0);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(root, true);
		Check(Gizmos.Lines.Vertices.Count == 24, "an invalid member draws nothing");
		left.GetComponent<Collider2D>().center = .Zero;
		Gizmos.Lines.Clear();

		let bounds = PhysicsAuthoring2D.CompositeBounds(root);
		Check(bounds.IsValid && Math.Abs(bounds.min.x + 4.5f) < 0.0001f && Math.Abs(bounds.max.x - 4.5f) < 0.0001f &&
			Math.Abs(bounds.max.y - 3.5f) < 0.0001f && Math.Abs(bounds.min.y + 0.5f) < 0.0001f,
			"composite framing encloses the body and every member, not nested bodies");
		Check(!PhysicsAuthoring2D.CompositeBounds(null).IsValid, "no body has no composite bounds");
		Console.WriteLine(sFailed == 0 ? "D5e composite authoring RESULT PASS" : "D5e composite authoring RESULT FAIL");
	}

	/// The provider body holds one collider per member, each keeping its own
	/// membership, mask and trigger; edits replace the compound automatically.
	static void Runtime()
	{
		let before = sFailed;
		let scene = scope Scene();
		let root = scene.CreateGameObject("composite root");
		root.AddComponent<Rigidbody2D>().bodyType = .Static;
		root.AddComponent<Collider2D>().halfExtents = .(0.5f, 0.5f);
		let layered = Part(scene, root, "layered", .(-4, 0));
		let layeredCollider = layered.GetComponent<Collider2D>();
		layeredCollider.membership = 4;
		let filtered = Part(scene, root, "filtered", .(4, 0));
		let filteredCollider = filtered.GetComponent<Collider2D>();
		filteredCollider.mask = ~2u;
		let trigger = Part(scene, root, "trigger", .(8, 0));
		let triggerCollider = trigger.GetComponent<Collider2D>();
		triggerCollider.isTrigger = true;
		let passer = Ball(scene, "layer-2 ball", .(3.7f, 3), 2);
		let rester = Ball(scene, "layer-1 ball", .(4.3f, 3), 1);
		let sensed = Ball(scene, "trigger ball", .(8, 3), 1);

		scene.StartPlay();
		let world = scene.Physics2D;
		if (world == null) { Check(false, "composite provider"); return; }
		scene.FixedUpdate();
		let body = BodyId(scene, root);
		Check(body != 0 && world.ColliderCount(body) == 4 && scene.OwnedBodies2D.Count == 4 &&
			layeredCollider.SimulationStatus == .Synchronized && triggerCollider.SimulationStatus == .Synchronized,
			"one compound provider body is generated from the members");
		PhysicsQueryHit2D hit = default;
		Check(world.RaycastHit(.(-4, 10), .(0, -1), 20, 4, 0, false, out hit) && hit.body == body && hit.collider == 1,
			"a member keeps its own membership layer");
		Check(!world.RaycastHit(.(-4, 10), .(0, -1), 20, 1, 0, false, out hit),
			"other layers do not see that member");
		Check(!world.RaycastHit(.(8, 1), .(0, -1), 20, uint32.MaxValue, 0, false, out hit) &&
			world.RaycastHit(.(8, 1), .(0, -1), 20, uint32.MaxValue, 0, true, out hit) && hit.body == body && hit.collider == 3,
			"a trigger member stays a sensor inside the compound");

		bool sensedPair = false;
		for (int tick < 120)
		{
			scene.FixedUpdate();
			if (world.PairTouching(body, BodyId(scene, sensed), true)) sensedPair = true;
		}
		Check(Height(scene, passer) < -2, "a member's mask lets an excluded layer fall through");
		Check(Math.Abs(Height(scene, rester) - 0.7f) < 0.05f, "the same member blocks an included layer");
		Check(sensedPair && Height(scene, sensed) < -2, "a trigger member reports overlap without blocking");

		filteredCollider.mask = uint32.MaxValue;
		layeredCollider.membership = 8;
		triggerCollider.isTrigger = false;
		scene.FixedUpdate();
		let replaced = BodyId(scene, root);
		Check(replaced != 0 && replaced != body && world.BodyStatus(body) < 0 && world.ColliderCount(replaced) == 4,
			"member filter/trigger edits replace the compound automatically");
		Check(world.RaycastHit(.(-4, 10), .(0, -1), 20, 8, 0, false, out hit) && hit.body == replaced &&
			!world.RaycastHit(.(-4, 10), .(0, -1), 20, 4, 0, false, out hit), "the replacement uses the edited layer");
		Check(world.RaycastHit(.(8, 10), .(0, -1), 20, uint32.MaxValue, 0, false, out hit) && hit.body == replaced &&
			hit.collider == 3, "the replacement member is solid after the trigger edit");
		let second = Ball(scene, "second layer-2 ball", .(3.7f, 3), 2);
		for (int tick < 120) scene.FixedUpdate();
		Check(Math.Abs(Height(scene, second) - 0.7f) < 0.05f, "the replacement member's mask now blocks layer 2");

		// Moving a member under another body moves it to that body's composite.
		let other = scene.CreateGameObject("other root");
		other.Transform.Position = .(0, -20, 0);
		other.AddComponent<Rigidbody2D>().bodyType = .Static;
		other.AddComponent<Collider2D>();
		trigger.Transform.SetParent(other.Transform, true);
		scene.FixedUpdate();
		let afterMove = BodyId(scene, root);
		let otherBody = BodyId(scene, other);
		Check(world.ColliderCount(afterMove) == 3 && world.ColliderCount(otherBody) == 2 &&
			triggerCollider.SimulationStatus == .Synchronized, "a reparented member joins its new body's composite");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D5e composite runtime RESULT PASS" : "D5e composite runtime RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0;
		Authoring();
		Runtime();
		Console.WriteLine(scope $"D5e composite colliders RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
