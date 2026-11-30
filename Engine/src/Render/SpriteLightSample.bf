using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D8c: writes the lit sprite sample (`--sprite-light-sample <project folder>`, no window): three sprites with flat,
/// sloped and detailed normal maps made with the D8a tools, and a scene lighting them. The output is committed as
/// tests/fixtures/2d-lit-sprites.
static class SpriteLightSample
{
	public const int32 Size = 64;
	public static StringView[3] Names = .("flat", "sloped", "detailed");
	/// Where each sprite stands along X; each is 2 metres square.
	public const float Spacing = 2.5f;

	/// The grey height picture each normal map is generated from.
	static float Height(int which, int x, int y)
	{
		let px = (x + 0.5f) / Size * 2 - 1, py = (y + 0.5f) / Size * 2 - 1;
		switch (which)
		{
		case 1: // A pyramid: four flat faces leaning left, right, up and down.
			return 1 - Math.Max(Math.Abs(px), Math.Abs(py));
		case 2: // Courses of bricks, each with a stud.
			let row = y / 16;
			let bx = (x + (row % 2) * 16) % 32, by = y % 16;
			if (bx < 2 || by < 2)
				return 0;
			let dx = bx - 17.0f, dy = by - 9.0f;
			return 0.5f + 0.5f * Math.Max(1 - (dx * dx + dy * dy) / 25.0f, 0);
		default:
			return 0.5f;
		}
	}

	static bool Export(ImageDocument document, StringView folder, StringView name, String error)
	{
		// Export writes <name>.png and its .import beside the document path it is given.
		return document.Export(scope $"{folder}/{name}.timage", error, null);
	}

	static bool WriteSprite(int which, StringView folder, NormalYConvention convention, StringView normalName, String error)
	{
		let name = Names[which];
		let heights = scope uint8[Size * Size * 4];
		let colour = scope ImageDocument(Size, Size);
		let albedo = colour.AddRasterLayer("colour");
		for (int y < Size)
			for (int x < Size)
			{
				let at = (y * Size + x) * 4;
				let h = Height(which, x, y);
				let level = (uint8)Math.Round(h * 255);
				heights[at] = level; heights[at + 1] = level; heights[at + 2] = level; heights[at + 3] = 255;
				// Plain colours, so the captures show the lighting; the brick joints are darker.
				let p = albedo.pixels.Ptr + at;
				if (which == 0) { p[0] = 120; p[1] = 168; p[2] = 200; }
				else if (which == 1) { p[0] = 200; p[1] = 170; p[2] = 120; }
				else if (h == 0) { p[0] = 120; p[1] = 112; p[2] = 104; }
				else { p[0] = 196; p[1] = 108; p[2] = 84; }
				p[3] = 255;
			}
		colour.exportSettings.texture.Filter = .Nearest;
		colour.exportSettings.texture.Content = .Color;
		if (!Export(colour, folder, name, error))
			return false;

		NormalMapSettings settings = .();
		settings.convention = convention;
		// For the pyramid, a height step of 1/32 per pixel at strength 32 is a 45 degree face.
		settings.strength = which == 1 ? 32 : 6;
		let pixels = scope List<uint8>();
		if (!NormalMap.Generate(heights, Size, Size, settings, pixels, error))
			return false;
		let normals = scope ImageDocument(Size, Size);
		let layer = normals.AddRasterLayer("normals");
		Internal.MemCpy(layer.pixels.Ptr, pixels.Ptr, pixels.Count);
		normals.exportSettings.texture.Filter = .Nearest;
		normals.exportSettings.texture.Content = .Normal;
		normals.exportSettings.texture.NormalY = convention;
		return Export(normals, folder, normalName, error);
	}

	/// Writes the pictures into `folder`: every sprite and its OpenGL normal map, and the pyramid's map stored
	/// DirectX style for the render gate.
	public static bool WritePictures(StringView folder, String error)
	{
		if (Directory.CreateDirectory(folder) case .Err)
		{
			error.AppendF("Cannot create {}.", folder);
			return false;
		}
		for (int which < 3)
			if (!WriteSprite(which, folder, .OpenGL, scope $"{Names[which]}_n", error))
				return false;
		return WriteSprite(1, folder, .DirectX, "sloped_directx_n", error);
	}

	static void BuildScene(Scene scene)
	{
		let cameraObject = scene.CreateGameObject("Camera");
		cameraObject.Transform.Position = .(0, 0, -10);
		var camera = cameraObject.AddComponent<Camera>();
		camera.orthographic = true;
		camera.orthographicSize = 2.5f;
		camera.renderMask = .Sprites;
		for (int which < 3)
		{
			let actor = scene.CreateGameObject(Names[which]);
			actor.Transform.Position = .((which - 1) * Spacing, 0, 0);
			var sprite = actor.AddComponent<SpriteRenderer>();
			sprite.texture = scope $"Sprites/{Names[which]}.png";
			sprite.normalMap = scope $"Sprites/{Names[which]}_n.png";
			sprite.size = .(2, 2);
			sprite.textureFilter = .Point;
			sprite.alphaMode = .Opaque;
			sprite.unlit = false;
			let lamp = scene.CreateGameObject(scope $"{Names[which]} lamp");
			lamp.Transform.Position = .((which - 1) * Spacing + 0.7f, -0.5f, 0);
			var point = lamp.AddComponent<Light2D>();
			point.color = .(1, 0.75f, 0.45f, 1);
			point.intensity = 0.8f;
			point.range = 2;
			point.height = 0.4f;
		}
		var ambient = scene.CreateGameObject("Ambient").AddComponent<Light2D>();
		ambient.type = .Global;
		ambient.color = .(0.55f, 0.65f, 1, 1);
		ambient.intensity = 0.3f;
		let sunObject = scene.CreateGameObject("Sun");
		// Travelling down, right and into the picture: it comes from the upper left.
		sunObject.Transform.Rotation = Quaternion.LookRotation(.(0.5f, -0.5f, 0.707f), .(0, 1, 0));
		var sun = sunObject.AddComponent<Light2D>();
		sun.type = .Directional;
		sun.intensity = 0.7f;
	}

	/// Writes the whole sample project.
	public static int Write(StringView project)
	{
		let error = scope String();
		if (!WritePictures(scope $"{project}/src/Sprites", error))
		{
			Console.WriteLine(scope $"D8c sample: {error}");
			return 1;
		}
		let scene = scope Scene();
		BuildScene(scene);
		let text = scope String();
		SceneSerializer.Save(scene, text);
		Directory.CreateDirectory(scope $"{project}/src/Scenes").IgnoreError();
		if (File.WriteAllText(scope $"{project}/src/Scenes/Lit.tscene", text) case .Err ||
			File.WriteAllText(scope $"{project}/project.tallow",
				"name = LitSprites2D\nstartScene = Scenes/Lit.tscene\nwindowWidth = 960\nwindowHeight = 540\ncsharpRuntime = jit\n") case .Err)
		{
			Console.WriteLine("D8c sample: cannot write the project");
			return 1;
		}
		Console.WriteLine(scope $"D8c sample written to {project}");
		return 0;
	}
}
