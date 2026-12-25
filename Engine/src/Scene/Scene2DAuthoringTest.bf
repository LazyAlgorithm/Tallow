using System;
using System.Collections;

namespace Tallow;

/// D5b gate: 2D scene template content, sprite/planar collider Scene-view picking and the
/// framing bounds the editor uses for F. Runs headless in the player's 2D suite.
static class Scene2DAuthoringTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5b 2D template/picking/framing: {what}"); }
	}
	static bool Near(float a, float b) => Math.Abs(a - b) < 0.0001f;

	static void Template()
	{
		let scene = scope Scene();
		Scene2DTemplate.Build(scene);
		let camera = scene.Find("Main Camera");
		Check(camera != null, "the template makes a camera");
		if (camera == null) return;
		let view = camera.GetComponent<Camera>();
		Check(view && view.orthographic && view.pixelPerfect, "the camera is orthographic and pixel-perfect");
		Check(camera.Transform.Position == Vector3(0, 0, -10), "the camera sits on -Z looking at the XY plane");

		let sprite = scene.Find("Sprite");
		Check(sprite != null, "the template makes a sprite");
		if (sprite == null) return;
		let renderer = sprite.GetComponent<SpriteRenderer>();
		Check(renderer && renderer.WorldSize == Vector2(1, 1), "the sprite is a 1x1 quad");
		let collider = sprite.GetComponent<Collider2D>();
		Check(sprite.GetComponent<Rigidbody2D>() && collider, "the sprite has a planar body and collider");
		Check(collider && collider.ValidationError == .None, "the template's collider is valid");
	}

	static void Picking()
	{
		let scene = scope Scene();
		let sprite = scene.CreateGameObject("sprite");
		let renderer = sprite.AddComponent<SpriteRenderer>();
		renderer.size = .(1, 1);
		Check(Near(SpriteRenderer2D.Pick(sprite, Ray(.(0, 0, -5), .(0, 0, 1))), 5),
			"a sprite is picked through its quad");
		Check(SpriteRenderer2D.Pick(sprite, Ray(.(1, 0, -5), .(0, 0, 1))) < 0,
			"a ray beside the sprite misses it");
		sprite.Transform.Position = .(0, 0, 5);
		Check(Near(SpriteRenderer2D.Pick(sprite, Ray(.(0, 0, -5), .(0, 0, 1))), 10),
			"a sprite is picked on its own Z plane");

		let actor = scene.CreateGameObject("collider");
		actor.Transform.Position = .(2, 3, 0.5f);
		let collider = actor.AddComponent<Collider2D>();
		collider.shape = .Box; collider.halfExtents = .(1, 0.5f);
		Check(Near(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2, 3, -5), .(0, 0, 1))), 5.5f),
			"a box collider is picked where the ray crosses it");
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(3.5f, 3, -5), .(0, 0, 1))) < 0,
			"a ray outside the box collider misses");
		actor.Transform.EulerAngles = .(0, 0, 90);
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2, 3.9f, -5), .(0, 0, 1))) >= 0 &&
			PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2.9f, 3, -5), .(0, 0, 1))) < 0,
			"box picking follows the object's planar rotation");
		actor.Transform.EulerAngles = .Zero;
		collider.shape = .Circle; collider.radius = 0.75f;
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2.6f, 3, -5), .(0, 0, 1))) >= 0 &&
			PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2.8f, 3, -5), .(0, 0, 1))) < 0,
			"circle picking is the authored radius");
		collider.shape = .Capsule; collider.halfExtents.y = 0.5f; collider.radius = 0.25f;
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2, 3.6f, -5), .(0, 0, 1))) >= 0 &&
			PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2.3f, 3.6f, -5), .(0, 0, 1))) < 0,
			"capsule picking is its straight section plus radius");

		collider.halfExtents = .(0, 0.5f);
		Check(PhysicsAuthoring2D.Pick(actor, collider.Data, Ray(.(2, 3, -5), .(0, 0, 1))) < 0,
			"invalid authoring is not pickable");
	}

	static void Framing()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("actor");
		actor.Transform.Position = .(2, -1, 0);
		let sprite = actor.AddComponent<SpriteRenderer>();
		sprite.size = .(2, 1);
		let bounds = sprite.WorldBounds;
		Check(bounds.Center == Vector3(2, -1, 0) && Near(bounds.Extents.x, 1) && Near(bounds.Extents.y, 0.5f),
			"the sprite's world bounds centre and size the framed view");

		let collider = actor.AddComponent<Collider2D>();
		collider.halfExtents = .(1.5f, 0.75f);
		let colliderBounds = PhysicsAuthoring2D.WorldBounds(actor, collider.Data);
		Check(colliderBounds.Center == Vector3(2, -1, 0) && Near(colliderBounds.Extents.x, 1.5f) && Near(colliderBounds.Extents.y, 0.75f),
			"the collider's world bounds are the prepared primitive");
		actor.Transform.EulerAngles = .(0, 0, 90);
		let turned = PhysicsAuthoring2D.WorldBounds(actor, collider.Data);
		Check(Near(turned.Extents.x, 0.75f) && Near(turned.Extents.y, 1.5f),
			"collider framing bounds follow the object's planar rotation");
	}

	static void ScreenEdges()
	{
		let scene = scope Scene();
		let eye = scene.CreateGameObject("camera");
		var camera = eye.AddComponent<Camera>();
		camera.orthographic = true;
		camera.orthographicSize = 2;
		eye.Transform.Position = .(0, 0, -10);

		Vector2 center, half;
		Check(ScreenEdges2DSystem.VisibleRect(camera, 800, 400, out center, out half) && center == .Zero && half == .(4, 2),
			"screen edges follow the picture's shape");
		camera.pixelPerfect = true;
		camera.referenceWidth = 320;
		camera.referenceHeight = 180;
		camera.referencePixelsPerUnit = 100;
		Check(ScreenEdges2DSystem.VisibleRect(camera, 1000, 600, out center, out half) && Near(half.x, 5.0f / 3) && Near(half.y, 1),
			"pixel-perfect walls reach the full rendered view at the camera's whole-number scale");
		camera.viewport = .(0.25f, 0, 0.5f, 1);
		Check(ScreenEdges2DSystem.VisibleRect(camera, 1000, 600, out center, out half) && Near(half.x, 2.5f) && Near(half.y, 3),
			"pixel-perfect scaling uses the camera's own viewport dimensions");
		camera.viewport = .(0, 0, 1, 1);
		camera.pixelPerfect = false;

		let edges = scene.CreateGameObject("edges", eye.Transform);
		var walls = edges.AddComponent<ScreenEdges2D>();
		let ball = scene.CreateGameObject("ball");
		ball.Transform.Position = .(3, 0, 0);
		ball.AddComponent<Rigidbody2D>();
		var collider = ball.AddComponent<Collider2D>();
		collider.shape = .Circle;
		collider.radius = 0.25f;

		let before = ScreenEdges2DSystem.PictureSize;
		ScreenEdges2DSystem.PictureSize = .(800, 400);
		scene.StartPlay();
		void Steps(int count)
		{
			for (int i < count)
				scene.FixedUpdate();
		}
		Steps(120);
		Check(Math.Abs(ball.Transform.Position.y + 1.75f) < 0.05f, "a body rests on the bottom edge");
		// A narrower picture: the right edge moves from x = 4 to x = 2, past the ball at x = 3.
		ScreenEdges2DSystem.PictureSize = .(400, 400);
		Steps(180);
		Check(Math.Abs(ball.Transform.Position.x - 1.75f) < 0.1f, "a shrinking picture pushes a body back in");
		camera.pixelPerfect = true;
		ScreenEdges2DSystem.PictureSize = .(1000, 600);
		Steps(180);
		Check(Math.Abs(ball.Transform.Position.y + 0.75f) < 0.03f, "a body rests at the full pixel-perfect view's bottom edge");
		walls.enabled = false;
		Steps(120);
		Check(ball.Transform.Position.y < -3, "switched-off edges let the body leave");
		scene.StopPlay();
		ScreenEdges2DSystem.PictureSize = before;
	}

	public static int Run()
	{
		sFailed = 0;
		Template();
		Picking();
		Framing();
		ScreenEdges();
		Console.WriteLine(sFailed == 0 ? "D5b 2D template/picking/framing RESULT PASS" : scope $"D5b 2D template/picking/framing RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
