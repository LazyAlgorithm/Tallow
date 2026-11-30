using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D8a gate (part of `--image2d-test`): known-answer normal maps from height, grayscale and sprite alpha, both green
/// conventions and their detection, tiling, and every normal tool as one exact undo step through save and export.
static class NormalMapTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D8a normal-map: {what}"); }
	}

	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);

	static bool Pixel(Span<uint8> map, int32 width, int32 x, int32 y, int r, int g, int b, int tolerance = 0)
	{
		let p = map.Ptr + (y * width + x) * 4;
		let ok = Math.Abs(p[0] - r) <= tolerance && Math.Abs(p[1] - g) <= tolerance && Math.Abs(p[2] - b) <= tolerance && p[3] == 255;
		if (!ok) Console.WriteLine(scope $"  ({x},{y}) is {p[0]},{p[1]},{p[2]},{p[3]}, expected {r},{g},{b}");
		return ok;
	}

	/// Opaque grayscale RGBA8 from a function of the pixel.
	static void Gray(List<uint8> outRgba, int32 width, int32 height, delegate int(int32 x, int32 y) value)
	{
		outRgba.Count = width * height * 4;
		for (int32 y < height)
			for (int32 x < width)
			{
				let v = (uint8)Math.Clamp(value(x, y), 0, 255);
				let p = outRgba.Ptr + (y * width + x) * 4;
				p[0] = p[1] = p[2] = v; p[3] = 255;
			}
	}

	static void Make(Span<uint8> source, int32 width, int32 height, NormalMapSettings settings, List<uint8> outMap)
	{
		let error = scope String();
		Check(NormalMap.Generate(source, width, height, settings, outMap, error), scope $"generate: {error}");
	}

	/// A smooth round hill, high in the middle.
	static void Dome(List<uint8> outRgba, int32 size) => Gray(outRgba, size, size, scope (x, y) =>
		{
			let dx = x + 0.5f - size * 0.5f, dy = y + 0.5f - size * 0.5f, radius = size * 0.4f;
			let t = Math.Max(0, 1 - (dx * dx + dy * dy) / (radius * radius));
			return (int)(t * t * 255 + 0.5f);
		});

	static void KnownAnswers()
	{
		let height = scope List<uint8>();
		let map = scope List<uint8>();
		Gray(height, 16, 16, scope (x, y) => 90);
		Make(height, 16, 16, .(), map);
		bool flat = true;
		for (int i < 256) flat &= map[i * 4] == 128 && map[i * 4 + 1] == 128 && map[i * 4 + 2] == 255 && map[i * 4 + 3] == 255;
		Check(flat, "constant height is flat (128,128,255)");

		// 4/255 of height per pixel at strength 63.75 is a slope of one: 45 degrees.
		var settings = NormalMapSettings();
		settings.strength = 63.75f;
		Gray(height, 32, 16, scope (x, y) => x * 4);
		Make(height, 32, 16, settings, map);
		Check(Pixel(map, 32, 10, 8, 37, 128, 218) && Pixel(map, 32, 20, 0, 37, 128, 218), "rising to the right leans left at 45 degrees");
		// Clamped edges see half the step: slope one half.
		Check(Pixel(map, 32, 0, 8, 70, 128, 242), "a clamped edge halves the slope");

		Gray(height, 16, 32, scope (x, y) => y * 4);
		Make(height, 16, 32, settings, map);
		Check(Pixel(map, 16, 8, 10, 128, 218, 218), "OpenGL: rising down the picture leans up, green high");
		settings.convention = .DirectX;
		Make(height, 16, 32, settings, map);
		Check(Pixel(map, 16, 8, 10, 128, 37, 218), "DirectX: the same surface has green low");
		settings.convention = .OpenGL;
		settings.invert = true;
		Make(height, 16, 32, settings, map);
		Check(Pixel(map, 16, 8, 10, 128, 37, 218), "inverted height leans the other way");
		settings.invert = false;
		settings.strength = 0;
		Make(height, 16, 32, settings, map);
		Check(Pixel(map, 16, 8, 10, 128, 128, 255), "strength 0 is flat");

		// Colour channels: red alone against luminance (a red ramp is 0.2126 as high in luminance).
		Gray(height, 32, 8, scope (x, y) => 0);
		for (int32 y < 8) for (int32 x < 32) height[(y * 32 + x) * 4] = (uint8)(x * 4);
		settings = .();
		settings.strength = 63.75f;
		settings.source = .Red;
		Make(height, 32, 8, settings, map);
		Check(Pixel(map, 32, 10, 4, 37, 128, 218), "red source");
		settings.source = .Luminance;
		settings.strength = 63.75f / 0.2126f;
		Make(height, 32, 8, settings, map);
		Check(Pixel(map, 32, 10, 4, 37, 128, 218, 1), "luminance uses Rec.709 weights");

		// Colour under alpha 0 is ignored.
		Gray(height, 16, 16, scope (x, y) => x * 16);
		for (int i < 256) height[i * 4 + 3] = 0;
		Make(height, 16, 16, .(), map);
		Check(Pixel(map, 16, 7, 7, 128, 128, 255), "transparent pixels are flat");

		// Smoothing spreads a step into a gentler slope.
		Gray(height, 32, 8, scope (x, y) => x < 16 ? 0 : 255);
		settings = .();
		settings.strength = 8;
		Make(height, 32, 8, settings, map);
		let sharp = map[(4 * 32 + 15) * 4];
		let sharpFar = map[(4 * 32 + 12) * 4];
		settings.smooth = 3;
		Make(height, 32, 8, settings, map);
		Check(sharp < 20 && sharpFar == 128 && map[(4 * 32 + 15) * 4] > sharp + 20 && map[(4 * 32 + 12) * 4] < 120,
			"smoothing widens and softens a step");

		let error = scope String();
		var bad = NormalMapSettings();
		bad.strength = float.NaN;
		Check(!NormalMap.Generate(height, 32, 8, bad, map, error), "NaN strength refused");
		bad = .(); bad.strength = -1;
		Check(!NormalMap.Generate(height, 32, 8, bad, map, error), "negative strength refused");
		bad = .(); bad.bevel = -1;
		Check(!NormalMap.Generate(height, 32, 8, bad, map, error), "negative bevel refused");
		bad = .(); bad.smooth = 65;
		Check(!NormalMap.Generate(height, 32, 8, bad, map, error), "oversized smoothing refused");
		Check(!NormalMap.Generate(height, 31, 8, .(), map, error), "size mismatch refused");
	}

	static void AlphaBevel()
	{
		let sprite = scope List<uint8>();
		Gray(sprite, 64, 64, scope (x, y) => 200);
		for (int32 y < 64) for (int32 x < 16) sprite[(y * 64 + x) * 4 + 3] = 0;
		var settings = NormalMapSettings();
		settings.source = .Alpha;
		settings.bevel = 8;
		settings.strength = 8;
		let map = scope List<uint8>();
		Make(sprite, 64, 64, settings, map);
		// A bevel as tall as it is wide is a 45 degree chamfer facing out of the sprite.
		Check(Pixel(map, 64, 19, 32, 37, 128, 218), "linear bevel is a 45 degree chamfer facing the outline");
		Check(Pixel(map, 64, 40, 32, 128, 128, 255) && Pixel(map, 64, 4, 32, 128, 128, 255), "flat inside and far outside");
		Check(map[(32 * 64 + 60) * 4] > 160, "off the picture counts as outside: the right edge faces right");
		Check(map[(60 * 64 + 40) * 4 + 1] < 96, "the bottom edge faces down (OpenGL green low)");
		settings.profile = .Round;
		Make(sprite, 64, 64, settings, map);
		Check(map[(32 * 64 + 17) * 4] < map[(32 * 64 + 20) * 4] && map[(32 * 64 + 20) * 4] < map[(32 * 64 + 22) * 4] &&
			map[(32 * 64 + 17) * 4] < 37, "round bevel is steepest at the outline");
		settings.profile = .Linear;
		settings.invert = true;
		Make(sprite, 64, 64, settings, map);
		Check(Pixel(map, 64, 19, 32, 218, 128, 218), "inverted bevel presses the sprite in");

		// The distance is Euclidean: around one transparent pixel the normals point at it along the diagonal too.
		Gray(sprite, 33, 33, scope (x, y) => 0);
		sprite[(16 * 33 + 16) * 4 + 3] = 0;
		settings = .();
		settings.source = .Alpha; settings.bevel = 12; settings.strength = 12; settings.wrap = true;
		Make(sprite, 33, 33, settings, map);
		let p = map.Ptr + (21 * 33 + 21) * 4;
		Check(p[0] < 120 && p[1] > 136 && Math.Abs((int)p[0] + p[1] - 256) <= 1, "diagonal bevel normal");
		let straight = map.Ptr + (16 * 33 + 23) * 4;
		Check(Math.Abs(NormalMap.Decode(p, .OpenGL).z - NormalMap.Decode(straight, .OpenGL).z) < 0.02f, "same slope in every direction");

		// Without a bevel the alpha value is the height.
		Gray(sprite, 32, 8, scope (x, y) => 0);
		for (int32 y < 8) for (int32 x < 32) sprite[(y * 32 + x) * 4 + 3] = (uint8)(x * 4);
		settings = .();
		settings.source = .Alpha; settings.strength = 63.75f;
		Make(sprite, 32, 8, settings, map);
		Check(Pixel(map, 32, 10, 4, 37, 128, 218), "alpha ramp as height");
	}

	/// With wrapping, shifting the source around the torus shifts the normal map the same way.
	static void Tiling()
	{
		const int32 W = 24;
		const int32 H = 20;
		let source = scope List<uint8>();
		let shifted = scope List<uint8>();
		for (int pass < 2)
		{
			Gray(source, W, H, scope (x, y) => (x * 37 + y * 91 + x * y * 13) % 256);
			for (int i = 0; i < W * H; i++) source[i * 4 + 3] = ((i * 7) % 11 == 0) ? (uint8)0 : (uint8)255;
			shifted.Count = source.Count;
			for (int32 y < H) for (int32 x < W)
				Internal.MemCpy(shifted.Ptr + (((y + 7) % H) * W + (x + 5) % W) * 4, source.Ptr + (y * W + x) * 4, 4);
			var settings = NormalMapSettings();
			settings.wrap = true; settings.smooth = 1.5f;
			if (pass == 1) { settings.source = .Alpha; settings.bevel = 5; }
			let a = scope List<uint8>(); Make(source, W, H, settings, a);
			let b = scope List<uint8>(); Make(shifted, W, H, settings, b);
			var worst = 0;
			for (int32 y < H) for (int32 x < W) for (int k < 4)
				worst = Math.Max(worst, Math.Abs((int)a[(y * W + x) * 4 + k] - b[(((y + 7) % H) * W + (x + 5) % W) * 4 + k]));
			Check(worst <= (pass == 0 ? 1 : 0), scope $"wrapped generation is shift invariant (pass {pass}, worst {worst})");
			settings.wrap = false;
			Make(source, W, H, settings, a); Make(shifted, W, H, settings, b);
			var differs = false;
			for (int32 y < H) for (int32 x < W)
				differs |= !Same(.(a.Ptr + (y * W + x) * 4, 4), .(b.Ptr + (((y + 7) % H) * W + (x + 5) % W) * 4, 4));
			Check(differs, "clamped generation is not");
		}
	}

	static void Handedness()
	{
		let height = scope List<uint8>();
		Dome(height, 64);
		var settings = NormalMapSettings();
		settings.strength = 24;
		let openGL = scope List<uint8>(); Make(height, 64, 64, settings, openGL);
		settings.convention = .DirectX;
		let directX = scope List<uint8>(); Make(height, 64, 64, settings, directX);
		let left = (32 * 64 + 16) * 4, right = (32 * 64 + 48) * 4, top = (16 * 64 + 32) * 4, bottom = (48 * 64 + 32) * 4;
		Check(openGL[left] < 100 && openGL[right] > 156 && openGL[top + 1] > 156 && openGL[bottom + 1] < 100,
			"a dome faces away from its middle (OpenGL)");
		Check(directX[left] < 100 && directX[top + 1] < 100 && directX[bottom + 1] > 156, "DirectX flips green only");
		var channels = true;
		for (int i < 64 * 64)
			channels &= openGL[i * 4] == directX[i * 4] && openGL[i * 4 + 2] == directX[i * 4 + 2] &&
				Math.Abs((int)openGL[i * 4 + 1] + directX[i * 4 + 1] - 255) <= 1;
		Check(channels, "conventions mirror green");
		let decodedA = NormalMap.Decode(openGL.Ptr + top, .OpenGL), decodedB = NormalMap.Decode(directX.Ptr + top, .DirectX);
		Check(decodedA.y > 0.2f && Math.Abs(decodedA.y - decodedB.y) < 0.01f, "decoding with the right convention agrees");

		let a = NormalMap.Inspect(openGL, 64, 64), b = NormalMap.Inspect(directX, 64, 64);
		Check(a.IsValid && a.pixels == 4096 && a.maxLengthError < 0.02f && a.convention == .OpenGL, "dome detected as OpenGL");
		Check(b.IsValid && b.convention == .DirectX, "dome detected as DirectX");

		Gray(height, 32, 32, scope (x, y) => x * 4);
		let ramp = scope List<uint8>(); Make(height, 32, 32, .(), ramp);
		Check(NormalMap.Inspect(ramp, 32, 32).convention == .Unknown, "a one-directional slope cannot tell");
		Gray(height, 32, 32, scope (x, y) => 40);
		Make(height, 32, 32, .(), ramp);
		Check(NormalMap.Inspect(ramp, 32, 32).convention == .Unknown, "a flat map cannot tell");
		let colour = NormalMap.Inspect(height, 32, 32);
		Check(!colour.IsValid && colour.denormalized == 1024 && colour.backFacing == 1024, "a colour picture is reported invalid");
	}

	static uint8[4] Px(ImageLayer layer, int32 x, int32 y)
	{
		uint8[4] color = default;
		if (x - layer.x < 0 || y - layer.y < 0 || x - layer.x >= layer.width || y - layer.y >= layer.height) return color;
		Internal.MemCpy(&color[0], layer.pixels.Ptr + ((y - layer.y) * layer.width + x - layer.x) * 4, 4);
		return color;
	}

	static bool Flat(uint8[4] p, int tolerance = 0) =>
		Math.Abs((int)p[0] - 128) <= tolerance && Math.Abs((int)p[1] - 128) <= tolerance && (int)p[2] >= 255 - tolerance && p[3] == 255;

	static void Snap(ImageDocument doc, List<uint8> outBytes)
	{
		outBytes.Clear();
		doc.Serialize(outBytes);
		// As D6b: undoing a layer add keeps `nextLayerId`, so leave it (and the CRC over it) out.
		Internal.MemSet(outBytes.Ptr + 16, 0, 4);
		outBytes.Count -= 4;
		if (doc.selection != null) outBytes.AddRange(doc.selection);
	}

	/// One tool call: exactly one undo step that changes the document and undoes and redoes byte for byte.
	static void Tool(ImageDocument doc, StringView what, delegate bool() action)
	{
		let before = scope List<uint8>(); Snap(doc, before);
		let undo = doc.History.UndoCount;
		Check(action(), scope $"{what}: accepted");
		let after = scope List<uint8>(); Snap(doc, after);
		Check(doc.History.UndoCount == undo + 1 && doc.History.RedoCount == 0, scope $"{what}: one undo step");
		Check(!Same(before, after), scope $"{what}: changed the document");
		let probe = scope List<uint8>();
		doc.History.Undo(doc); Snap(doc, probe);
		Check(Same(probe, before), scope $"{what}: undo is exact");
		doc.History.Redo(doc); Snap(doc, probe);
		Check(Same(probe, after), scope $"{what}: redo is exact");
	}

	static void Tools(StringView folder)
	{
		let doc = scope ImageDocument(48, 48);
		let sprite = doc.AddRasterLayer("sprite");
		doc.DrawShape(sprite, .Ellipse, .(8, 8, 32, 32), true, 0, .(180, 120, 60, 255));
		let error = scope String();
		var settings = NormalMapSettings();
		settings.source = .Alpha; settings.bevel = 6; settings.strength = 6;
		ImageLayer normals = null;
		Tool(doc, "add normal layer from alpha", scope [&] () =>
			{
				normals = doc.AddNormalMapLayer(sprite, settings, "normals", error);
				return normals != null;
			});
		Check(doc.layers.Count == 2 && normals.width == 48 && Flat(Px(normals, 24, 24)) && Px(normals, 10, 24)[0] < 70 &&
			Px(normals, 37, 24)[0] > 186 && Px(normals, 24, 10)[1] > 186, "sprite bevel faces outwards");
		Check(doc.InspectNormals(normals).IsValid && doc.InspectNormals(normals).convention == .OpenGL, "generated layer validates");
		let generated = scope List<uint8>()..AddRange(normals.pixels);

		// From the visible composite: the same result while only the sprite is visible.
		var p = normals.Properties; p.visible = false; doc.SetLayerProperties(normals.id, p);
		let fromComposite = doc.AddNormalMapLayer(null, settings, "composite", error);
		Check(fromComposite != null && Same(fromComposite.pixels, generated), "generation from the composite");
		doc.History.Undo(doc);
		doc.History.Undo(doc);
		Check(doc.layers.Count == 2 && normals.visible, "undo removes the generated layer");

		Tool(doc, "convert convention", scope () => doc.FlipNormalGreen(normals));
		Check(doc.InspectNormals(normals).convention == .DirectX && Px(normals, 24, 10)[1] < 70, "converted to DirectX");
		doc.FlipNormalGreen(normals);
		Check(Same(normals.pixels, generated), "converting twice restores every byte");

		let paint = doc.AddRasterLayer("paint");
		doc.FillRect(paint, .(0, 0, 48, 48), .(128, 128, 255, 255));
		var brush = ImageBrush(6);
		let tilted = Vector3(1, 1, 1.41421356f);
		Tool(doc, "normal brush", scope [&] () => doc.NormalBrushStroke(paint, ImagePoint[1](.(12, 12)), brush, tilted, .OpenGL));
		Check(Px(paint, 12, 12)[0] == 191 && Px(paint, 12, 12)[1] == 191 && Px(paint, 12, 12)[2] == 218 && Flat(Px(paint, 30, 30)),
			"brush paints the direction under it only");
		Tool(doc, "normal brush DirectX", scope [&] () => doc.NormalBrushStroke(paint, ImagePoint[1](.(36, 12)), brush, tilted, .DirectX));
		Check(Px(paint, 36, 12)[0] == 191 && Px(paint, 36, 12)[1] == 64, "DirectX stores the painted up direction as low green");
		brush.opacity = 0.5f;
		Tool(doc, "half strength brush", scope [&] () => doc.NormalBrushStroke(paint, ImagePoint[1](.(12, 36)), brush, .(1, 0, 0), .OpenGL));
		let half = Px(paint, 12, 36);
		Check(Math.Abs((int)half[0] - 218) <= 1 && Math.Abs((int)half[2] - 218) <= 1 && half[1] == 128, "partial strength stays unit length");
		Check(doc.InspectNormals(paint).IsValid, "painted layer validates");
		brush.opacity = 1;
		doc.SelectRect(.(0, 0, 12, 48));
		Tool(doc, "flatten in selection", scope [&] () => doc.NormalBrushStroke(paint, ImagePoint[1](.(12, 12)), brush, NormalMap.Flat, .OpenGL));
		Check(Flat(Px(paint, 11, 12)) && Px(paint, 12, 12)[0] == 191, "brush is clipped to the selection");
		doc.Deselect();

		Check(Flat(Px(paint, 18, 12)), "flat outside the painted dab");
		Tool(doc, "blur brush", scope [&] () => doc.NormalBlurStroke(paint, ImagePoint[1](.(17, 12)), ImageBrush(4), 2));
		Check(!Flat(Px(paint, 18, 12), 2) && Px(paint, 36, 12)[1] == 64, "blur brush softens locally");
		Tool(doc, "blur layer", scope () => doc.BlurNormals(paint, 1.5f));
		Check(doc.InspectNormals(paint).IsValid && Flat(Px(paint, 47, 47)), "blur keeps unit length and flat areas");

		let emboss = doc.AddRasterLayer("emboss");
		doc.FillRect(emboss, .(0, 0, 48, 48), .(128, 128, 255, 255));
		var wide = ImageBrush(10, 0);
		Tool(doc, "emboss raise", scope [&] () => doc.NormalEmbossStroke(emboss, ImagePoint[1](.(24, 24)), wide, 8, .OpenGL));
		Check(Px(emboss, 18, 24)[0] < 100 && Px(emboss, 30, 24)[0] > 156 && Px(emboss, 24, 18)[1] > 156 &&
			Px(emboss, 24, 30)[1] < 100 && Flat(Px(emboss, 2, 2)), "a raised dab faces away from its middle");
		Check(doc.InspectNormals(emboss).convention == .OpenGL, "emboss handedness");
		Tool(doc, "emboss lower", scope [&] () => doc.NormalEmbossStroke(emboss, ImagePoint[1](.(24, 24)), wide, -8, .OpenGL));
		var level = true;
		for (int32 y < 48) for (int32 x < 48) level &= Flat(Px(emboss, x, y), 2);
		Check(level, "lowering by the same depth restores a flat surface");
		Tool(doc, "emboss dent DirectX", scope [&] () => doc.NormalEmbossStroke(emboss, ImagePoint[2](.(10, 24), .(38, 24)), wide, -8, .DirectX));
		Check(Px(emboss, 24, 18)[1] > 156 && Px(emboss, 24, 30)[1] < 100, "a DirectX dent has high green above it");

		// Combine: two ramps of half a slope add up to 45 degrees.
		let ramp = doc.AddRasterLayer("ramp");
		for (int32 x < 48) doc.FillRect(ramp, .(x, 0, 1, 48), .((.)(x * 4), (.)(x * 4), (.)(x * 4), 255));
		let sum = doc.AddRasterLayer("sum");
		var half45 = NormalMapSettings();
		half45.strength = 31.875f;
		Tool(doc, "generate into layer", scope [&] () => doc.GenerateNormalMap(sum, ramp, half45, error));
		Tool(doc, "combine detail", scope [&] () => doc.GenerateNormalMap(sum, ramp, half45, error, .Combine));
		let added = Px(sum, 20, 20);
		Check(Math.Abs((int)added[0] - 37) <= 1 && added[1] == 128 && Math.Abs((int)added[2] - 218) <= 1, "combined slopes add");
		let flatSource = doc.AddRasterLayer("flat source");
		doc.FillRect(flatSource, .(0, 0, 48, 48), .(77, 77, 77, 255));
		let undo = doc.History.UndoCount;
		Check(doc.GenerateNormalMap(sum, flatSource, half45, error, .Combine) && doc.History.UndoCount == undo,
			"combining a flat height records nothing");
		doc.SelectRect(.(0, 0, 24, 48));
		Tool(doc, "generate in selection", scope [&] () => doc.GenerateNormalMap(sum, flatSource, half45, error));
		Check(Flat(Px(sum, 20, 20)) && !Flat(Px(sum, 30, 20)), "generation is limited to the selection");
		doc.Deselect();
		let inPlace = doc.AddRasterLayer("in place");
		doc.FillRect(inPlace, .(0, 0, 48, 48), .(10, 10, 10, 255));
		Tool(doc, "convert height layer in place", scope [&] () => doc.GenerateNormalMap(inPlace, inPlace, half45, error));
		Check(Flat(Px(inPlace, 20, 20)), "in-place conversion");

		// A layer smaller than the canvas grows under the brush; blur never grows it.
		let dot = scope List<uint8>();
		Gray(dot, 8, 8, scope (x, y) => 255);
		let dotPath = scope $"{folder}/dot.png";
		Check(Native.tn_image_write_png(dotPath.CStr(), dot.Ptr, 8, 8), "write a small picture");
		ImageLayer small = null;
		if (doc.ImportRaster(dotPath, "small", error) case .Ok(let imported)) small = imported;
		Check(small != null && small.width == 8, scope $"small layer: {error}");
		if (small == null) return;
		Tool(doc, "brush grows a layer", scope [&] () => doc.NormalBrushStroke(small, ImagePoint[1](.(20, 4)), ImageBrush(3), tilted, .OpenGL));
		Check(small.width > 8 && Px(small, 20, 4)[0] == 191, "grown layer painted");

		// Colour tools can leave invalid vectors; renormalizing repairs them.
		let broken = doc.AddRasterLayer("broken");
		doc.FillRect(broken, .(0, 0, 4, 4), .(200, 128, 255, 255));
		doc.FillRect(broken, .(4, 0, 4, 4), .(128, 128, 10, 255));
		let report = doc.InspectNormals(broken);
		Check(report.pixels == 32 && report.denormalized == 32 && report.backFacing == 16, "invalid pixels counted");
		Tool(doc, "renormalize", scope () => doc.RenormalizeNormals(broken));
		Check(doc.InspectNormals(broken).IsValid && Px(broken, 6, 1)[2] >= 128 && Px(broken, 12, 12)[3] == 0,
			"renormalized, transparent pixels untouched");

		let vector = doc.AddVectorLayer("vector", "");
		let steps = doc.History.UndoCount;
		Check(!doc.NormalBrushStroke(vector, ImagePoint[1](.(5, 5)), brush, NormalMap.Flat, .OpenGL) &&
			!doc.NormalBrushStroke(paint, ImagePoint[1](.(5, 5)), brush, .(0, 0, 0), .OpenGL) &&
			!doc.NormalBrushStroke(paint, ImagePoint[1](.(5, 5)), brush, .(0, 0, -1), .OpenGL) &&
			!doc.NormalBrushStroke(paint, ImagePoint[1](.(5, 5)), brush, .(float.NaN, 0, 1), .OpenGL) &&
			!doc.NormalEmbossStroke(paint, ImagePoint[1](.(5, 5)), brush, float.NaN, .OpenGL) &&
			!doc.NormalBlurStroke(paint, ImagePoint[1](.(5, 5)), brush, 0) && !doc.BlurNormals(vector, 1) &&
			!doc.RenormalizeNormals(null) && !doc.FlipNormalGreen(vector) &&
			!doc.GenerateNormalMap(vector, sprite, settings, error) && !doc.GenerateNormalMap(paint, vector, settings, error) &&
			doc.AddNormalMapLayer(vector, settings, "no", error) == null, "bad arguments refused");
		Check(doc.NormalEmbossStroke(paint, ImagePoint[1](.(5, 5)), brush, 0, .OpenGL) &&
			doc.NormalBrushStroke(paint, ImagePoint[1](.(-90, -90)), brush, NormalMap.Flat, .OpenGL) &&
			doc.History.UndoCount == steps, "refusals and no-ops record nothing");

		// Saved and exported normals are the layer's bytes.
		for (let layer in doc.layers)
		{
			var properties = layer.Properties;
			properties.visible = layer == normals;
			doc.SetLayerProperties(layer.id, properties);
		}
		let path = scope $"{folder}/normals.timage";
		Check(doc.Save(path, error), scope $"save: {error}");
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error) && Same(reopened.Find(normals.id).pixels, normals.pixels), scope $"reopen: {error}");
		let picture = scope $"{folder}/hero_normal.png";
		Check(reopened.ExportAs(picture, .Png, 90, error), scope $"export: {error}");
		ImageLayer back = null;
		if (reopened.ImportRaster(picture, "reimport", error) case .Ok(let layer)) back = layer;
		Check(back != null && Same(back.pixels, normals.pixels), "exported PNG keeps every normal byte");
		Check(Textures.KindOf(picture) == .Normal, "the engine reads a *_normal picture as a normal map");
	}

	static void ImportKeys(StringView folder)
	{
		let options = TextureOptions.Parse("textureKind = normal\nnormalY = directx\n");
		Check(options.Content == .Normal && options.NormalY == .DirectX, "normal .import keys parse");
		let kept = ImageExportSettings.MergeImportText("textureKind = normal\nnormalY = directx\n", TextureOptions(), .. scope .());
		let keptOptions = TextureOptions.Parse(kept);
		Check(keptOptions.Content == .Normal && keptOptions.NormalY == .DirectX, "unstated keys are kept in an existing .import");

		let error = scope String();
		let doc = scope ImageDocument(4, 4);
		Check(doc.exportSettings.Parse("textureKind = normal\nnormalY = opengl\n", error), "export settings accept the keys");
		let path = scope $"{folder}/import-keys.timage";
		let reopened = scope ImageDocument();
		Check(doc.exportSettings.Parse("textureKind = normal\nnormalY = opengl\n", error) && doc.Save(path, error) &&
			reopened.Load(path, error) && reopened.exportSettings.texture.Content == .Normal &&
			reopened.exportSettings.texture.NormalY == .OpenGL, scope $"the document keeps the keys: {error}");

		// A name without "normal" in it is still read as one when its .import says so.
		let picture = scope $"{folder}/bumps.png";
		File.WriteAllText(scope $"{picture}.import", "textureKind = normal\n").IgnoreError();
		TextureOptionsFor.Forget(picture);
		Check(Textures.KindOf(picture) == .Normal, "the .import decides the texture kind");
	}

	/// The tools that write the exported normal map record its texture keys in the same undo step.
	static void AutoKeys()
	{
		let doc = scope ImageDocument(32, 32);
		let sprite = doc.AddRasterLayer("sprite");
		doc.DrawShape(sprite, .Ellipse, .(4, 4, 24, 24), true, 0, .(180, 120, 60, 255));
		let error = scope String();
		var settings = NormalMapSettings();
		settings.source = .Alpha; settings.bevel = 4; settings.strength = 4; settings.convention = .DirectX;
		bool Stated(NormalYConvention convention) =>
			doc.exportSettings.texture.Content == .Normal && doc.exportSettings.texture.NormalY == convention;
		bool Unstated() => doc.exportSettings.texture.Content == null && doc.exportSettings.texture.NormalY == null;

		var undo = doc.History.UndoCount;
		let normals = doc.AddNormalMapLayer(sprite, settings, "normals", error);
		Check(normals != null && Stated(.DirectX) && doc.History.UndoCount == undo + 1, "a generated top layer states its keys in one step");
		doc.History.Undo(doc);
		Check(Unstated() && doc.layers.Count == 1, "undo removes the layer and the keys");
		doc.History.Redo(doc);
		Check(Stated(.DirectX) && doc.layers.Count == 2, "redo restores both");
		let top = doc.layers[1];

		undo = doc.History.UndoCount;
		Check(doc.FlipNormalGreen(top) && Stated(.OpenGL) && doc.History.UndoCount == undo + 1, "flipping green flips normalY");
		doc.History.Undo(doc);
		Check(Stated(.DirectX), "one undo restores the flip and normalY");
		doc.History.Redo(doc);

		// A layer under the visible top one, or a hidden one, is not what the export shows.
		let fresh = scope ImageDocument(32, 32);
		let below = fresh.AddRasterLayer("below");
		fresh.AddRasterLayer("above");
		let points = ImagePoint[?](.(16, 16));
		Check(fresh.NormalBrushStroke(below, points, .(4, 1), .(0.5f, 0, 0.8f), .OpenGL) &&
			fresh.exportSettings.texture.Content == null, "a covered layer states nothing");
		let hidden = fresh.layers[1];
		var properties = hidden.Properties; properties.visible = false; fresh.SetLayerProperties(hidden.id, properties);
		Check(fresh.FlipNormalGreen(hidden) && fresh.exportSettings.texture.NormalY == null, "a hidden layer states nothing");
		undo = fresh.History.UndoCount;
		let away = ImagePoint[?](.(-100, -100));
		Check(fresh.NormalBrushStroke(below, away, .(4, 1), .(0.5f, 0, 0.8f), .OpenGL) && fresh.History.UndoCount == undo &&
			fresh.exportSettings.texture.Content == null, "a stroke off the canvas records nothing");
		Check(fresh.NormalBrushStroke(below, points, .(4, 1), .(0, 0.5f, 0.8f), .OpenGL) &&
			fresh.exportSettings.texture.Content == .Normal && fresh.exportSettings.texture.NormalY == .OpenGL,
			"a stroke on the visible top layer states its keys");
	}

	/// What loading and exporting say about metadata that does not match the picture.
	static void Diagnostics(StringView folder)
	{
		let error = scope String(), warning = scope String();
		let doc = scope ImageDocument(32, 32);
		let sprite = doc.AddRasterLayer("sprite");
		doc.DrawShape(sprite, .Ellipse, .(4, 4, 24, 24), true, 0, .(180, 120, 60, 255));
		var settings = NormalMapSettings();
		settings.source = .Alpha; settings.bevel = 8; settings.strength = 8;
		let normals = doc.AddNormalMapLayer(sprite, settings, "normals", error);
		let path = scope $"{folder}/diagnose.timage";
		Check(normals != null && doc.Export(path, error, null, warning) && warning.IsEmpty, scope $"a matching export warns of nothing: {warning}{error}");

		let wrong = scope ImageExportSettings();
		wrong.CopyFrom(doc.exportSettings);
		wrong.texture.NormalY = .DirectX;
		doc.SetExportSettings(wrong);
		warning.Clear();
		Check(doc.Export(path, error, null, warning) && warning.Contains("renderer reads OpenGL") &&
			warning.Contains("declared DirectX but its slopes look OpenGL"), scope $"a wrong convention is reported: {warning}");

		wrong.texture.NormalY = .OpenGL;
		doc.SetExportSettings(wrong);
		doc.DrawShape(normals, .Rectangle, .(0, 0, 4, 4), true, 0, .(255, 255, 255, 255));
		warning.Clear();
		Check(doc.Export(path, error, null, warning) && warning.Contains("16 pixels that are not unit length"),
			scope $"pixels that are not normals are reported: {warning}");

		// Loading: the .import against the slot the picture is loaded for.
		let picture = scope $"{folder}/slot.png";
		File.WriteAllText(scope $"{picture}.import", "textureKind = data\n").IgnoreError();
		TextureOptionsFor.Forget(picture);
		let message = scope String();
		Textures.Diagnose(picture, .Normal, message);
		Check(message.Contains("loaded as normal") && message.Contains("textureKind = data"), scope $"slot mismatch: {message}");
		message.Clear();
		Textures.Diagnose(picture, .Data, message);
		Check(message.IsEmpty, "matching metadata says nothing");
		File.WriteAllText(scope $"{picture}.import", "textureKind = normal\nnormalY = directx\n").IgnoreError();
		TextureOptionsFor.Forget(picture);
		Textures.Diagnose(picture, .Normal, message);
		Check(message.Contains("normalY = directx"), scope $"unread convention: {message}");
	}

	/// A project-relative name finds its `.import`, and a normal map's smaller levels are unit length again.
	static void Loading(StringView folder)
	{
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		File.WriteAllText(scope $"{folder}/relative-bumps.png.import", "textureKind = normal\n").IgnoreError();
		File.WriteAllText(scope $"{folder}/relative-normal.png.import", "textureKind = color\n").IgnoreError();
		TextureOptionsFor.ForgetAll();
		Check(Textures.KindOf("relative-bumps.png") == .Normal && Textures.KindOf("relative-normal.png") == .Color,
			"a project-relative picture's .import decides its kind");
		Assets.ProjectPath.Set(project);
		TextureOptionsFor.ForgetAll();

		// Columns leaning +X and -X by turns: their average is short, and only a normal map's is made unit again.
		let pixels = scope List<uint8>(); pixels.Count = 4 * 4 * 4;
		for (int i < 16)
		{
			let p = pixels.Ptr + i * 4;
			float lean = (i & 1) == 0 ? 0.6f : -0.6f;
			NormalMap.Encode(.(lean, 0, 0.8f), .OpenGL, p);
			p[3] = 255;
		}
		for (let kind in TextureKind[?](.Normal, .Data))
		{
			int blue = kind == .Normal ? 255 : 230;
			let mips = Textures.MakeMips(pixels, 4, 4, kind, 0, let w, let h, let levels);
			defer delete mips;
			Check(mips != null && w == 4 && levels == 3 && Math.Abs(mips[4 * 4 * 4 + 2] - blue) <= 1,
				scope $"{kind} mip level 1 blue");
		}
	}

	public static int Run(StringView folder)
	{
		sFailed = sChecks = 0;
		KnownAnswers(); AlphaBevel(); Tiling(); Handedness(); Tools(folder); ImportKeys(folder);
		AutoKeys(); Diagnostics(folder); Loading(folder);
		Console.WriteLine(scope $"D8a normal-map: {sChecks} checks, RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
