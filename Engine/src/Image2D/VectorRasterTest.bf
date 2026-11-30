using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D7b gate (part of `--image2d-test`): vector rasterization. Known-answer pixels at 0.5x/1x/2x for fills (fractional
/// coverage, both fill rules), strokes (caps, joins, miter limit, closed contours, overlap, transforms), layer
/// compositing (offset, opacity, blend, visibility), raster resampling, determinism, and export at the document's
/// saved scale with exact reimport.
static class VectorRasterTest
{
	static int sFailed;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D7b vector-raster: {what}"); }
	}

	static mixin TempPath(StringView name) { scope:mixin String()..AppendF("{}/{}", sDir, name) }

	/// A rendered picture.
	class Picture
	{
		public int32 width, height;
		public List<uint8> pixels = new .() ~ delete _;
		public int Alpha(int x, int y) => pixels[(y * width + x) * 4 + 3];
		public double Area
		{
			get
			{
				int64 sum = 0;
				for (int i = 3; i < pixels.Count; i += 4) sum += pixels[i];
				return sum / 255.0;
			}
		}
		public bool Same(Picture o) => width == o.width && height == o.height && ImageDocument.SameBytes(pixels, o.pixels);
	}

	static Picture Render(ImageDocument doc, float scale)
	{
		let picture = new Picture();
		let error = scope String();
		Check(doc.ScaledSize(scale, out picture.width, out picture.height, error), scope $"scaled size ({error})");
		Check(doc.CompositeScaled(picture.pixels, picture.width, picture.height, error), scope $"composite ({error})");
		return picture;
	}

	/// A one-vector-layer document holding `drawing`.
	static ImageDocument Doc(int32 width, int32 height, VectorDrawing drawing)
	{
		let doc = new ImageDocument(width, height);
		let text = scope String(); drawing.Serialize(text);
		let error = scope String();
		Check(doc.SetVectorSource(doc.AddVectorLayer("vector", ""), text, error), scope $"set source ({error})");
		return doc;
	}

	static Picture Draw(int32 width, int32 height, VectorDrawing drawing, float scale = 1)
	{
		let doc = scope:: ImageDocument(width, height);
		let text = scope String(); drawing.Serialize(text);
		doc.AddVectorLayer("vector", text);
		return Render(doc, scale);
	}

	static VectorStyle Fill(uint8 r, uint8 g, uint8 b, uint8 a = 255, VectorFillRule rule = .NonZero)
	{
		var style = VectorStyle.Default;
		style.fillColor = .(r, g, b, a); style.fillRule = rule;
		return style;
	}

	static VectorStyle Stroke(float width, VectorJoin join = .Miter, VectorCap cap = .Butt, float miterLimit = 4, uint8 alpha = 255)
	{
		var style = VectorStyle.Default;
		style.fill = false; style.stroke = true; style.strokeColor = .(0, 0, 255, alpha);
		style.strokeWidth = width; style.join = join; style.cap = cap; style.miterLimit = miterLimit;
		return style;
	}

	static VectorNode Add(VectorDrawing drawing, bool closed, VectorStyle style, params Span<Vector2> positions)
	{
		let points = scope List<VectorPoint>();
		for (let p in positions) points.Add(.(p.x, p.y));
		return drawing.AddPath("path", points, closed, style);
	}

	/// Every pixel's alpha equals `expected(x, y)`; reports the first that does not.
	static void Expect(Picture picture, delegate int(int, int) expected, StringView what)
	{
		for (int y < picture.height)
			for (int x < picture.width)
			{
				let want = expected(x, y);
				if (picture.Alpha(x, y) != want)
				{
					Check(false, scope $"{what}: pixel {x},{y} alpha {picture.Alpha(x, y)}, expected {want}");
					return;
				}
			}
	}

	static void ExpectBox(Picture picture, int x0, int y0, int x1, int y1, StringView what) =>
		Expect(picture, scope (x, y) => (x >= x0 && x < x1 && y >= y0 && y < y1) ? 255 : 0, what);

	static readonly float[3] sScales = .(0.5f, 1, 2);

	static void Fills()
	{
		let rect = scope VectorDrawing();
		Add(rect, true, Fill(200, 30, 40), .(2, 2), .(6, 2), .(6, 6), .(2, 6));
		for (let s in sScales)
		{
			let picture = Draw(8, 8, rect, s); defer delete picture;
			Check(picture.width == (int)(8 * s) && picture.height == (int)(8 * s), scope $"rect size at {s}x");
			ExpectBox(picture, (int)(2 * s), (int)(2 * s), (int)(6 * s), (int)(6 * s), scope $"rect fill at {s}x");
			let at = ((int)(3 * s) * picture.width + (int)(3 * s)) * 4;
			Check(picture.pixels[at] == 200 && picture.pixels[at + 1] == 30 && picture.pixels[at + 2] == 40, scope $"rect colour at {s}x");
		}

		// Fractional edges: x 1.5..3, y 0.25..4.
		let thin = scope VectorDrawing();
		Add(thin, true, Fill(0, 0, 0), .(1.5f, 0.25f), .(3, 0.25f), .(3, 4), .(1.5f, 4));
		{
			let one = Draw(4, 4, thin); defer delete one;
			Check(one.Alpha(0, 1) == 0 && one.Alpha(1, 1) == 128 && one.Alpha(2, 1) == 255 && one.Alpha(3, 1) == 0, "1x horizontal coverage");
			Check(one.Alpha(2, 0) == 191, scope $"1x vertical coverage {one.Alpha(2, 0)}");
			let two = Draw(4, 4, thin, 2); defer delete two;
			Check(two.Alpha(2, 2) == 0 && two.Alpha(3, 2) == 255 && two.Alpha(5, 2) == 255 && two.Alpha(6, 2) == 0, "2x horizontal coverage");
			Check(two.Alpha(4, 0) == 128, "2x vertical coverage");
			let half = Draw(4, 4, thin, 0.5f); defer delete half;
			Check(half.Alpha(0, 1) == 64 && half.Alpha(1, 1) == 128, scope $"0.5x horizontal coverage {half.Alpha(0, 1)} {half.Alpha(1, 1)}");
		}

		// A diagonal edge covers exactly half of each pixel it crosses; an open path fills as if closed.
		let triangle = scope VectorDrawing();
		Add(triangle, true, Fill(0, 0, 0), .(0, 0), .(4, 0), .(0, 4));
		let open = scope VectorDrawing();
		Add(open, false, Fill(0, 0, 0), .(0, 0), .(4, 0), .(0, 4));
		for (let s in sScales)
		{
			let picture = Draw(4, 4, triangle, s); defer delete picture;
			let edge = (int)(4 * s) - 1;
			Expect(picture, scope (x, y) => (x + y < edge) ? 255 : ((x + y == edge) ? 128 : 0), scope $"triangle at {s}x");
			let implicitly = Draw(4, 4, open, s); defer delete implicitly;
			Check(picture.Same(implicitly), scope $"open path fills like the closed one at {s}x");
		}

		// Two squares wound the same way in one contour: the inner one is a hole only under even-odd.
		for (let rule in VectorFillRule[?](.NonZero, .EvenOdd))
		{
			let drawing = scope VectorDrawing();
			Add(drawing, true, Fill(0, 0, 0, 255, rule), .(0, 0), .(8, 0), .(8, 8), .(0, 8), .(0, 0), .(2, 2), .(6, 2), .(6, 6), .(2, 6), .(2, 2));
			for (let s in sScales)
			{
				let picture = Draw(8, 8, drawing, s); defer delete picture;
				let low = (int)(2 * s), high = (int)(6 * s);
				Expect(picture, scope (x, y) => (rule == .EvenOdd && x >= low && x < high && y >= low && y < high) ? 0 : 255,
					scope $"{rule} double square at {s}x");
			}
		}

		// Curves: area of a circle, and its quarter symmetry.
		let circle = scope VectorDrawing();
		let points = scope List<VectorPoint>();
		VectorDrawing.Ellipse(points, 24, 24, 20, 20);
		circle.AddPath("circle", points, true, Fill(0, 0, 0));
		for (let s in sScales)
		{
			let picture = Draw(48, 48, circle, s); defer delete picture;
			let want = Math.PI_d * 400 * s * s;
			Check(Math.Abs(picture.Area - want) < want * 0.006, scope $"circle area at {s}x: {picture.Area:0.0} vs {want:0.0}");
			int worst = 0;
			for (int y < picture.height)
				for (int x < picture.width)
					worst = Math.Max(worst, Math.Abs(picture.Alpha(x, y) - picture.Alpha(picture.width - 1 - x, y)));
			Check(worst <= 2, scope $"circle mirror symmetry at {s}x ({worst})");
		}

		// Geometry far outside the canvas is clipped, not wrapped or overflowed.
		let huge = scope VectorDrawing();
		Add(huge, true, Fill(0, 0, 0), .(-1e7f, -1e7f), .(1e7f, -1e7f), .(1e7f, 1e7f), .(-1e7f, 1e7f));
		let far = Add(huge, true, Fill(255, 0, 0), .(-90, 1), .(-80, 1), .(-80, 5));
		huge.TransformNode(far.id, VectorAffine.Scale(1e6f, 1e6f, .Zero));
		let covered = Draw(8, 8, huge, 2); defer delete covered;
		ExpectBox(covered, 0, 0, 16, 16, "a canvas-covering huge rectangle");
	}

	static void Strokes()
	{
		// Caps on a horizontal line.
		let butt = scope VectorDrawing(), square = scope VectorDrawing(), round = scope VectorDrawing();
		Add(butt, false, Stroke(2, .Miter, .Butt), .(2, 4), .(6, 4));
		Add(square, false, Stroke(2, .Miter, .Square), .(2, 4), .(6, 4));
		Add(round, false, Stroke(2, .Miter, .Round), .(2, 4), .(6, 4));
		for (let s in sScales)
		{
			let b = Draw(8, 8, butt, s), q = Draw(8, 8, square, s), r = Draw(8, 8, round, s);
			defer { delete b; delete q; delete r; }
			if (s >= 1)
			{
				ExpectBox(b, (int)(2 * s), (int)(3 * s), (int)(6 * s), (int)(5 * s), scope $"butt cap at {s}x");
				ExpectBox(q, (int)(1 * s), (int)(3 * s), (int)(7 * s), (int)(5 * s), scope $"square cap at {s}x");
			}
			else
			{
				Expect(b, scope (x, y) => (x >= 1 && x < 3 && (y == 1 || y == 2)) ? 128 : 0, "butt cap at 0.5x");
				Check(q.Alpha(0, 1) == 64 && q.Alpha(1, 1) == 128 && q.Alpha(3, 2) == 64, "square cap at 0.5x");
			}
			bool between = true;
			for (int i = 3; i < r.pixels.Count; i += 4) between &= r.pixels[i] >= b.pixels[i] && r.pixels[i] <= q.pixels[i];
			Check(between && !r.Same(b) && !r.Same(q), scope $"round cap lies between butt and square at {s}x");
			if (s == 2)
			{
				let want = (4 * 2 + Math.PI_d) * 4;
				Check(Math.Abs(r.Area - want) < 0.6, scope $"round cap area {r.Area:0.00} vs {want:0.00}");
			}
		}

		// Joins at a right angle; the outer corner square is x 10..12, y 0..2.
		Picture Corner(VectorJoin join, float limit, float s, bool reversed = false)
		{
			let drawing = scope VectorDrawing();
			if (reversed) Add(drawing, false, Stroke(4, join, .Butt, limit), .(10, 10), .(10, 2), .(2, 2));
			else Add(drawing, false, Stroke(4, join, .Butt, limit), .(2, 2), .(10, 2), .(10, 10));
			return Draw(14, 14, drawing, s);
		}
		for (let s in sScales)
		{
			let miter = Corner(.Miter, 4, s), bevel = Corner(.Bevel, 4, s), arc = Corner(.Round, 4, s);
			defer { delete miter; delete bevel; delete arc; }
			let right = (int)(12 * s) - 1;
			Check(miter.Alpha(right, 0) == 255, scope $"miter fills the outer corner at {s}x");
			Check(bevel.Alpha(right, 0) == (s < 1 ? 128 : 0), scope $"bevel cuts the outer corner at {s}x ({bevel.Alpha(right, 0)})");
			// Area inside the corner square: all of it, half of it, or a quarter disk of radius 2.
			double CornerArea(Picture picture)
			{
				int64 sum = 0;
				for (int y = 0; y < (int)(2 * s); y++)
					for (int x = (int)(10 * s); x < (int)(12 * s); x++)
						sum += picture.Alpha(x, y);
				return sum / 255.0;
			}
			Check(CornerArea(miter) == 4 * s * s && Math.Abs(CornerArea(bevel) - 2 * s * s) < 0.02, scope $"miter and bevel corner areas at {s}x");
			// The inscribed polygon may fall short by the flatness tolerance along the arc.
			Check(Math.Abs(CornerArea(arc) - Math.PI_d * s * s) < VectorRaster.Tolerance * Math.PI_d * s + 0.02, scope $"round join corner area at {s}x ({CornerArea(arc):0.000})");
			for (let join in VectorJoin[?](.Miter, .Round, .Bevel))
			{
				let forward = Corner(join, 4, s), backward = Corner(join, 4, s, true);
				defer { delete forward; delete backward; }
				int worst = 0;
				for (int i < forward.pixels.Count) worst = Math.Max(worst, Math.Abs((int)forward.pixels[i] - backward.pixels[i]));
				Check(worst <= (join == .Round ? 1 : 0), scope $"{join} join is direction independent at {s}x ({worst})");
			}
			// 90 degrees has miter ratio 1.414: a lower limit bevels, a higher one miters.
			let low = Corner(.Miter, 1.4f, s), high = Corner(.Miter, 1.5f, s);
			defer { delete low; delete high; }
			Check(low.Same(bevel) && high.Same(miter), scope $"miter limit at {s}x");
		}
		{
			let bevel = Corner(.Bevel, 4, 1); defer delete bevel;
			Check(bevel.Alpha(10, 0) == 128 && bevel.Alpha(11, 1) == 128 && bevel.Alpha(10, 1) == 255, "bevel diagonal is exact at 1x");
		}

		// A closed contour joins at every anchor, including the closing one.
		let frame = scope VectorDrawing();
		Add(frame, true, Stroke(2), .(3, 3), .(11, 3), .(11, 11), .(3, 11));
		for (let s in sScales)
		{
			if (s < 1) continue;
			let picture = Draw(14, 14, frame, s); defer delete picture;
			Expect(picture, scope (x, y) =>
				(x >= 2 * s && x < 12 * s && y >= 2 * s && y < 12 * s && !(x >= 4 * s && x < 10 * s && y >= 4 * s && y < 10 * s)) ? 255 : 0,
				scope $"closed square stroke at {s}x");
		}

		// Overlapping pieces unite: a translucent stroke doubling back never darkens.
		let back = scope VectorDrawing();
		Add(back, false, Stroke(2, .Bevel, .Butt, 4, 128), .(1, 2), .(7, 2), .(1, 2));
		{
			let picture = Draw(8, 4, back); defer delete picture;
			Expect(picture, scope (x, y) => (x >= 1 && x < 7 && y >= 1 && y < 3) ? 128 : 0, "translucent overlap");
		}

		// Transforms act on the stroke too: anisotropic scale widens it, mirroring keeps it.
		let wide = scope VectorDrawing();
		let line = Add(wide, false, Stroke(2), .(2, 1), .(2, 7));
		wide.TransformNode(line.id, VectorAffine.Scale(2, 1, .Zero));
		{
			let picture = Draw(8, 8, wide); defer delete picture;
			ExpectBox(picture, 2, 1, 6, 7, "scaled stroke");
		}
		let ell = scope VectorDrawing();
		let path = Add(ell, false, Stroke(4, .Miter, .Square), .(2, 2), .(10, 2), .(10, 10));
		{
			let plain = Draw(14, 14, ell); defer delete plain;
			ell.TransformNode(path.id, VectorAffine.Scale(-1, 1, .(7, 7)));
			let mirrored = Draw(14, 14, ell); defer delete mirrored;
			Expect(mirrored, scope (x, y) => plain.Alpha(13 - x, y), "mirrored stroke");
		}

		// Zero-length strokes: a dot for round and square caps, nothing for butt.
		for (let cap in VectorCap[?](.Butt, .Round, .Square))
		{
			let dot = scope VectorDrawing();
			Add(dot, false, Stroke(2, .Miter, cap), .(4, 4), .(4, 4));
			let picture = Draw(8, 8, dot, 2); defer delete picture;
			if (cap == .Butt) Check(picture.Area == 0, "zero-length butt draws nothing");
			else if (cap == .Square) ExpectBox(picture, 6, 6, 10, 10, "zero-length square cap");
			else Check(Math.Abs(picture.Area - Math.PI_d * 4) < 0.6, scope $"zero-length round cap area {picture.Area:0.00}");
		}

		// A curved stroke is a ring of the right area.
		let ring = scope VectorDrawing();
		let points = scope List<VectorPoint>();
		VectorDrawing.Ellipse(points, 24, 24, 18, 18);
		ring.AddPath("ring", points, true, Stroke(4));
		for (let s in sScales)
		{
			let picture = Draw(48, 48, ring, s); defer delete picture;
			let want = Math.PI_d * (20 * 20 - 16 * 16) * s * s;
			Check(Math.Abs(picture.Area - want) < want * 0.01, scope $"ring area at {s}x: {picture.Area:0.0} vs {want:0.0}");
			Check(picture.Alpha(picture.width / 2, picture.height / 2) == 0, scope $"ring centre is empty at {s}x");
		}
	}

	/// Every vector feature at once, over a raster background.
	static ImageDocument Sample()
	{
		let drawing = scope VectorDrawing();
		let points = scope List<VectorPoint>();
		var style = Fill(220, 40, 20, 200, .EvenOdd);
		style.stroke = true; style.strokeColor = .(10, 20, 30, 180); style.strokeWidth = 3.5f; style.join = .Round; style.cap = .Round;
		VectorDrawing.Polygon(points, 20, 20, 17, 7, 6);
		let star = drawing.AddPath("star", points, true, style);
		VectorDrawing.Rectangle(points, 18, 12, 40, 28, 9);
		style.join = .Miter; style.fillColor = .(20, 90, 240, 120);
		let rect = drawing.AddPath("rect", points, true, style);
		let curve = scope VectorPoint[](.(.(4, 44), .Zero, .(30, -60), .Corner), .(.(60, 44), .(-30, -60), .Zero, .Corner));
		style.fill = false; style.cap = .Square; style.join = .Bevel;
		drawing.AddPath("curve", curve, false, style);
		let group = drawing.Group(scope uint32[](star.id, rect.id), "group");
		drawing.TransformNode(group.id, VectorAffine.Rotate(13.7f, .(32, 24)));
		let doc = Doc(64, 48, drawing);
		let back = doc.AddRasterLayer("back", 0);
		doc.FillRect(back, .(0, 0, 40, 48), .(240, 220, 100, 255));
		return doc;
	}

	static void Layers()
	{
		let doc = Sample(); defer delete doc;
		let vector = doc.layers[1];
		var props = vector.Properties;

		// The vector layer alone, then the same pixels held by a raster layer under the same layer settings.
		doc.SetLayerProperties(doc.layers[0].id, .() { visible = false, opacity = 1 });
		let alone = Render(doc, 1); defer delete alone;
		Check(alone.Area > 200, "the sample vector layer draws");
		doc.History.Undo(doc);
		for (let blend in ImageBlendMode[?](.Normal, .Multiply, .Screen, .Add))
		{
			props.blend = blend; props.opacity = 0.6f;
			doc.SetLayerProperties(vector.id, props);
			let composed = Render(doc, 1); defer delete composed;
			let twin = scope ImageDocument(64, 48);
			let back = twin.AddRasterLayer("back");
			twin.FillRect(back, .(0, 0, 40, 48), .(240, 220, 100, 255));
			let held = twin.AddRasterLayer("held");
			held.pixels.Clear(); held.pixels.AddRange(alone.pixels);
			twin.SetLayerProperties(held.id, props);
			let expected = Render(twin, 1); defer delete expected;
			Check(composed.Same(expected), scope $"{blend} vector layer composites like a raster layer of its pixels");
		}

		// Offset moves the drawing; hidden and zero-opacity layers add nothing.
		let frame = scope VectorDrawing();
		Add(frame, true, Fill(0, 0, 0), .(1, 1), .(3, 1), .(3, 3), .(1, 3));
		let moved = Doc(8, 8, frame); defer delete moved;
		let layer = moved.layers[0];
		var p = layer.Properties; p.x = 2; p.y = 3;
		moved.SetLayerProperties(layer.id, p);
		for (let s in sScales)
		{
			let picture = Render(moved, s); defer delete picture;
			if (s >= 1) ExpectBox(picture, (int)(3 * s), (int)(4 * s), (int)(5 * s), (int)(6 * s), scope $"offset vector layer at {s}x");
		}
		Check(moved.ResizeCanvas(10, 10, 1, 1), "canvas resize");
		{
			let picture = Render(moved, 1); defer delete picture;
			ExpectBox(picture, 4, 5, 6, 7, "canvas resize moves vector content");
		}
		for (int hide < 2)
		{
			var q = layer.Properties;
			if (hide == 0) q.visible = false; else { q.visible = true; q.opacity = 0; }
			moved.SetLayerProperties(layer.id, q);
			let picture = Render(moved, 1); defer delete picture;
			Check(picture.Area == 0, "hidden or zero-opacity vector layer is empty");
		}

		// The single-pixel path agrees with the full composite everywhere.
		props.blend = .Multiply; props.x = -3; props.y = 5;
		doc.SetLayerProperties(vector.id, props);
		let full = Render(doc, 1); defer delete full;
		bool same = true;
		for (int32 y < doc.height)
			for (int32 x < doc.width)
			{
				let c = doc.CompositePixel(x, y);
				for (int i < 4) same &= c[i] == full.pixels[(y * doc.width + x) * 4 + i];
			}
		Check(same, "CompositePixel equals Composite with a vector layer");
	}

	static void Resampling()
	{
		let doc = scope ImageDocument(4, 4);
		let layer = doc.AddRasterLayer("pixels");
		doc.FillRect(layer, .(0, 0, 1, 1), .(255, 0, 0, 255));
		doc.FillRect(layer, .(0, 1, 1, 1), .(0, 0, 255, 255));
		doc.FillRect(layer, .(2, 2, 2, 2), .(10, 200, 30, 255));
		let one = Render(doc, 1); defer delete one;
		let two = Render(doc, 2); defer delete two;
		bool repeated = two.width == 8;
		for (int y < 8) for (int x < 8) for (int c < 4)
			repeated &= two.pixels[(y * 8 + x) * 4 + c] == one.pixels[((y / 2) * 4 + x / 2) * 4 + c];
		Check(repeated, "2x raster layers repeat pixels");
		let half = Render(doc, 0.5f); defer delete half;
		// Block 0: red and blue opaque, two transparent: half alpha, colour averaged by alpha.
		let want = uint8[16](128, 0, 128, 128, 0, 0, 0, 0, 0, 0, 0, 0, 10, 200, 30, 255);
		var expected = want;
		Check(half.width == 2 && half.height == 2 && ImageDocument.SameBytes(half.pixels, .(&expected[0], 16)), "0.5x raster layers area-average");

		// An odd size rounds half up and still covers the whole canvas.
		let odd = scope ImageDocument(3, 5);
		let fill = odd.AddRasterLayer("fill");
		odd.FillRect(fill, .(0, 0, 3, 5), .(9, 8, 7, 255));
		let small = Render(odd, 0.5f); defer delete small;
		Check(small.width == 2 && small.height == 3, scope $"3x5 at 0.5x is 2x3 ({small.width}x{small.height})");
		ExpectBox(small, 0, 0, 2, 3, "odd-size resample coverage");
		var p = fill.Properties; p.x = -1; p.y = 2;
		odd.SetLayerProperties(fill.id, p);
		let shifted = Render(odd, 2); defer delete shifted;
		ExpectBox(shifted, 0, 4, 4, 10, "offset raster layer at 2x");
	}

	static void Export()
	{
		let doc = Sample(); defer delete doc;
		let docPath = TempPath!("vector-export.timage");
		let error = scope String();
		let written = scope String();

		let plain = scope String(); doc.exportSettings.ToText(plain);
		Check(!plain.Contains("scale"), "the default scale is not written");
		for (let bad in StringView[?]("0", "-1", "nan", "17", "0.01", "two", ""))
		{
			let settings = scope ImageExportSettings();
			let message = scope String();
			Check(!settings.Parse(scope $"scale = {bad}\n", message) && !message.IsEmpty, scope $"scale '{bad}' is refused");
		}
		let settings = scope ImageExportSettings();
		settings.scale = 0;
		let steps = doc.History.UndoCount;
		Check(!doc.SetExportSettings(settings) && doc.History.UndoCount == steps && doc.exportSettings.scale == 1, "an invalid scale is not stored");

		for (let s in sScales)
		{
			settings.scale = s;
			doc.SetExportSettings(settings);
			Check(doc.Save(docPath, error), scope $"save at {s}x ({error})");
			let reopened = scope ImageDocument();
			Check(reopened.Load(docPath, error) && reopened.exportSettings.scale == s, scope $"scale {s} saved in the document ({error})");
			Check(reopened.Export(docPath, error, written), scope $"export at {s}x ({error})");
			let first = scope List<uint8>(); File.ReadAll(written, first).IgnoreError();
			let expected = Render(doc, s); defer delete expected;
			let imported = scope ImageDocument(1, 1);
			if (imported.ImportRaster(written, "re", error) case .Ok(let layer))
				Check(layer.width == expected.width && layer.height == expected.height && layer.width == (int)(64 * s) &&
					ImageDocument.SameBytes(layer.pixels, expected.pixels), scope $"export at {s}x reimports to the composite");
			else Check(false, scope $"reimport at {s}x ({error})");
			Check(doc.Export(docPath, error), "export again from the original document");
			let second = scope List<uint8>(); File.ReadAll(written, second).IgnoreError();
			Check(first.Count > 0 && ImageDocument.SameBytes(first, second), scope $"export bytes identical after reopen at {s}x");
			let again = Render(reopened, s); defer delete again;
			Check(again.Same(expected), scope $"pixels deterministic at {s}x");
			Console.WriteLine(scope $"D7b sample at {s}x: {expected.width}x{expected.height} crc32 {PackFile.Crc32(expected.pixels):X8}");
		}
		doc.History.Undo(doc);
		Check(doc.exportSettings.scale == 1, "undo restores the previous scale");

		// Too large, and unreadable visible vector layers: refused, nothing written.
		let big = scope ImageDocument(2048, 16);
		let target = TempPath!("refused.png");
		error.Clear();
		Check(!big.ExportAs(target, .Png, 0, error, null, 16) && error.Contains("larger") && !File.Exists(target), "an oversized export is refused");
		let broken = scope ImageDocument(8, 8);
		let layer = broken.AddVectorLayer("future", "tvec 99\n");
		error.Clear();
		Check(!broken.ExportPng(target, error) && error.Contains("future") && !File.Exists(target), "an unreadable visible vector layer blocks export");
		let preview = scope List<uint8>(); broken.Composite(preview);
		Check(preview.Count == 8 * 8 * 4, "the preview composite still works");
		broken.SetLayerProperties(layer.id, .() { visible = false, opacity = 1 });
		error.Clear();
		Check(broken.ExportPng(target, error) && File.Exists(target), scope $"a hidden unreadable layer does not ({error})");
	}

	public static int Run(StringView dir)
	{
		sFailed = 0;
		sDir.Set(dir);
		Fills(); Strokes(); Layers(); Resampling(); Export();
		Console.WriteLine(scope $"D7b vector-raster RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
