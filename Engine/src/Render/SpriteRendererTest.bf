using System;
using System.Collections;

namespace Tallow;

/// D4a gate: Sprite Renderer authoring data, validation, geometry, ordering and persistence.
static class SpriteRendererTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D4 sprite-authoring: {what}"); }
	}

	static void Persistence()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("sprite actor");
		actor.Transform.Position = .(3, -2, 0.5f);
		let sprite = actor.AddComponent<SpriteRenderer>();
		Check(sprite && sprite.ValidationError == .None && sprite.texture.IsEmpty &&
			sprite.pivot == Vector2(0.5f, 0.5f) && sprite.pixelsPerUnit == 100 &&
			sprite.pixelSnapping == .Inherit && sprite.alphaMode == .Straight && sprite.unlit,
			"shared registry applies typed sprite defaults");
		sprite.texture = "Art/plain.png"; sprite.region = .(8, 16, 100, 50); sprite.sourceSize = .(120, 60);
		sprite.color = .(0.25f, 0.5f, 0.75f, 0.5f); sprite.material = "Art/sprite-unlit.tmat";
		sprite.flipX = true; sprite.flipY = true; sprite.pivot = .(0, 1); sprite.size = .(2, 1);
		sprite.pixelsPerUnit = 50; sprite.sortingLayer = 3; sprite.sortingOrder = -7;
		sprite.pixelSnapping = .On; sprite.alphaMode = .Cutout; sprite.unlit = false;
		sprite.cutoff = 0.25f; sprite.textureFilter = .Point;
		Check(sprite.ValidationError == .None, "authored sprite settings are valid");
		let entity = actor.Entity;
		int matches = 0;
		let query = scope Query<SpriteRendererData>(scene.World);
		for (var chunk in query)
			for (let found in chunk.Entities) { Check(found == entity, "sprite query keeps original identity"); matches++; }
		Check(matches == 1 && sprite.GameObject == actor, "sprite data lives on the one entity, not a proxy object");

		let saved = scope String(); SceneSerializer.Save(scene, saved);
		Check(saved.Contains("Tallow.SpriteRenderer"), "sprite settings are saved as a named block");
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, saved), "load sprite scene");
		let loaded = restored.Find("sprite actor");
		if (loaded == null) { Check(false, "loaded sprite actor"); return; }
		let again = scope String(); SceneSerializer.Save(restored, again);
		Check(saved == again, "settings survive a canonical scene round trip");
		let back = loaded.GetComponent<SpriteRenderer>();
		Check(back.texture == "Art/plain.png" && back.region == Vector4(8, 16, 100, 50) &&
			back.sourceSize == Vector2(120, 60) && back.color.r == 0.25f && back.color.g == 0.5f &&
			back.color.b == 0.75f && back.color.a == 0.5f &&
			back.material == "Art/sprite-unlit.tmat" && back.flipX && back.flipY &&
			back.pivot == Vector2(0, 1) && back.size == Vector2(2, 1) && back.pixelsPerUnit == 50 &&
			back.sortingLayer == 3 && back.sortingOrder == -7 && back.pixelSnapping == .On &&
			back.alphaMode == .Cutout && back.unlit == false &&
			back.cutoff == 0.25f && back.textureFilter == .Point, "every authored field is restored, not clamped");
		Check(loaded.Transform.Position == Vector3(3, -2, 0.5f), "off-plane sprite pose is unchanged");
		back.enabled = false;
		let disabled = scope String(); SceneSerializer.Save(restored, disabled);
		let reloaded = scope Scene();
		Check(SceneSerializer.Load(reloaded, disabled) && !reloaded.Find("sprite actor").GetComponent<SpriteRenderer>().enabled,
			"disabled sprite state persists");
	}

	static void Validation()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("invalid sprite");
		let sprite = actor.AddComponent<SpriteRenderer>();
		sprite.schemaVersion = 2;
		Check(sprite.ValidationError == .UnsupportedSchema, "unsupported schema is refused, not repaired");
		sprite.schemaVersion = 1;
		sprite.region = .(0, 0, -1, 10);
		Check(sprite.ValidationError == .InvalidRegion, "negative region size rejected");
		sprite.region = .(0, 0, 0, 0);
		sprite.sourceSize = .(10, -5);
		Check(sprite.ValidationError == .InvalidSize, "negative source size rejected");
		sprite.sourceSize = .Zero; sprite.pivot = .(float.NaN, 0.5f);
		Check(sprite.ValidationError == .InvalidPivot, "nonfinite pivot rejected");
		sprite.pivot = .(0.5f, 0.5f); sprite.size = .(-1, 0);
		Check(sprite.ValidationError == .InvalidSize, "negative explicit size rejected");
		sprite.size = .Zero; sprite.pixelsPerUnit = 0;
		Check(sprite.ValidationError == .InvalidPixelsPerUnit, "zero pixels per unit rejected");
		sprite.pixelsPerUnit = float.PositiveInfinity;
		Check(sprite.ValidationError == .InvalidPixelsPerUnit, "nonfinite pixels per unit rejected");
		sprite.pixelsPerUnit = 100; sprite.cutoff = float.NaN;
		Check(sprite.ValidationError == .InvalidCutoff, "nonfinite cutout threshold rejected");
		sprite.cutoff = 0.5f; sprite.color.a = float.NaN;
		Check(sprite.ValidationError == .InvalidColor, "nonfinite tint rejected");
		let saved = scope String(); SceneSerializer.Save(scene, saved);
		let restored = scope Scene(); SceneSerializer.Load(restored, saved);
		Check(restored.Find("invalid sprite").GetComponent<SpriteRenderer>().ValidationError == .InvalidColor,
			"invalid configuration stays editable through persistence");
	}

	static void Geometry()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("geometry");
		let sprite = actor.AddComponent<SpriteRenderer>();
		sprite.region = .(0, 0, 100, 50);
		Check(sprite.SourceSize == Vector2(100, 50) && sprite.NaturalSize == Vector2(1, 0.5f),
			"a 100x50 region is 1x0.5 m at 100 pixels per unit");
		sprite.pixelsPerUnit = 50;
		Check(sprite.NaturalSize == Vector2(2, 1), "pixels per unit scales the natural size");
		sprite.sourceSize = .(200, 100);
		Check(sprite.SourceSize == Vector2(200, 100) && sprite.NaturalSize == Vector2(4, 2),
			"untrimmed source size drives the pivot and natural size");
		sprite.size = .(3, 0);
		Check(sprite.WorldSize == Vector2(3, 2), "explicit size overrides one axis only");
		sprite.size = .Zero; sprite.pivot = .(0, 0);
		Check(sprite.PivotOffset == Vector2(0, 0) && sprite.WorldBounds.Size == Vector3(4, 2, 0),
			"bottom-left pivot puts the quad from the origin");
		sprite.pivot = .(0.5f, 0.5f);
		Check(sprite.PivotOffset == Vector2(2, 1) && sprite.WorldBounds.Center == Vector3(0, 0, 0),
			"centred pivot centres the quad on the object");
		sprite.pivot = .(2, 2);
		Check(sprite.PivotOffset == Vector2(8, 4), "pivots outside [0, 1] stay allowed");
		sprite.pivot = .(0.5f, 0.5f); sprite.flipX = true; sprite.flipY = true;
		Check(sprite.NaturalSize == Vector2(4, 2) && sprite.WorldBounds.Size == Vector3(4, 2, 0),
			"flip changes neither size nor bounds");
		actor.Transform.Position = .(10, 20, 30);
		Check(sprite.WorldBounds.Center == Vector3(10, 20, 30), "bounds follow the Transform");
	}

	static void Ordering()
	{
		// Ascending layer then order, then far to near, then object ID, then slot.
		SpriteSortKey a = .(); a.layer = 0; a.order = 0; a.depth = 5; a.id = 2;
		SpriteSortKey b = .(); b.layer = 0; b.order = 0; b.depth = 5; b.id = 1;
		SpriteSortKey c = .(); c.layer = 0; c.order = 0; c.depth = 9; c.id = 9;
		SpriteSortKey d = .(); d.layer = 0; d.order = 2; d.depth = 100; d.id = 0;
		SpriteSortKey e = .(); e.layer = 1; e.order = 0; e.depth = 0; e.id = 0;
		SpriteSortKey f = .(); f.layer = 0; f.order = 2; f.depth = 100; f.id = 0; f.slot = 1;
		let keys = scope List<SpriteSortKey>();
		keys.Add(a); keys.Add(b); keys.Add(c); keys.Add(d); keys.Add(e); keys.Add(f);
		keys.Sort(scope (x, y) => x.Compare(y));
		// Layer 1 last. Order 0: farthest first, then the depth tie by ID (b before a). Order 2: the slot tie.
		Check(keys[0].Compare(c) == 0 && keys[1].Compare(b) == 0 && keys[2].Compare(a) == 0 &&
			keys[3].Compare(d) == 0 && keys[4].Compare(f) == 0 && keys[5].Compare(e) == 0,
			"overlapping sprites sort stably by layer, order, depth, ID and slot");
		Check(a.Compare(a) == 0 && a.Compare(b) > 0, "the comparator is a total order");
	}

	/// D4b: the pass's UV mapping, state selection and the gather's culling, order and batching. No graphics device:
	/// the pass's CPU side is what is checked here; the draw itself is D4c's windowed verification.
	static void RenderPass()
	{
		SpriteRendererData data = .();
		data.region = .(8, 16, 100, 50);
		let uv = SpritePass.UvRect(data, .(256, 128));
		Check(Math.Abs(uv.x - 0.03125f) < 1e-6f && Math.Abs(uv.y - 0.875f) < 1e-6f &&
			Math.Abs(uv.z - 0.421875f) < 1e-6f && Math.Abs(uv.w - 0.484375f) < 1e-6f,
			"atlas region maps to texture coordinates with the image bottom at v 1");
		data.flipX = true; data.flipY = true;
		let flipped = SpritePass.UvRect(data, .(256, 128));
		Check(flipped.x == uv.z && flipped.z == uv.x && flipped.y == uv.w && flipped.w == uv.y,
			"flips swap the edges without moving the quad");
		SpriteRendererData whole = .();
		let wholeUv = SpritePass.UvRect(whole, .(256, 128));
		Check(wholeUv == Vector4(0, 1, 1, 0), "no region and an unknown picture draw the whole image");

		Check((SpritePass.StateFor(.Opaque) & Gfx.StateWriteZ) != 0 && (SpritePass.StateFor(.Opaque) & SpritePass.StateBlendSprite) == 0,
			"opaque sprites write depth and do not blend");
		Check((SpritePass.StateFor(.Straight) & Gfx.StateWriteZ) == 0 && (SpritePass.StateFor(.Straight) & SpritePass.StateBlendSprite) != 0,
			"straight and cutout sprites blend without writing depth");
		Check((SpritePass.StateFor(.Cutout) & Gfx.StateWriteZ) == 0, "cutout sprites do not write depth");

		let scene = scope Scene();
		let view = scope RenderView(10);
		CameraData camera = .();
		camera.view = Matrix4.LookAt(.(0, 0, -10), .Zero, .(0, 1, 0));
		camera.projection = Matrix4.Ortho(-5, 5, -5, 5, 0.1f, 100, false);
		let frustum = Frustum(camera.projection * camera.view, false);
		let far = scene.CreateGameObject("far");
		far.Transform.Position = .(0, 0, 2);
		far.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		let near = scene.CreateGameObject("near");
		near.Transform.Position = .(0, 0, 0);
		near.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		let ordered = scene.CreateGameObject("ordered");
		ordered.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		ordered.GetComponent<SpriteRenderer>().sortingOrder = 1;
		let layered = scene.CreateGameObject("layered");
		layered.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		layered.GetComponent<SpriteRenderer>().sortingLayer = 1;
		let outside = scene.CreateGameObject("outside");
		outside.Transform.Position = .(100, 0, 0);
		outside.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		Check(SpritePass.Gather(scene, camera, frustum, view), "the gather finds sprites in view");
		Check(SpritePass.GatheredCount == 4, "the sprite outside the frustum is culled");
		if (SpritePass.GatheredCount == 4)
			Check(SpritePass.SortKeyAt(0).id == far.Id && SpritePass.SortKeyAt(1).id == near.Id &&
				SpritePass.SortKeyAt(2).id == ordered.Id && SpritePass.SortKeyAt(3).id == layered.Id,
				"sprites draw by layer, order, far-to-near depth, then ID");
		Check(SpritePass.BatchCount == 1, "adjacent sprites sharing a texture and state are one batch");
		scene.Find("layered").GetComponent<SpriteRenderer>().alphaMode = .Opaque;
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.BatchCount == 2,
			"a different alpha mode starts a new batch");
	}

	/// D12c: a material with a custom (mesh) shader draws the error sprite; the standard shader and a missing
	/// material do not. The geometry and sort order stay the sprite's own.
	static void ShaderDiagnostic()
	{
		let scene = scope Scene();
		let view = scope RenderView(10);
		CameraData camera = .();
		camera.view = Matrix4.LookAt(.(0, 0, -10), .Zero, .(0, 1, 0));
		camera.projection = Matrix4.Ortho(-5, 5, -5, 5, 0.1f, 100, false);
		let frustum = Frustum(camera.projection * camera.view, false);
		let material = Material.Create("D12c/mesh-shader.tmat");
		material.shader.Set("D12c/mesh.tshader");
		let sprite = scene.CreateGameObject("shaded").AddComponent<SpriteRenderer>();
		sprite.region = .(0, 0, 100, 50);
		sprite.color = .(0, 1, 0, 0.5f);
		sprite.unlit = false;
		sprite.material = "D12c/mesh-shader.tmat";
		let error = SpritePass.ErrorColor.ToABGR();
		Check(SpritePass.IncompatibleShader(sprite.Data) != null, "a custom mesh shader is incompatible with sprites");
		Check(SpritePass.Gather(scene, camera, frustum, view) && SpritePass.VertexCount == 6 &&
			SpritePass.VertexColorAt(0) == error && !SpritePass.BatchLit(0),
			"an incompatible shader draws the unlit error sprite on the sprite's own quad");
		material.shader.Clear();
		Check(SpritePass.IncompatibleShader(sprite.Data) == null &&
			SpritePass.Gather(scene, camera, frustum, view) && SpritePass.VertexColorAt(0) != error && SpritePass.BatchLit(0),
			"the standard shader draws the sprite again");
		sprite.material = "D12c/no-such-material.tmat";
		Check(SpritePass.IncompatibleShader(sprite.Data) == null, "a missing material is not a shader error");
		Check(sprite.color == .(0, 1, 0, 0.5f), "the error sprite never changes the authored tint");
	}

	/// D4c: the camera render mask, pixel-perfect compatibility and sprite snapping. No graphics device: the CPU
	/// side of each is checked; presentation is D4c2.
	static void Cameras()
	{
		let scene = scope Scene();
		let cameraObject = scene.CreateGameObject("2D camera");
		let camera = cameraObject.AddComponent<Camera>();
		Check(camera.renderMask == .Both && !camera.pixelPerfect && camera.referenceWidth == 320 &&
			camera.referenceHeight == 180 && camera.referencePixelsPerUnit == 100,
			"camera defaults draw both renderers at a 320x180 reference");

		CameraData both = .();
		Check(both.SeesMeshes && both.SeesSprites, "a default CameraData draws both (the editor's own views)");
		var meshOnly = both; meshOnly.renderMask = .Meshes;
		Check(meshOnly.SeesMeshes && !meshOnly.SeesSprites, "a Meshes mask skips sprites");
		var spriteOnly = both; spriteOnly.renderMask = .Sprites;
		Check(!spriteOnly.SeesMeshes && spriteOnly.SeesSprites, "a Sprites mask skips meshes");

		camera.orthographic = true;
		camera.pixelPerfect = true;
		cameraObject.Transform.Position = .(1.004f, -2.006f, -10);
		let data = camera.GetCameraData(16.0f / 9.0f);
		Check(data.pixelPerfect && !data.pixelPerfectIncompatible && data.SeesMeshes && data.SeesSprites,
			"an axis-aligned orthographic camera supports pixel-perfect");
		Check(data.position == Vector3(1, -2.01f, -10) && cameraObject.Transform.Position == Vector3(1.004f, -2.006f, -10),
			"the render camera quantizes to the reference grid without moving the Transform");
		cameraObject.Transform.Rotation = Quaternion.Euler(0, 0, 10);
		let tilted = camera.GetCameraData(16.0f / 9.0f);
		Check(!tilted.pixelPerfect && tilted.pixelPerfectIncompatible,
			"a tilted camera diagnoses pixel-perfect instead of switching to orthographic");
		cameraObject.Transform.Rotation = Quaternion.Identity;
		camera.orthographic = false;
		let perspective = camera.GetCameraData(16.0f / 9.0f);
		Check(!perspective.pixelPerfect && perspective.pixelPerfectIncompatible,
			"a perspective camera diagnoses pixel-perfect instead of switching to orthographic");

		camera.orthographic = true;
		camera.referenceWidth = 320; camera.referenceHeight = 180; camera.referencePixelsPerUnit = 100;
		let exact = camera.GetCameraData(1600, 900);
		Check(exact.letterbox && exact.referenceScale == 5 && Math.Abs(exact.aspect - 320.0f / 180.0f) < 1e-5f,
			"a 1600x900 picture presents the 320x180 reference at a whole-number 5x");
		let exactCorner = exact.projection.Project(.(1.6f, 0.9f, 0.1f));
		Check(Math.Abs(exactCorner.x - 1) < 1e-5f && Math.Abs(exactCorner.y - 1) < 1e-5f,
			"the reference box fills a picture that is an exact multiple of it");
		let odd = camera.GetCameraData(1366, 768);
		Check(odd.letterbox && odd.referenceScale == 4, "a non-multiple picture picks the largest whole-number scale");
		let oddCorner = odd.projection.Project(.(1.6f, 0.9f, 0.1f));
		Check(Math.Abs(oddCorner.x - 1280.0f / 1366.0f) < 1e-5f && Math.Abs(oddCorner.y - 720.0f / 768.0f) < 1e-5f,
			"a texel is exactly 4 pixels either way, with letterbox bars around the reference box");
		let tiny = camera.GetCameraData(300, 200);
		Check(!tiny.letterbox && tiny.referenceScale == 0 && tiny.pixelPerfect,
			"a picture smaller than the reference draws at normal resolution");
		let noSize = camera.GetCameraData(16.0f / 9.0f);
		Check(!noSize.letterbox && noSize.pixelPerfect && noSize.referenceWidth == 320,
			"the aspect-only camera has no pixel size to letterbox");

		CameraData pixel = .();
		pixel.view = Matrix4.LookAt(.Zero, .(0, 0, 1), .(0, 1, 0));
		pixel.pixelPerfect = true; pixel.referencePixelsPerUnit = 100;
		let at = pixel.view.TransformPoint(.(0.003f, 0.006f, 5));
		let snap = SpritePass.PixelSnapOffset(pixel, .(0.003f, 0.006f, 5));
		Check(Math.Abs((at.x + snap.x) - 0) < 1e-5f && Math.Abs((at.y + snap.y) - 0.01f) < 1e-5f,
			"snapping puts the camera-relative pivot on the pixel-edge grid");
		let tie = SpritePass.PixelSnapOffset(pixel, .(0.005f, -0.006f, 5));
		let tieAt = pixel.view.TransformPoint(.(0.005f, -0.006f, 5));
		Check(Math.Abs((tieAt.x + tie.x) - 0.01f) < 1e-5f && Math.Abs((tieAt.y + tie.y) - -0.01f) < 1e-5f,
			"snap ties go toward +infinity and negative values round the same way");

		SpriteRendererData settings = .();
		settings.pixelSnapping = .Inherit;
		Check(SpritePass.Snaps(settings, pixel), "Inherit snaps on a pixel-perfect camera");
		var noPixel = pixel; noPixel.pixelPerfect = false;
		Check(!SpritePass.Snaps(settings, noPixel), "Inherit leaves sprites alone on an ordinary camera");
		settings.pixelSnapping = .Off;
		Check(!SpritePass.Snaps(settings, pixel), "Off never snaps");
		settings.pixelSnapping = .On;
		Check(SpritePass.Snaps(settings, pixel) && !SpritePass.SnapUnsupported(settings, pixel),
			"On snaps on a pixel-perfect camera");
		Check(!SpritePass.Snaps(settings, noPixel) && SpritePass.SnapUnsupported(settings, noPixel),
			"On without a pixel-perfect camera diagnoses and draws unsnapped");

		let sprites = scope Scene();
		let view = scope RenderView(10);
		CameraData gatherCamera = .();
		gatherCamera.view = Matrix4.LookAt(.Zero, .(0, 0, 1), .(0, 1, 0));
		gatherCamera.projection = Matrix4.Ortho(-1.6f, 1.6f, -0.9f, 0.9f, 0.1f, 100, false);
		let frustum = Frustum(gatherCamera.projection * gatherCamera.view, false);
		let actor = sprites.CreateGameObject("snapped sprite");
		actor.Transform.Position = .(0.003f, 0, 5);
		actor.AddComponent<SpriteRenderer>().region = .(0, 0, 100, 50);
		gatherCamera.renderMask = .Meshes;
		Check(!SpritePass.Gather(sprites, gatherCamera, frustum, view), "a Meshes-only camera gathers no sprites");
		gatherCamera.renderMask = .Sprites;
		gatherCamera.pixelPerfect = true; gatherCamera.referencePixelsPerUnit = 100;
		Check(SpritePass.Gather(sprites, gatherCamera, frustum, view), "a Sprites-only camera gathers sprites");
		Check(SpritePass.GatheredCount == 1 && Math.Abs(SpritePass.VertexPositionAt(0).x - -0.5f) < 1e-5f,
			"the sprite quad is moved onto the grid");
		Check(actor.Transform.Position == Vector3(0.003f, 0, 5), "snapping never writes back into ECS");

		// A hand-authored scene (the editor and older scenes write text, not the serializer's own output).
		let authored = scope Scene();
		let authoredText = scope String();
		authoredText.Append("scene \"mask\"\nobject 1 parent 0 active 1 name \"camera\"\ntransform 0 0 0 0 0 0 1 1 1 1\ncomponent Tallow.Camera enabled 1\nfield renderMask 2\nfield pixelPerfect 1\n");
		Check(SceneSerializer.Load(authored, authoredText), "load a hand-written camera scene");
		let authoredCamera = authored.Find("camera").GetComponent<Camera>();
		Check(authoredCamera.renderMask == .Sprites && authoredCamera.pixelPerfect,
			"hand-written camera fields apply");

		let saveScene = scope Scene();
		let savedCamera = saveScene.CreateGameObject("save camera").AddComponent<Camera>();
		savedCamera.renderMask = .Sprites; savedCamera.pixelPerfect = true;
		savedCamera.referenceWidth = 640; savedCamera.referenceHeight = 360; savedCamera.referencePixelsPerUnit = 50;
		let saved = scope String(); SceneSerializer.Save(saveScene, saved);
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, saved), "load camera scene");
		let back = restored.Find("save camera").GetComponent<Camera>();
		Check(back.renderMask == .Sprites && back.pixelPerfect && back.referenceWidth == 640 &&
			back.referenceHeight == 360 && back.referencePixelsPerUnit == 50,
			"camera render mask and pixel settings survive a scene round trip");
	}

	/// D4c3: multiple cameras draw in priority order, each in its own viewport with its own clear policy, and an
	/// overlay keeps the picture of the cameras below it. No graphics device: the order, viewport and clear data are
	/// checked here; the composition itself is the windowed check in the evidence.
	static void Composition()
	{
		let scene = scope Scene();
		let low = scene.CreateGameObject("low").AddComponent<Camera>();
		let high = scene.CreateGameObject("high").AddComponent<Camera>();
		let middle = scene.CreateGameObject("middle").AddComponent<Camera>();
		Check(low.priority == 0 && low.viewport == Vector4(0, 0, 1, 1) && low.clear == .ColorAndDepth,
			"camera defaults draw first, the whole window, clearing colour and depth");
		high.priority = 5; middle.priority = -2;
		let order = scene.ViewCameras;
		Check(order.Count == 3 && order[0] == middle && order[1] == low && order[2] == high,
			"cameras draw from the lowest priority to the highest");
		high.priority = 0; middle.priority = 0;
		let tied = scene.ViewCameras;
		Check(tied.Count == 3 && tied[0].GameObject.Id > tied[1].GameObject.Id && tied[1].GameObject.Id > tied[2].GameObject.Id &&
			tied.Back == low,
			"equal priorities draw the newest camera first, so the oldest (the ViewCamera) is on top");
		middle.GameObject.SetActive(false);
		Check(scene.ViewCameras.Count == 2, "a switched-off camera draws nothing");
		middle.GameObject.SetActive(true);

		middle.viewport = .(0, 0.5f, 0.5f, 0.5f);
		middle.clear = .DepthOnly;
		middle.priority = 3;
		let data = middle.GetCameraData(16.0f / 9.0f);
		Check(data.priority == 3 && data.viewport == Vector4(0, 0.5f, 0.5f, 0.5f) && data.clear == .DepthOnly,
			"CameraData carries the camera's priority, viewport and clear policy");

		CameraData full = .();
		int32 x, y, w, h;
		full.ViewportPixels(1600, 900, out x, out y, out w, out h);
		Check(x == 0 && y == 0 && w == 1600 && h == 900, "a default CameraData covers the whole picture");
		CameraData.ViewportPixels(.(0.5f, 0.5f, 0.5f, 0.5f), 1600, 900, out x, out y, out w, out h);
		Check(x == 800 && y == 450 && w == 800 && h == 450, "a bottom-right half viewport is the bottom-right half in pixels");
		CameraData.ViewportPixels(.(0.25f, 0.25f, 0.5f, 0.5f), 1600, 900, out x, out y, out w, out h);
		Check(x == 400 && y == 225 && w == 800 && h == 450, "an inset viewport maps 0..1 from the top left");
		CameraData.ViewportPixels(.(0.9f, 0.9f, 0.5f, 0.5f), 1600, 900, out x, out y, out w, out h);
		Check(x == 1440 && y == 810 && w == 160 && h == 90, "a viewport running past the edge is clamped to the picture");

		CameraData baseData = .();
		Check(baseData.ClearFlags == (Gfx.ClearColor | Gfx.ClearDepth) && !baseData.Overlay,
			"ColorAndDepth clears colour and depth: a base camera");
		var depthOnly = baseData; depthOnly.clear = .DepthOnly;
		Check(depthOnly.ClearFlags == Gfx.ClearDepth && depthOnly.Overlay,
			"DepthOnly keeps the colour below and clears the depth: an overlay");
		var kept = baseData; kept.clear = .None;
		Check(kept.ClearFlags == 0 && kept.Overlay, "None keeps the picture and the depth below");

		let saveScene = scope Scene();
		let saved = saveScene.CreateGameObject("compose").AddComponent<Camera>();
		saved.priority = -3; saved.viewport = .(0.5f, 0, 0.5f, 1); saved.clear = .None;
		let text = scope String(); SceneSerializer.Save(saveScene, text);
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, text), "load composition scene");
		var back = restored.Find("compose").GetComponent<Camera>();
		Check(back.priority == -3 && back.viewport == Vector4(0.5f, 0, 0.5f, 1) && back.clear == .None,
			"priority, viewport and clear policy survive a scene round trip");

		let authored = scope Scene();
		let authoredText = scope String();
		authoredText.Append("scene \"stack\"\nobject 1 parent 0 active 1 name \"overlay\"\ntransform 0 0 0 0 0 0 1 1 1 1\ncomponent Tallow.Camera enabled 1\nfield priority 4\nfield clear 1\nfield viewport 0 0 0.5 0.5\n");
		Check(SceneSerializer.Load(authored, authoredText), "load a hand-written camera stack");
		var overlay = authored.Find("overlay").GetComponent<Camera>();
		Check(overlay.priority == 4 && overlay.clear == .DepthOnly && overlay.viewport == Vector4(0, 0, 0.5f, 0.5f),
			"hand-written composition fields apply");
	}

	public static int Run()
	{
		sFailed = 0; Persistence(); Validation(); Geometry(); Ordering();
		Console.WriteLine(scope $"D4 sprite-authoring RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		let before = sFailed; RenderPass();
		Console.WriteLine(scope $"D4b sprite-pass RESULT {(sFailed == before ? "PASS" : "FAIL")}");
		let camerasBefore = sFailed; Cameras();
		Console.WriteLine(scope $"D4c camera-render RESULT {(sFailed == camerasBefore ? "PASS" : "FAIL")}");
		let compositionBefore = sFailed; Composition();
		Console.WriteLine(scope $"D4c3 camera-composition RESULT {(sFailed == compositionBefore ? "PASS" : "FAIL")}");
		let shaderBefore = sFailed; ShaderDiagnostic();
		Console.WriteLine(scope $"D12c sprite-shader-diagnostic RESULT {(sFailed == shaderBefore ? "PASS" : "FAIL")}");
		return sFailed + SpriteLightTest.Run();
	}
}
