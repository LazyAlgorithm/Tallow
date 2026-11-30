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

	public static int Run()
	{
		sFailed = 0; Persistence(); Validation(); Geometry(); Ordering();
		Console.WriteLine(scope $"D4 sprite-authoring RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		let before = sFailed; RenderPass();
		Console.WriteLine(scope $"D4b sprite-pass RESULT {(sFailed == before ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
