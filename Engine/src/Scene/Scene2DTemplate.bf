using System;

namespace Tallow;

/// The starting content of a new 2D scene, shared by the editor's Scene menu and the headless
/// gate: a pixel-perfect orthographic camera and one sprite on the shared GameObject,
/// Transform and component workflow. Physics uses world XY with +Y up.
static class Scene2DTemplate
{
	public static void Build(Scene scene)
	{
		scene.Clear();
		let camera = scene.CreateGameObject("Main Camera");
		let view = camera.AddComponent<Camera>();
		view.orthographic = true;
		// 320x180 at 100 reference pixels per metre: half the reference picture's height.
		view.orthographicSize = 0.9f;
		view.pixelPerfect = true;
		// Sprites sit on the world XY plane facing +Z, so the camera looks forward from -Z.
		camera.Transform.Position = .(0, 0, -10);

		let sprite = scene.CreateGameObject("Sprite");
		let renderer = sprite.AddComponent<SpriteRenderer>();
		renderer.size = .(1, 1);
		renderer.color = .FromBytes(90, 160, 230);
		sprite.AddComponent<Rigidbody2D>();
		sprite.AddComponent<Collider2D>();
	}
}
