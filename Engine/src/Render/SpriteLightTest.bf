using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D8c headless gate (part of `--render2d-test`): Light 2D and lit sprite data, persistence, normal map choice, sprite
/// frames, light gathering, the shading model and batching. The pixels are `--sprite-light-test` (SpriteLightRenderApp).
static class SpriteLightTest
{
	static int sFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D8c sprite-light: {what}"); }
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 1.0e-4f;
	static bool Near(Vector3 a, Vector3 b) => Near(a.x, b.x) && Near(a.y, b.y) && Near(a.z, b.z);

	static void Authoring()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("lit sprite");
		var sprite = actor.AddComponent<SpriteRenderer>();
		Check(sprite.unlit && sprite.normalMap.IsEmpty && sprite.normalStrength == 1, "a sprite is unlit and flat by default");
		let lamp = scene.CreateGameObject("lamp").AddComponent<Light2D>();
		Check(lamp && lamp.type == .Point && lamp.color.r == 1 && lamp.color.g == 1 && lamp.color.b == 1 && lamp.intensity == 1 &&
			lamp.range == 5 && lamp.height == 1, "a Light 2D starts as a white point light");

		sprite.unlit = false; sprite.normalMap = "Art/rock_n.png"; sprite.normalStrength = 0.5f;
		lamp.type = .Directional; lamp.color = .(0.25f, 0.5f, 0.75f, 1); lamp.intensity = 2; lamp.range = 8; lamp.height = 0.25f;
		let saved = scope String(); SceneSerializer.Save(scene, saved);
		Check(saved.Contains("Tallow.Light2D"), "2D light settings are saved as a named block");
		let restored = scope Scene();
		if (!SceneSerializer.Load(restored, saved) || restored.Find("lamp") == null || restored.Find("lit sprite") == null)
		{
			Check(false, "load a lit sprite scene");
			return;
		}
		let again = scope String(); SceneSerializer.Save(restored, again);
		Check(saved == again, "lit settings survive a canonical scene round trip");
		let back = restored.Find("lit sprite").GetComponent<SpriteRenderer>();
		Check(!back.unlit && back.normalMap == "Art/rock_n.png" && back.normalStrength == 0.5f, "the sprite's lit fields are restored");
		let light = restored.Find("lamp").GetComponent<Light2D>();
		Check(light.type == .Directional && light.color.r == 0.25f && light.color.b == 0.75f && light.intensity == 2 && light.range == 8 &&
			light.height == 0.25f, "the light's fields are restored");

