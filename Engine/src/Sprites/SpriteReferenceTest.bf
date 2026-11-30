using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.3 headless gate (`--sprite-reference-test`): Sprite Renderers that name a sheet region: resolution by stable
/// ID, geometry and sampled texels from the picture and from rotated/trimmed atlas pages, nine-slice, flips,
/// diagnostics, scene and prefab persistence, packed reads and the export's atlas cooking step.
static class SpriteReferenceTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9.3 sprite-reference: {what}"); }
	}

	/// A top-row-first RGBA8 picture.
	class Picture
	{
		public int32 width, height;
		public uint8[] pixels ~ delete _;

		public this(int32 width, int32 height)
		{
			this.width = width; this.height = height;
			pixels = new uint8[(int)width * height * 4];
		}

		/// A block (bottom-left origin) whose every texel is different.
		public void Stamp(int32 x, int32 y, int32 w, int32 h, int shade)
		{
			for (int32 row < h)
				for (int32 column < w)
				{
					let p = pixels.CArray() + ((int)(height - 1 - y - row) * width + x + column) * 4;
					p[0] = (uint8)shade; p[1] = (uint8)(column + 1); p[2] = (uint8)(row + 1); p[3] = 255;
				}
		}
	}

	/// The project the checks write: one sheet of three regions and its atlas.
	class Art
	{
		public String folder = new .() ~ delete _;
		public String sheetPath = new .() ~ delete _;
		public String atlasPath = new .() ~ delete _;
		public Picture picture = new .(64, 64) ~ delete _;
		public uint32 panel, walker, beam;

		public void LoadSheet(SpriteSheet sheet) => Check(sheet.Load(sheetPath, scope .()), "load the sheet");
		public void SaveSheet(SpriteSheet sheet)
		{
			let error = scope String();
			Check(sheet.Save(sheetPath, error), scope $"save the sheet {error}");
		}
		public void Cook()
		{
			let error = scope String();
			Check(SpriteAtlasPacker.Cook(atlasPath, scope .(), error), scope $"cook the atlas {error}");
		}
	}

	static void Make(Art art, StringView folder)
	{
		art.folder.Set(folder);
		Directory.CreateDirectory(folder).IgnoreError();
		art.sheetPath.AppendF("{}/hero.tsprites", folder);
		art.atlasPath.AppendF("{}/ui.tatlas", folder);
		let picture = art.picture;
		picture.Stamp(0, 0, 16, 12, 10);
		// Clear surround: trims to (2, 4, 4, 40).
		picture.Stamp(22, 4, 4, 40, 20);
		picture.Stamp(0, 52, 48, 6, 30);
		Check(Native.tn_image_write_png(scope $"{folder}/hero.png".CStr(), picture.pixels.CArray(), picture.width, picture.height), "write the picture");
		let sheet = scope SpriteSheet();
		sheet.source.Set("hero.png");
		sheet.slicing.mode = .Manual;
		let error = scope String();
		Check(SpriteSlicer.Reimport(sheet, art.sheetPath, scope .(), error), scope $"import {error}");
		art.panel = sheet.AddRegion(.(0, 0, 16, 12), "panel", error).GetValueOrDefault();
		art.walker = sheet.AddRegion(.(20, 0, 10, 48), "walker", error).GetValueOrDefault();
		art.beam = sheet.AddRegion(.(0, 52, 48, 6), "beam", error).GetValueOrDefault();
		Check(sheet.SetBorder(art.panel, .(4, 3, 2, 1), error) && sheet.SetPivot(art.panel, .(0.25f, 0.5f), error) &&
			sheet.SetPivot(art.walker, .(0.5f, 0), error) && sheet.SetPixelsPerUnit(10, error), scope $"author regions {error}");
		// A second import hashes the pixels of the regions cut by hand.
		Check(SpriteSlicer.Reimport(sheet, art.sheetPath, scope .(), error), scope $"reimport {error}");
		Check(art.panel != 0 && art.walker != 0 && sheet.Find(art.walker).hash != 0, "three hashed regions");
		art.SaveSheet(sheet);
		let definition = scope SpriteAtlasDefinition();
		definition.AddSheet("hero.tsprites", error);
		definition.settings.maxSize = 64;
		definition.settings.trim = true;
		definition.settings.rotation = .Allow;
		Check(definition.Save(art.atlasPath, error), scope $"save the definition {error}");
		art.Cook();
	}

	/// One sprite in its own scene, gathered by a camera that sees it.
	class Stage
	{
		public Scene scene = new .() ~ delete _;
		RenderView view = new .(10) ~ delete _;
		public GameObject actor;
		public SpriteRenderer sprite;

		public this(StringView sheet, uint32 id)
		{
			actor = scene.CreateGameObject("sheet sprite");
			actor.Transform.Position = .(0, 0, 5);
			sprite = actor.AddComponent<SpriteRenderer>();
			sprite.sheet = sheet;
			sprite.regionId = (int32)id;
		}

		/// Rectangles gathered.
		public int Gather()
		{
			CameraData camera = .();
			camera.view = Matrix4.LookAt(.Zero, .(0, 0, 1), .(0, 1, 0));
			camera.projection = Matrix4.Ortho(-40, 40, -40, 40, 0.1f, 100, false);
			SpritePass.Gather(scene, camera, Frustum(camera.projection * camera.view, false), view);
			return SpritePass.VertexCount / 6;
		}
	}

	/// The gathered vertices' local bounds.
	static void Extent(out Vector2 low, out Vector2 high)
	{
		low = .(float.MaxValue, float.MaxValue); high = .(float.MinValue, float.MinValue);
		for (int32 i < SpritePass.VertexCount)
		{
			let p = SpritePass.VertexPositionAt(i);
			low = .(Math.Min(low.x, p.x), Math.Min(low.y, p.y));
			high = .(Math.Max(high.x, p.x), Math.Max(high.y, p.y));
		}
	}

	static bool Near(Vector2 a, Vector2 b) => Math.Abs(a.x - b.x) < 1e-4f && Math.Abs(a.y - b.y) < 1e-4f;

	/// The region texel (fractional, bottom-left origin) a local distance from the quad's low edge should show.
	static float Texel(float d, float size, int32 texels, int32 low, int32 high, float ppu, bool sliced)
	{
		if (!sliced)
			return d / size * texels;
		var first = low / ppu, last = high / ppu;
		float scale = 1;
		if (first + last > size) scale = size / (first + last);
		first *= scale; last *= scale;
		if (d < first) return d / scale * ppu;
		if (d > size - last) return texels - (size - d) / scale * ppu;
		return low + (d - first) / (size - first - last) * (texels - low - high);
	}

	/// Samples inside every gathered rectangle: the texel its texture coordinates reach in `texture` is the one of the
	/// source picture that belongs at that place of the quad.
	static bool Samples(Art art, SpriteRect rect, SpriteBorder border, Vector2 pivot, Vector2 size, bool sliced,
		bool flipX, bool flipY, uint8* texture, int32 width, int32 height)
	{
		const int N = 7;
		if (SpritePass.VertexCount == 0) return false;
		for (int32 quad = 0; quad < SpritePass.VertexCount; quad += 6)
		{
			Vector3[4] p = default; Vector2[4] uv = default;
			int32[4] corners = .(0, 1, 2, 5);
			for (int i < 4) { p[i] = SpritePass.VertexPositionAt(quad + corners[i]); uv[i] = SpritePass.VertexUvAt(quad + corners[i]); }
			for (int j < N)
				for (int i < N)
				{
					let s = (i + 0.43f) / N, t = (j + 0.57f) / N;
					float Mix(float a, float b, float c, float d) => (a + (b - a) * s) * (1 - t) + (d + (c - d) * s) * t;
					var x = Mix(p[0].x, p[1].x, p[2].x, p[3].x) + pivot.x * size.x;
					var y = Mix(p[0].y, p[1].y, p[2].y, p[3].y) + pivot.y * size.y;
					if (flipX) x = size.x - x;
					if (flipY) y = size.y - y;
					let u = Texel(x, size.x, rect.width, border.left, border.right, 10, sliced);
					let v = Texel(y, size.y, rect.height, border.bottom, border.top, 10, sliced);
					let tx = (int)Math.Floor(Mix(uv[0].x, uv[1].x, uv[2].x, uv[3].x) * width);
					let ty = (int)Math.Floor(Mix(uv[0].y, uv[1].y, uv[2].y, uv[3].y) * height);
					if (tx < 0 || ty < 0 || tx >= width || ty >= height) return false;
					let sx = rect.x + (int)Math.Floor(u), sy = art.picture.height - 1 - (rect.y + (int)Math.Floor(v));
					if (*(uint32*)(texture + (ty * width + tx) * 4) !=
						*(uint32*)(art.picture.pixels.CArray() + (sy * art.picture.width + sx) * 4))
						return false;
				}
		}
		return true;
	}

	static bool FromPicture(Art art, SpriteRect rect, SpriteBorder border, Vector2 pivot, Vector2 size, bool sliced = false,
		bool flipX = false, bool flipY = false) =>
		Samples(art, rect, border, pivot, size, sliced, flipX, flipY, art.picture.pixels.CArray(), art.picture.width, art.picture.height);

	static void Simple(Art art)
	{
		let stage = scope Stage(art.sheetPath, art.walker);
		let sprite = stage.sprite;
		// Fields a sheet replaces, set to something else.
		sprite.region = .(1, 1, 3, 3); sprite.pivot = .(1, 1); sprite.pixelsPerUnit = 500; sprite.texture = "Art/other.png";
		Check(sprite.ValidationError == .None && sprite.ReferenceStatus() == .Ok, "a reference by ID resolves");
		Check(sprite.SourceSize == Vector2(10, 48) && sprite.NaturalSize == Vector2(1, 4.8f) && sprite.PivotOffset == Vector2(0.5f, 0),
			"the sheet supplies size, pixels per unit and pivot");
		Check(sprite.WorldBounds.Size == Vector3(1, 4.8f, 0) && Math.Abs(sprite.WorldBounds.Center.y - 2.4f) < 1e-5f, "bounds are the region's quad");
		Check(SpriteRenderer2D.Pick(stage.actor, .(.(0.4f, 4.7f, 0), .(0, 0, 1))) > 0 &&
			SpriteRenderer2D.Pick(stage.actor, .(.(0, -0.1f, 0), .(0, 0, 1))) < 0, "picking follows the region's quad and pivot");
		Check(stage.Gather() == 1, "a simple sprite is one rectangle");
		Extent(let low, let high);
		Check(Near(low, .(-0.5f, 0)) && Near(high, .(0.5f, 4.8f)), "the quad stands on the sheet pivot");
		Check(FromPicture(art, .(20, 0, 10, 48), default, .(0.5f, 0), .(1, 4.8f)), "picture texels land where they belong");
		sprite.flipX = true; sprite.flipY = true; sprite.size = .(3, 2);
		Check(stage.Gather() == 1, "a flipped sized sprite");
		Extent(let flippedLow, let flippedHigh);
		Check(Near(flippedLow, .(-1.5f, 0)) && Near(flippedHigh, .(1.5f, 2)), "flip keeps the quad and pivot");
		Check(FromPicture(art, .(20, 0, 10, 48), default, .(0.5f, 0), .(3, 2), false, true, true), "flipped texels mirror inside the quad");
		// Two sheet sprites of one picture are one batch, counted by rectangles.
		let second = stage.scene.CreateGameObject("panel");
		second.Transform.Position = .(5, 0, 5);
		let other = second.AddComponent<SpriteRenderer>();
		other.sheet = art.sheetPath; other.regionId = (int32)art.panel; other.drawMode = .Sliced; other.size = .(4, 3);
		Check(stage.Gather() == 10 && SpritePass.BatchCount == 1, "adjacent rectangles of one texture batch together");
	}

	static void NineSlice(Art art)
	{
		let stage = scope Stage(art.sheetPath, art.panel);
		let sprite = stage.sprite;
		sprite.size = .(4, 3);
		Check(stage.Gather() == 1, "Simple stretches a bordered region as one rectangle");
		sprite.drawMode = .Sliced;
		Check(stage.Gather() == 9, "Sliced draws nine rectangles");
		Extent(let low, let high);
		Check(Near(low, .(-1, -1.5f)) && Near(high, .(3, 1.5f)), "the nine rectangles fill the quad");
		let rect = SpriteRect(0, 0, 16, 12);
		let border = SpriteBorder(4, 3, 2, 1);
		Check(FromPicture(art, rect, border, .(0.25f, 0.5f), .(4, 3), true), "borders keep their natural size, the middle stretches");
		// The first rectangle is the bottom-left corner: 0.4 x 0.3 m.
		let a = SpritePass.VertexPositionAt(0), c = SpritePass.VertexPositionAt(2);
		Check(Near(.(c.x - a.x, c.y - a.y), .(0.4f, 0.3f)), "the corner is border over pixels per unit");
		sprite.flipX = true;
		Check(stage.Gather() == 9 && FromPicture(art, rect, border, .(0.25f, 0.5f), .(4, 3), true, true), "a flipped nine-slice mirrors its borders");
		sprite.flipX = false; sprite.size = .(0.3f, 3);
		Check(stage.Gather() == 6, "a quad narrower than its borders drops the middle column");
		Check(FromPicture(art, rect, border, .(0.25f, 0.5f), .(0.3f, 3), true), "squeezed borders shrink in proportion");
		sprite.size = .Zero;
		Check(stage.Gather() == 9 && FromPicture(art, rect, border, .(0.25f, 0.5f), .(1.6f, 1.2f), true), "natural size slices exactly");
		let plain = scope Stage(art.sheetPath, art.beam);
		plain.sprite.drawMode = .Sliced;
		Check(plain.Gather() == 1, "a region without a border draws whole");
	}

	static void Atlas(Art art)
	{
		let atlas = scope SpriteAtlas();
		Check(atlas.Load(scope $"{art.atlasPath}c", scope .()), "load the cooked atlas");
		bool turned = false, trimmed = false;
		for (let id in uint32[3](art.panel, art.walker, art.beam))
		{
			let entry = atlas.Find("hero.tsprites", id);
			if (entry == null) { Check(false, scope $"atlas entry {id}"); continue; }
			turned |= entry.rotated;
			trimmed |= entry.trim.width < entry.sourceWidth;
			let sheet = scope SpriteSheet(); art.LoadSheet(sheet);
			let region = sheet.Find(id);
			let stage = scope Stage(art.sheetPath, id);
			stage.sprite.atlas = art.atlasPath;
			stage.sprite.size = .(3, 5);
			let page = atlas.pages[entry.page];
			for (int flip < 4)
			{
				let x = (flip & 1) != 0, y = (flip & 2) != 0;
				stage.sprite.flipX = x; stage.sprite.flipY = y;
				Check(stage.Gather() == 1 && Samples(art, region.rect, default, region.pivot, .(3, 5), false, x, y,
					page.pixels.CArray(), page.width, page.height), scope $"region {id} from its atlas page, flip {flip}");
			}
			Check(stage.sprite.WorldBounds.Size == Vector3(3, 5, 0), "trimming does not shrink the bounds");
			stage.sprite.flipX = false; stage.sprite.flipY = false;
			stage.Gather();
			Extent(let low, let high);
			let origin = Vector2(-region.pivot.x * 3, -region.pivot.y * 5);
			Check(Near(low, origin + Vector2(3.0f * entry.trim.x / entry.sourceWidth, 5.0f * entry.trim.y / entry.sourceHeight)) &&
				Near(high, origin + Vector2(3.0f * (entry.trim.x + entry.trim.width) / entry.sourceWidth,
					5.0f * (entry.trim.y + entry.trim.height) / entry.sourceHeight)), "only the stored box is drawn, where it was trimmed from");
		}
		Check(turned && trimmed, "the cooked atlas turned one region and trimmed one");
		let stage = scope Stage(art.sheetPath, art.panel);
		stage.sprite.atlas = art.atlasPath; stage.sprite.drawMode = .Sliced; stage.sprite.size = .(4, 3);
		let entry = atlas.Find("hero.tsprites", art.panel);
		let page = atlas.pages[entry.page];
		Check(stage.Gather() == 9 && Samples(art, .(0, 0, 16, 12), .(4, 3, 2, 1), .(0.25f, 0.5f), .(4, 3), true, false, false,
			page.pixels.CArray(), page.width, page.height), "a nine-slice from an atlas page");
	}

	static void Fallbacks(Art art)
	{
		SpriteAssets.Invalidate();
		let stage = scope Stage(art.sheetPath, art.walker);
		let sprite = stage.sprite;
		sprite.atlas = scope $"{art.folder}/none.tatlas";
		let size = Vector2(1, 4.8f);
		Check(stage.Gather() == 1 && FromPicture(art, .(20, 0, 10, 48), default, .(0.5f, 0), size) && SpriteAssets.WarningCount == 1,
			"an uncooked atlas falls back to the picture with one warning");
		Check(stage.Gather() == 1 && SpriteAssets.WarningCount == 1, "the warning is not repeated");
		// A lit sprite with a normal map keeps the picture's layout.
		sprite.atlas = art.atlasPath; sprite.unlit = false; sprite.normalMap = "Art/hero-normal.png";
		Check(stage.Gather() == 1 && FromPicture(art, .(20, 0, 10, 48), default, .(0.5f, 0), size), "a normal-mapped sprite draws from the picture");
		sprite.unlit = true;
		// A region cut again since the cook is stale in the atlas.
		let sheet = scope SpriteSheet(); art.LoadSheet(sheet);
		let error = scope String();
		Check(sheet.SetRect(art.walker, .(21, 0, 9, 48), error), "recut the walker");
		art.SaveSheet(sheet);
		Check(stage.Gather() == 1 && FromPicture(art, .(21, 0, 9, 48), default, .(0.5f, 0), .(0.9f, 4.8f)) && SpriteAssets.WarningCount == 1,
			"a stale atlas entry falls back to the sheet's current region");
		Check(SpriteSlicer.Reimport(sheet, art.sheetPath, scope .(), error) , "reimport the recut region");
		art.SaveSheet(sheet);
		art.Cook();
		let atlas = scope SpriteAtlas();
		Check(atlas.Load(scope $"{art.atlasPath}c", scope .()), "load the recooked atlas");
		let entry = atlas.Find("hero.tsprites", art.walker);
		let page = atlas.pages[entry.page];
		Check(stage.Gather() == 1 && Samples(art, .(21, 0, 9, 48), default, .(0.5f, 0), .(0.9f, 4.8f), false, false, false,
			page.pixels.CArray(), page.width, page.height) && SpriteAssets.WarningCount == 0, "recooking draws the new region from the atlas");
		Check(sheet.SetRect(art.walker, .(20, 0, 10, 48), error) && SpriteSlicer.Reimport(sheet, art.sheetPath, scope .(), error), "restore the walker");
		art.SaveSheet(sheet);
		art.Cook();
	}

	static void Diagnostics(Art art)
	{
		let stage = scope Stage(art.sheetPath, 0);
		let sprite = stage.sprite;
		let message = scope String();
		sprite.regionName = "beam";
		Check(sprite.ReferenceStatus(message) == .Ok && message.IsEmpty && sprite.SourceSize == Vector2(48, 6), "ID 0 finds the region by name");
		Check(!sprite.SetSprite(art.sheetPath, "missing") && !sprite.SetSprite(scope $"{art.folder}/none.tsprites", "beam") &&
			sprite.regionId == 0, "SetSprite refuses what is not there and changes nothing");
		Check(sprite.SetSprite(art.sheetPath, "walker") && sprite.regionId == (int32)art.walker && sprite.regionName == "walker",
			"SetSprite saves the stable ID and name");
		sprite.regionId = -1;
		Check(sprite.ValidationError == .InvalidRegion && stage.Gather() == 0, "a negative ID is invalid");
		sprite.regionId = (int32)art.walker;
		sprite.drawMode = (SpriteDrawMode)7;
		Check(sprite.ValidationError == .InvalidDrawMode, "an unknown draw mode is invalid");
		sprite.drawMode = .Simple;

		let sheet = scope SpriteSheet(); art.LoadSheet(sheet);
		let error = scope String();
		Check(sheet.Rename(art.walker, "runner", error), "rename");
		art.SaveSheet(sheet);
		Check(sprite.ReferenceStatus(message) == .Renamed && message.Contains("runner") && stage.Gather() == 1,
			scope $"a renamed region still draws and says so: {message}");
		Check(sheet.Remove(art.walker, error), "remove");
		art.SaveSheet(sheet);
		Check(sprite.ReferenceStatus(message) == .Removed && message.Contains("runner") && message.Contains(art.sheetPath),
			scope $"a removed region is diagnosed with its sheet and name: {message}");
		Check(stage.Gather() == 0 && !sprite.WorldBounds.IsValid &&
			SpriteRenderer2D.Pick(stage.actor, .(.(0, 1, 0), .(0, 0, 1))) < 0, "it is not drawn or picked");
		Check(sprite.regionId == (int32)art.walker && sprite.regionName == "walker" && sprite.ValidationError == .None,
			"the reference is kept");
		Check(sheet.Remap(art.walker, art.beam, error), scope $"remap {error}");
		art.SaveSheet(sheet);
		Check(sprite.ReferenceStatus(message) == .Remapped && message.Contains("beam") && stage.Gather() == 1 &&
			sprite.SourceSize == Vector2(48, 6), scope $"a remapped region draws its replacement: {message}");
		sprite.regionId = 999;
		Check(sprite.ReferenceStatus(message) == .Unknown && !message.IsEmpty && stage.Gather() == 0, "an unknown ID is diagnosed");
		sprite.sheet = scope $"{art.folder}/none.tsprites";
		Check(sprite.ReferenceStatus(message) == .Unknown && message.Contains("none.tsprites") && stage.Gather() == 0,
			"a missing sheet is diagnosed");
		Check(sheet.Restore(art.walker, error) && sheet.Rename(art.walker, "walker", error), scope $"restore {error}");
		art.SaveSheet(sheet);
		sprite.sheet = art.sheetPath; sprite.regionId = (int32)art.walker;
		Check(sprite.ReferenceStatus() == .Ok && stage.Gather() == 1, "restoring the region repairs the reference");
	}

	static bool Matches(SpriteRenderer sprite, Art art) => sprite && sprite.sheet == art.sheetPath &&
		sprite.regionId == (int32)art.panel && sprite.regionName == "panel" && sprite.atlas == art.atlasPath &&
		sprite.drawMode == .Sliced && sprite.size == Vector2(4, 3);

	static void Persistence(Art art)
	{
		let stage = scope Stage(art.sheetPath, art.panel);
		let sprite = stage.sprite;
		sprite.regionName = "panel"; sprite.atlas = art.atlasPath; sprite.drawMode = .Sliced; sprite.size = .(4, 3);
		let saved = scope String(); SceneSerializer.Save(stage.scene, saved);
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, saved), "load the scene");
		let loaded = restored.Find("sheet sprite");
		Check(loaded != null && Matches(loaded.GetComponent<SpriteRenderer>(), art), "the reference survives a scene round trip");
		let again = scope String(); SceneSerializer.Save(restored, again);
		Check(saved == again, "the scene round trip is canonical");

		let prefab = scope String(); SceneSerializer.SaveObjectTree(stage.actor, prefab);
		let path = scope $"{art.folder}/sprite.tprefab";
		Check(File.WriteAllText(path, prefab) case .Ok, "write the prefab");
		Prefab.ClearCache();
		let target = scope Scene();
		let copy = Prefab.Create(target, path);
		Check(copy != null && Matches(copy.GetComponent<SpriteRenderer>(), art) &&
			copy.GetComponent<SpriteRenderer>().ReferenceStatus() == .Ok, "a prefab instance keeps the reference");
		Prefab.ClearCache();

		// A scene saved before D9.3 has none of the new fields.
		let old = scope Scene();
		Check(SceneSerializer.Load(old, "scene \"old\"\nobject 1 parent 0 active 1 name \"old\"\ntransform 0 0 0 0 0 0 1 1 1 1\ncomponent Tallow.SpriteRenderer enabled 1\nfield region 0 0 100 50\n"),
			"load an older scene");
		let before = old.Find("old").GetComponent<SpriteRenderer>();
		Check(before.sheet.IsEmpty && before.regionId == 0 && before.atlas.IsEmpty && before.drawMode == .Simple &&
			before.NaturalSize == Vector2(1, 0.5f), "older sprites keep their meaning");
	}

	/// The sheet, picture and cooked atlas, read from a mounted pack.
	static void Packed(Art art)
	{
		if (AssetPack.Mounted)
		{
			Console.WriteLine("D9.3 sprite-reference packed checks SKIP: packs are already mounted");
			return;
		}
		let names = StringView[4]("hero.tsprites", "hero.png", "ui.tatlas", "ui.tatlasc");
		let contents = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(contents); }
		let files = scope List<(StringView name, Span<uint8> data)>();
		for (let name in names)
		{
			let data = new List<uint8>();
			contents.Add(data);
			Check(File.ReadAll(scope $"{art.folder}/{name}", data) case .Ok, scope $"read {name}");
			files.Add((name, Span<uint8>(data.Ptr, data.Count)));
		}
		let pack = scope $"{art.folder}/sprites.tpak";
		Check(PackFile.Write(pack, files) case .Ok, "write the pack");
		// Nothing exists loose under this folder.
		let root = scope $"{art.folder}/packed-root";
		Check(AssetPack.Mount(pack, root), "mount the pack");
		defer { AssetPack.UnmountAll(); SpriteAssets.Invalidate(); }
		SpriteAssets.Invalidate();
		let stage = scope Stage(scope $"{root}/hero.tsprites", art.walker);
		stage.sprite.atlas = scope $"{root}/ui.tatlas";
		let atlas = scope SpriteAtlas();
		Check(atlas.Load(scope $"{root}/ui.tatlasc", scope .()), "load the packed atlas");
		let entry = atlas.Find("hero.tsprites", art.walker);
		if (entry == null) { Check(false, "packed entry"); return; }
		let page = atlas.pages[entry.page];
		Check(stage.Gather() == 1 && Samples(art, .(20, 0, 10, 48), default, .(0.5f, 0), .(1, 4.8f), false, false, false,
			page.pixels.CArray(), page.width, page.height) && SpriteAssets.WarningCount == 0, "a packed sheet and atlas draw");
	}

	/// The export's `--cook-sprite-atlases` step over a staging folder.
	static void Cooking(Art art)
	{
		let staging = scope $"{art.folder}/staging";
		let folder = scope $"{staging}/Assets/Art";
		Directory.CreateDirectory(folder).IgnoreError();
		for (let name in StringView[3]("hero.tsprites", "hero.png", "ui.tatlas"))
			Check(File.Copy(scope $"{art.folder}/{name}", scope $"{folder}/{name}") case .Ok, scope $"stage {name}");
		let cooked = scope $"{folder}/ui.tatlasc";
		Check(SpriteAtlasPacker.CookFolder(staging) == 0 && File.Exists(cooked), "the staging folder's atlases are cooked");
		let first = scope List<uint8>(), second = scope List<uint8>(), project = scope List<uint8>();
		Check(File.ReadAll(cooked, first) case .Ok, "read the staged atlas");
		Check(File.ReadAll(scope $"{art.atlasPath}c", project) case .Ok && first.Count == project.Count, "staging cooks what the project cooked");
		let written = File.GetLastWriteTimeUtc(cooked).GetValueOrDefault();
		System.Threading.Thread.Sleep(20);
		Check(SpriteAtlasPacker.CookFolder(staging) == 0 && File.ReadAll(cooked, second) case .Ok && first.Count == second.Count &&
			Internal.MemCmp(first.Ptr, second.Ptr, first.Count) == 0 && File.GetLastWriteTimeUtc(cooked).GetValueOrDefault() == written,
			"an unchanged atlas is not rewritten");
		File.Delete(scope $"{folder}/hero.tsprites").IgnoreError();
		Check(SpriteAtlasPacker.CookFolder(staging) != 0, "an atlas that cannot be cooked fails the step");
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9-reference-{}", DateTime.UtcNow.Ticks);
		let art = scope Art();
		Make(art, folder);
		Simple(art); NineSlice(art); Atlas(art); Fallbacks(art); Diagnostics(art); Persistence(art); Packed(art); Cooking(art);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D9.3 sprite-reference {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
