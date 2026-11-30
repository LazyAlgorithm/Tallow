using System;
using System.Collections;

namespace Tallow;

/// D5 gate: 2D collider and joint Scene-view gizmos (authored shapes only, prepared as the provider builds them).
static class PhysicsAuthoringGizmos2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5 authored-gizmos: {what}"); }
	}

	static int Count => Gizmos.Lines.Vertices.Count;

	static bool HasPoint(Vector3 point)
	{
		for (let vertex in Gizmos.Lines.Vertices)
			if ((vertex.position - point).LengthSquared < 0.000001f)
				return true;
		return false;
	}

	static void Colliders()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("box collider");
		actor.Transform.Position = .(2, 3, 0.5f);
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Box; collider.halfExtents = .(1, 0.5f);

		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, false);
		Check(Count == 0, "an unselected collider draws nothing");
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 8, "a selected box collider draws its four edges");
		Check(HasPoint(Vector3(1, 2.5f, 0.5f)) && HasPoint(Vector3(3, 3.5f, 0.5f)),
			"box corners are the half-extents at the object's world pose");
		Check(Gizmos.Lines.Vertices[0].color == Color(0.5f, 1, 0.5f, 1).ToABGR(), "a solid collider is green");

		collider.center = .(0.25f, -0.5f);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(HasPoint(Vector3(1.25f, 2, 0.5f)) && HasPoint(Vector3(3.25f, 3, 0.5f)), "the local centre offsets the outline");

		collider.center = .Zero; collider.isTrigger = true;
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Gizmos.Lines.Vertices[0].color == Color(1, 0.75f, 0.2f, 1).ToABGR(), "a trigger's outline is amber");

		collider.isTrigger = false;
		actor.Transform.EulerAngles = .(0, 0, 90);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		// Local (1, 0.5) turned +90 about Z is (-0.5, 1), then moved to (2, 3).
		Check(HasPoint(Vector3(1.5f, 4, 0.5f)) && HasPoint(Vector3(1.5f, 2, 0.5f)),
			"the outline follows the object's planar rotation");
		actor.Transform.EulerAngles = .Zero;

		collider.shape = .Circle; collider.radius = 0.75f;
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 64, "a circle draws 32 segments");
		bool onCircle = true;
		for (let vertex in Gizmos.Lines.Vertices)
		{
			let d = Vector2(vertex.position.x - 2, vertex.position.y - 3);
			if (Math.Abs(d.Length - 0.75f) > 0.0001f) onCircle = false;
		}
		Check(onCircle, "every circle vertex is the authored radius from the centre");

		collider.shape = .Capsule; collider.halfExtents.y = 0.5f; collider.radius = 0.25f;
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 36, "a capsule draws two 8-segment caps and its straight sides");
		Check(HasPoint(Vector3(2, 3.75f, 0.5f)) && HasPoint(Vector3(2, 2.25f, 0.5f)) &&
			HasPoint(Vector3(2.25f, 3.5f, 0.5f)) && HasPoint(Vector3(1.75f, 2.5f, 0.5f)),
			"capsule caps and straight section are the prepared primitive");

		collider.shape = .Box; collider.halfExtents = .(0, 0.5f);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 0, "invalid authoring draws nothing and stays editable");
		Check(collider.ValidationError == .InvalidGeometry, "the invalid collider reports its error");
	}

	static void Joints()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("hinge");
		actor.Transform.Position = .(2, 3, 0);
		let joint = actor.AddComponent<Joint2D>();
		let target = scene.CreateGameObject("target");
		target.Transform.Position = .(5, 3, 0);
		target.AddComponent<Rigidbody2D>();
		joint.ConnectedTo = target.GetComponent<Rigidbody2D>();

		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, false);
		Check(Count == 0, "an unselected joint draws nothing");
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 196, "a joint draws its anchor sphere, axis and the line to its body");
		Check(Gizmos.Lines.Vertices[Count - 2].position == Vector3(2, 3, 0) &&
			Gizmos.Lines.Vertices[Count - 1].position == Vector3(5, 3, 0),
			"the connector joins the two anchors");

		joint.connectedTo = .();
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 194, "an unconnected joint has no connector");

		joint.anchor = .(1, 0);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(HasPoint(Vector3(3, 3, 0)), "the anchor is drawn at its local offset");

		joint.anchor = .(float.NaN, 0);
		Gizmos.Lines.Clear();
		HandleComponents.DrawGizmos(actor, true);
		Check(Count == 0 && joint.ValidationError == .InvalidAnchor, "an invalid joint draws nothing and stays editable");
	}

	public static int Run()
	{
		sFailed = 0;
		Colliders();
		Joints();
		Gizmos.Lines.Clear();
		Console.WriteLine(sFailed == 0 ? "D5 authored-gizmos RESULT PASS" : scope $"D5 authored-gizmos RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