		SpriteRendererData data = .();
		data.region = .(0, 0, 32, 32);
		data.normalStrength = 0;
		Check(SpriteRenderer2D.Validate(data) == .None, "normal strength 0 is valid");
		data.normalStrength = -1;
		Check(SpriteRenderer2D.Validate(data) == .InvalidNormalStrength, "a negative normal strength is invalid");
		data.normalStrength = float.NaN;
		Check(SpriteRenderer2D.Validate(data) == .InvalidNormalStrength, "a NaN normal strength is invalid");
	}

	static void NormalMaps()
	{
		let material = Material.Create("D8c/sprite-lit.tmat");
		material.normalMap.Set("D8c/material_n.png");
		material.normalStrength = 0.5f;
		SpriteRendererData data = .();
		let path = scope String();
		SpriteLighting.NormalMapOf(data, path, var strength);
		Check(path.IsEmpty, "a sprite with no map and no material is flat");
		data.material = "D8c/sprite-lit.tmat";
		data.normalStrength = 3;
		SpriteLighting.NormalMapOf(data, path, out strength);
		Check(path == "D8c/material_n.png" && Near(strength, 1.5f), "the material's normal map and both strengths apply");
		data.normalMap = "D8c/own_n.png";
		SpriteLighting.NormalMapOf(data, path, out strength);
		Check(path == "D8c/own_n.png" && strength == 3, "the sprite's own normal map wins over the material's");
		data.normalMap = default;
		data.material = "D8c/no-such-material.tmat";
		SpriteLighting.NormalMapOf(data, path, out strength);
		Check(path.IsEmpty, "a missing material leaves the sprite flat");
		Check(material.normalMap == "D8c/material_n.png" && material.normalStrength == 0.5f, "the shared material is not changed");
	}

	static void Frames()
	{
		CameraData camera = .();
		camera.position = .(0, 0, -10);
		camera.forward = .(0, 0, 1);
		camera.orthographic = true;
		SpriteRendererData data = .();
		Matrix4 Pose(Vector3 position, Quaternion rotation, Vector3 size)
		{
			let scene = scope Scene();
			let actor = scene.CreateGameObject("pose");
			actor.Transform.Position = position;
			actor.Transform.Rotation = rotation;
			actor.Transform.LocalScale = size;
			return actor.Transform.LocalToWorld;
		}
		let flat = Pose(.Zero, .Identity, .(1, 1, 1));
		var frame = SpriteLighting.Frame(data, flat, camera, .Zero);
		Check(Near(frame.tangent, .(1, 0, 0)) && Near(frame.bitangent, .(0, 1, 0)) && Near(frame.normal, .(0, 0, -1)),
			"an upright sprite: red right, green up, blue towards the camera");
		data.flipX = true;
		frame = SpriteLighting.Frame(data, flat, camera, .Zero);
		Check(Near(frame.tangent, .(-1, 0, 0)) && Near(frame.bitangent, .(0, 1, 0)) && Near(frame.normal, .(0, 0, -1)),
			"flip X turns red with the picture");
		data.flipX = false; data.flipY = true;
		frame = SpriteLighting.Frame(data, flat, camera, .Zero);
		Check(Near(frame.tangent, .(1, 0, 0)) && Near(frame.bitangent, .(0, -1, 0)), "flip Y turns green with the picture");
		data.flipY = false;
		frame = SpriteLighting.Frame(data, Pose(.Zero, Quaternion.Euler(0, 0, 90), .(1, 1, 1)), camera, .Zero);
		Check(Near(frame.tangent, .(0, 1, 0)) && Near(frame.bitangent, .(-1, 0, 0)) && Near(frame.normal, .(0, 0, -1)),
			"rotation turns the frame with the sprite");
		frame = SpriteLighting.Frame(data, Pose(.Zero, .Identity, .(-2, 3, 1)), camera, .Zero);
		Check(Near(frame.tangent, .(-1, 0, 0)) && Near(frame.bitangent, .(0, 1, 0)) && Near(frame.normal, .(0, 0, -1)),
			"negative scale mirrors the frame, whose lengths stay one");
		var behind = camera;
		behind.position = .(0, 0, 10); behind.forward = .(0, 0, -1);
		frame = SpriteLighting.Frame(data, flat, behind, .Zero);
		Check(Near(frame.normal, .(0, 0, 1)), "seen from behind, the visible side is the one lit");
		var perspective = camera;
		perspective.orthographic = false; perspective.position = .(0, 0, 10);
		frame = SpriteLighting.Frame(data, flat, perspective, .Zero);
		Check(Near(frame.normal, .(0, 0, 1)), "a perspective camera's side is judged from its position");
		frame = SpriteLighting.Frame(data, Pose(.Zero, .Identity, .(0, 0, 0)), camera, .Zero);
		Check(Near(frame.tangent.Length, 1) && Near(frame.bitangent.Length, 1) && Near(frame.normal.Length, 1), "a zero-size sprite has a finite frame");
	}

	static void Lights()
	{
		let scene = scope Scene();
		CameraData camera = .();
		camera.position = .(0, 0, -10);
		camera.view = Matrix4.LookAt(.(0, 0, -10), .Zero, .(0, 1, 0));
		camera.projection = Matrix4.Ortho(-5, 5, -5, 5, 0.1f, 100, false);
		let frustum = Frustum(camera.projection * camera.view, false);
		Light2D Add(StringView name, Light2DType type, Vector3 position, float intensity = 1)
		{
			let actor = scene.CreateGameObject(name);
			actor.Transform.Position = position;
			var light = actor.AddComponent<Light2D>();
			light.type = type;
			light.intensity = intensity;
			return light;
		}
		SpriteLightSet set = default;
		SpriteLighting.Gather(scene, camera, frustum, null, ref set);
		Check(set.count == 0 && set.ambient == .Zero, "a scene with no 2D light gives no light");

		var ambient = Add("ambient", .Global, .(200, 0, 0), 0.5f);
		ambient.color = .(1, 0, 0.5f, 1);
		Add("ambient two", .Global, .Zero, 0.25f);
		Add("far", .Point, .(4, 0, 0));
		Add("near", .Point, .(1, 0, -9));
		Add("reaches in", .Point, .(8, 0, 0)).range = 4;
		Add("out of reach", .Point, .(20, 0, 0)).range = 4;
		Add("dark", .Point, .Zero, 0);
		Add("no range", .Point, .Zero).range = 0;
		Add("off", .Point, .Zero).enabled = false;
		Add("inactive", .Point, .Zero).GameObject.SetActive(false);
		let sun = Add("sun", .Directional, .(500, 0, 0));
		sun.GameObject.Transform.Rotation = Quaternion.LookRotation(.(-0.6f, 0, 0.8f), .(0, 1, 0));
		SpriteLighting.Gather(scene, camera, frustum, null, ref set);
		Check(Near(set.ambient, .(0.75f, 0.25f, 0.25f + 0.5f * Math.Pow(0.5f, 2.2f))), "global lights add up in linear colour, wherever they are");
		Check(set.count == 4 && set.dropped == 0, "disabled, dark, rangeless and out-of-view lights take no place");
		Check(set.lights[0].position.w == 0 && Near(Vector3(set.lights[0].position.x, set.lights[0].position.y, set.lights[0].position.z), .(0.6f, 0, -0.8f)),
			"directional lights come first, pointing back along their forward");
		Check(set.lights[1].position.x == 1 && set.lights[2].position.x == 4 && set.lights[3].position.x == 8 && set.lights[3].position.w == 4,
			"point lights reaching into view follow, nearest the camera first");
		SpriteLightSet second = default;
		SpriteLighting.Gather(scene, camera, frustum, null, ref second);
		Check(Internal.MemCmp(&set, &second, sizeof(SpriteLightSet)) == 0, "the same scene gathers the same lights");

		for (int i < 20)
			Add(scope $"crowd {i}", .Point, .(0, 0, i));
		SpriteLighting.Gather(scene, camera, frustum, null, ref set);
		Check(set.count == SpriteLighting.MaxLights && set.dropped == 8 && set.lights[0].position.w == 0 && set.lights[1].position.z == -9,
			"past the limit the farthest point lights are left out");

		// The model fs_sprite_lit.sc follows.
		SpriteFrame frame;
		frame.tangent = .(1, 0, 0); frame.bitangent = .(0, 1, 0); frame.normal = .(0, 0, -1);
		SpriteLightSet one = default;
		one.ambient = .(0.1f, 0.2f, 0.3f);
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)), .(0.1f, 0.2f, 0.3f)), "ambient light ignores the normal");
		one.ambient = .Zero; one.count = 1;
		one.lights[0].position = .(0, 0, -1, 0); one.lights[0].color = .(1, 1, 1, 0);
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x, 1), "a light head on shows the full colour");
		one.lights[0].position = .(0.8f, 0, -0.6f, 0);
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x, 0.6f), "a flat sprite follows the cosine of the angle");
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0.8f, 0, 0.6f)).x, 1), "a normal leaning right catches a light from the right");
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(-0.8f, 0, 0.6f)).x, 0), "a normal leaning away is dark");
		one.lights[0].position = .(0.6f, 0, 0.8f, 0);
		Check(SpriteLighting.Shade(one, frame, .Zero, .(1, 0, 0)).x == 0, "a light behind the sprite does not reach its front");
		one.lights[0].position = .(0, 0, -2, 4); one.lights[0].color = .(1, 1, 1, 0);
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x, 0.5625f), "a point light fades as (1 - (d/range)^2)^2");
		one.lights[0].position = .(0, 0, -4, 4);
		Check(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x == 0, "a point light ends at its range");
		one.lights[0].position = .(2, 0, 0, 4); one.lights[0].color = .(1, 1, 1, 0);
		Check(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x == 0, "a light in the sprite's plane with no height grazes it");
		one.lights[0].color.w = 2;
		Check(Near(SpriteLighting.Shade(one, frame, .Zero, .(0, 0, 1)).x, 0.5625f * Math.Sqrt(0.5f)), "height lifts the light without changing its reach");

		let spotScene = scope Scene();
		let lamp = spotScene.CreateGameObject("lamp");
		lamp.Transform.Position = .(0, 2, 0);
		var spot = lamp.AddComponent<Light2D>();
		spot.type = .Spot;
		spot.range = 4;
		SpriteLightSet aimed = default;
		SpriteLighting.Gather(spotScene, camera, frustum, null, ref aimed);
		Check(aimed.count == 1 && SpriteLighting.Shade(aimed, frame, .Zero, .(0, 0, 1)).x > 0, "a spot light shines down");
		Check(SpriteLighting.Shade(aimed, frame, .(2, 2, 0), .(0, 0, 1)).x == 0, "a spot light stays in its cone");
		lamp.Transform.EulerAngles = .(0, 0, 90);
		SpriteLighting.Gather(spotScene, camera, frustum, null, ref aimed);
		Check(SpriteLighting.Shade(aimed, frame, .(2, 2, 0), .(0, 0, 1)).x > 0 && SpriteLighting.Shade(aimed, frame, .Zero, .(0, 0, 1)).x == 0,
			"turning a spot light about Z turns its beam");
	}

	static void Batches()
	{
		let scene = scope Scene();
		let view = scope RenderView(10);
		CameraData camera = .();
		camera.position = .(0, 0, -10);
		camera.forward = .(0, 0, 1);
		camera.orthographic = true;
		camera.view = Matrix4.LookAt(.(0, 0, -10), .Zero, .(0, 1, 0));
		camera.projection = Matrix4.Ortho(-5, 5, -5, 5, 0.1f, 100, false);
		let frustum = Frustum(camera.projection * camera.view, false);
		scene.CreateGameObject("ambient").AddComponent<Light2D>().type = .Global;
		for (int i < 3)
		{
			let actor = scene.CreateGameObject(scope $"sprite {i}");
			actor.Transform.Position = .(i * 1.5f - 1.5f, 0, 0);
			var sprite = actor.AddComponent<SpriteRenderer>();
			sprite.region = .(0, 0, 100, 50);
			sprite.sortingOrder = (int32)i;
		}
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.BatchCount == 1 && !SpritePass.BatchLit(0) &&
			SpritePass.Lights.ambient == .Zero, "unlit sprites batch as before and gather no light");
		var first = scene.Find("sprite 0").GetComponent<SpriteRenderer>();
		var second = scene.Find("sprite 1").GetComponent<SpriteRenderer>();
		var third = scene.Find("sprite 2").GetComponent<SpriteRenderer>();
		first.unlit = false; second.unlit = false;
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.BatchCount == 2 && SpritePass.BatchLit(0) && !SpritePass.BatchLit(1) &&
			SpritePass.Lights.ambient == .(1, 1, 1), "lit sprites with one frame batch together, apart from unlit ones");
		second.flipX = true;
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.BatchCount == 3 &&
			SpritePass.BatchFrame(1).tangent == .(-1, 0, 0), "a flipped lit sprite needs its own batch");
		second.flipX = false; third.unlit = false;
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.BatchCount == 1, "a headless or missing normal map leaves lit sprites alike");
	}

	public static int Run()
	{
		sFailed = 0;
		Authoring();
		NormalMaps();
		Frames();
		Lights();
		Batches();
		Console.WriteLine(scope $"D8c sprite-light RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
