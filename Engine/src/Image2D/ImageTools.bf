using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D6b: paint and canvas tools on the D6a document model. Every tool is exactly one undo step: tools that grow a layer,
/// change its pixels and move the selection record all of it inside one `ImageHistory` group, and pixel changes go
/// through the `BeginPixelEdit`/`EndPixelEdit` bracket (before/after of the touched rectangle only). Selection coverage
/// scales every paint, fill, alpha and transform tool. Arithmetic is plain float with fixed rounding, so results are
/// deterministic. See docs/2d-suite/evidence/d6/tools.md.
enum ImageSelectionMode : uint8 { Replace, Add, Subtract, Intersect }
enum ImageShape : uint8 { Rectangle, Ellipse }
enum ImageAlphaMode : uint8 { Set, Multiply }
enum ImagePaintOp : uint8 { Over, Erase, PreserveAlpha }

struct ImageBrush
{
	public float radius;
	/// 0 = soft (linear falloff from the centre), 1 = hard edge with one pixel of antialiasing.
	public float hardness;
	/// Coverage limit for one stroke; overlapping dabs inside a stroke do not build up past it.
	public float opacity;
	/// Distance between dabs as a fraction of the radius.
	public float spacing;
	/// Paint colour only where the layer already has alpha (alpha lock).
	public bool preserveAlpha;

	public this(float radius, float hardness = 1, float opacity = 1)
	{
		this.radius = radius; this.hardness = hardness; this.opacity = opacity; spacing = 0.25f; preserveAlpha = false;
	}
}

struct ImagePoint
{
	public float x, y;
	public this(float x, float y) { this.x = x; this.y = y; }
}

/// Canvas-space affine map: x' = a*x + c*y + e, y' = b*x + d*y + f (pixel centres sit at +0.5).
struct ImageAffine
{
	public float a, b, c, d, e, f;
	public this(float a, float b, float c, float d, float e, float f) { this.a = a; this.b = b; this.c = c; this.d = d; this.e = e; this.f = f; }
	public static ImageAffine Translate(float x, float y) => .(1, 0, 0, 1, x, y);
	/// `linear` (a, b, c, d) applied about the point (cx, cy).
	public static ImageAffine About(float cx, float cy, float a, float b, float c, float d) =>
		.(a, b, c, d, cx - a * cx - c * cy, cy - b * cx - d * cy);
	public void Apply(float x, float y, out float ox, out float oy) { ox = a * x + c * y + e; oy = b * x + d * y + f; }
	public bool Inverse(out ImageAffine inverse)
	{
		inverse = default;
		let det = a * d - b * c;
		if (Math.Abs(det) < 1e-8f) return false;
		let ia = d / det, ib = -b / det, ic = -c / det, id = a / det;
		inverse = .(ia, ib, ic, id, -(ia * e + ic * f), -(ib * e + id * f));
		return true;
	}
}

/// Colour swatches plus foreground/background, saved as a small text file (`TPAL 1`, then one `RRGGBBAA` per line).
class ImagePalette
{
	public List<uint8[4]> colors = new .() ~ delete _;
	public uint8[4] foreground = .(0, 0, 0, 255);
	public uint8[4] background = .(255, 255, 255, 255);

	public void Add(uint8[4] color) { if (colors.IndexOf(color) < 0) colors.Add(color); }
	public bool Remove(uint8[4] color) => colors.Remove(color);
	public void SwapForegroundBackground() { Swap!(foreground, background); }

	public void Serialize(String text)
	{
		text.Append("TPAL 1\n");
		text.AppendF("fg {:X2}{:X2}{:X2}{:X2}\n", foreground[0], foreground[1], foreground[2], foreground[3]);
		text.AppendF("bg {:X2}{:X2}{:X2}{:X2}\n", background[0], background[1], background[2], background[3]);
		for (let c in colors) text.AppendF("{:X2}{:X2}{:X2}{:X2}\n", c[0], c[1], c[2], c[3]);
	}

	static bool ParseColor(StringView hex, out uint8[4] color)
	{
		color = default;
		if (hex.Length != 8) return false;
		for (int i < 4)
		{
			if (!(uint8.Parse(hex.Substring(i * 2, 2), .HexNumber) case .Ok(let v))) return false;
			color[i] = v;
		}
		return true;
	}

	/// Leaves the palette unchanged and returns false on a malformed file.
	public bool Parse(StringView text, String error)
	{
		var lines = text.Split('\n');
		var header = lines.GetNext() case .Ok(let first) ? first : StringView();
		header.Trim();
		if (header != "TPAL 1") { error.Append("Not a TPAL 1 palette."); return false; }
		uint8[4] fg = foreground, bg = background;
		let parsed = scope List<uint8[4]>();
		for (var line in lines)
		{
			line.Trim();
			if (line.IsEmpty) continue;
			uint8[4] color;
			if (line.StartsWith("fg ") && ParseColor(line.Substring(3), out color)) { fg = color; continue; }
			if (line.StartsWith("bg ") && ParseColor(line.Substring(3), out color)) { bg = color; continue; }
			if (!ParseColor(line, out color)) { error.AppendF("Bad palette line '{}'.", line); return false; }
			parsed.Add(color);
		}
		foreground = fg; background = bg;
		colors.Clear(); colors.AddRange(parsed);
		return true;
	}

	public bool Save(StringView path, String error)
	{
		let text = scope String();
		Serialize(text);
		if (!AtomicFile.Write(path, text, "image palette")) { error.AppendF("Could not save palette {}.", path); return false; }
		return true;
	}

	public bool Load(StringView path, String error)
	{
		let text = scope String();
		if (File.ReadAllText(path, text) case .Err) { error.AppendF("Could not read palette {}.", path); return false; }
		return Parse(text, error);
	}
}

extension ImageDocument
{
	public ImageRect CanvasRect => .(0, 0, width, height);

	public static ImageRect Union(ImageRect a, ImageRect b)
	{
		if (a.IsEmpty) return b;
		if (b.IsEmpty) return a;
		let left = Math.Min(a.x, b.x), top = Math.Min(a.y, b.y);
		return .(left, top, Math.Max(a.x + a.width, b.x + b.width) - left, Math.Max(a.y + a.height, b.y + b.height) - top);
	}

	/// Pixel bounds of a float rectangle (any pixel whose square it touches).
	static ImageRect Cover(float x0, float y0, float x1, float y1)
	{
		let left = (int32)Math.Floor(Math.Min(x0, x1)), top = (int32)Math.Floor(Math.Min(y0, y1));
		let right = (int32)Math.Ceiling(Math.Max(x0, x1)), bottom = (int32)Math.Ceiling(Math.Max(y0, y1));
		return .(left, top, right - left, bottom - top);
	}

	/// Selection coverage of a canvas pixel in 0..1 (1 everywhere when nothing is selected, 0 off the canvas).
	public float SelectionAt(int32 x, int32 y)
	{
		if (x < 0 || y < 0 || x >= width || y >= height) return 0;
		return selection == null ? 1 : selection[y * width + x] / 255.0f;
	}

	/// The bounding rectangle of selected pixels; the canvas when nothing is selected, empty for an empty selection.
	public ImageRect SelectionBounds()
	{
		if (selection == null) return CanvasRect;
		int32 left = width, top = height, right = -1, bottom = -1;
		for (int32 y < height)
			for (int32 x < width)
				if (selection[y * width + x] != 0)
				{
					left = Math.Min(left, x); right = Math.Max(right, x);
					top = Math.Min(top, y); bottom = Math.Max(bottom, y);
				}
		return right < 0 ? default : .(left, top, right - left + 1, bottom - top + 1);
	}

	// ---- selection ----

	/// Swaps `mask` (canvas sized, or null for none) in as the selection, recording one step unless nothing changes.
	/// Takes ownership of `mask`.
	void ReplaceSelection(List<uint8> mask)
	{
		let same = (mask == null && selection == null) || (mask != null && selection != null && SameBytes(mask, selection));
		if (same) { delete mask; return; }
		let edit = new ImageSelectionEdit(selection);
		selection = mask;
		History.Push(this, edit);
	}

	List<uint8> CombineSelection(Span<uint8> shape, ImageSelectionMode mode)
	{
		let mask = new List<uint8>(width * height);
		mask.Count = width * height;
		for (int i < mask.Count)
		{
			uint8 current = selection == null ? 0 : selection[i];
			switch (mode)
			{
			case .Replace: mask[i] = shape[i];
			case .Add: mask[i] = Math.Max(current, shape[i]);
			case .Subtract: mask[i] = Math.Min(current, (uint8)(255 - shape[i]));
			case .Intersect: mask[i] = Math.Min(current, shape[i]);
			}
		}
		return mask;
	}

	/// Rectangle or ellipse selection (antialiased with 4x4 samples) combined with the current one by `mode`.
	/// With no current selection, Add/Subtract/Intersect start from an empty one.
	public void SelectShape(ImageShape shape, ImageRect rect, ImageSelectionMode mode = .Replace)
	{
		let cover = scope List<uint8>();
		cover.Count = width * height;
		Internal.MemSet(cover.Ptr, 0, cover.Count);
		let coverage = scope List<float>();
		let area = rect.Intersect(CanvasRect);
		ShapeCoverage(shape, rect.x, rect.y, rect.x + rect.width, rect.y + rect.height, true, 0, area, coverage);
		for (int32 y < area.height)
			for (int32 x < area.width)
				cover[(area.y + y) * width + area.x + x] = (uint8)(coverage[y * area.width + x] * 255 + 0.5f);
		ReplaceSelection(CombineSelection(cover, mode));
	}

	public void SelectRect(ImageRect rect, ImageSelectionMode mode = .Replace) => SelectShape(.Rectangle, rect, mode);

	/// Any canvas-sized coverage mask (for example from a colour range or a layer's alpha).
	public bool SelectMask(Span<uint8> mask, ImageSelectionMode mode = .Replace)
	{
		if (mask.Length != width * height) return false;
		ReplaceSelection(CombineSelection(mask, mode));
		return true;
	}

	/// Selects by a layer's alpha (layer pixels off the canvas are ignored).
	public void SelectLayerAlpha(ImageLayer layer, ImageSelectionMode mode = .Replace)
	{
		if (layer == null || layer.kind != .Raster) return;
		let mask = scope List<uint8>();
		mask.Count = width * height;
		Internal.MemSet(mask.Ptr, 0, mask.Count);
		let area = layer.Bounds.Intersect(CanvasRect);
		for (int32 y = area.y; y < area.y + area.height; y++)
			for (int32 x = area.x; x < area.x + area.width; x++)
				mask[y * width + x] = layer.pixels[((y - layer.y) * layer.width + x - layer.x) * 4 + 3];
		ReplaceSelection(CombineSelection(mask, mode));
	}

	public void Deselect() => ReplaceSelection(null);

	public void InvertSelection()
	{
		let mask = new List<uint8>(width * height);
		mask.Count = width * height;
		for (int i < mask.Count) mask[i] = selection == null ? 0 : (uint8)(255 - selection[i]);
		ReplaceSelection(mask);
	}

	// ---- coverage ----

	/// Fills `outCoverage` (area.width * area.height, 0..1) for a rectangle or ellipse given by its float bounds,
	/// filled or as an outline `lineWidth` wide inside the bounds, using 4x4 samples per pixel.
	static void ShapeCoverage(ImageShape shape, float x0, float y0, float x1, float y1, bool filled, float lineWidth, ImageRect area,
		List<float> outCoverage)
	{
		outCoverage.Count = Math.Max(0, area.width * area.height);
		let left = Math.Min(x0, x1), right = Math.Max(x0, x1), top = Math.Min(y0, y1), bottom = Math.Max(y0, y1);
		let cx = (left + right) * 0.5f, cy = (top + bottom) * 0.5f, rx = (right - left) * 0.5f, ry = (bottom - top) * 0.5f;
		let irx = rx - lineWidth, iry = ry - lineWidth;
		for (int32 py < area.height)
			for (int32 px < area.width)
			{
				int32 hits = 0;
				for (int32 sy < 4) for (int32 sx < 4)
				{
					let x = area.x + px + (sx + 0.5f) / 4, y = area.y + py + (sy + 0.5f) / 4;
					bool inside, inner;
					if (shape == .Rectangle)
					{
						inside = x >= left && x < right && y >= top && y < bottom;
						inner = x >= left + lineWidth && x < right - lineWidth && y >= top + lineWidth && y < bottom - lineWidth;
					}
					else
					{
						let dx = rx > 0 ? (x - cx) / rx : 2, dy = ry > 0 ? (y - cy) / ry : 2;
						inside = dx * dx + dy * dy <= 1;
						let ix = irx > 0 ? (x - cx) / irx : 2, iy = iry > 0 ? (y - cy) / iry : 2;
						inner = irx > 0 && iry > 0 && ix * ix + iy * iy <= 1;
					}
					if (inside && (filled || !inner)) hits++;
				}
				outCoverage[py * area.width + px] = hits / 16.0f;
			}
	}

	static float SegmentDistance(float px, float py, ImagePoint a, ImagePoint b)
	{
		let vx = b.x - a.x, vy = b.y - a.y;
		let len2 = vx * vx + vy * vy;
		var t = len2 > 0 ? ((px - a.x) * vx + (py - a.y) * vy) / len2 : 0;
		t = Math.Clamp(t, 0, 1);
		let dx = px - (a.x + t * vx), dy = py - (a.y + t * vy);
		return Math.Sqrt(dx * dx + dy * dy);
	}

	/// Applies `coverage` (rect.width * rect.height, 0..1, already including tool opacity) to a raster layer, scaled by
	/// the selection, as one pixel edit. `Over` grows the layer to cover the painted canvas area first.
	void ApplyCoverage(ImageLayer layer, ImageRect rect, Span<float> coverage, uint8[4] color, ImagePaintOp op)
	{
		if (layer == null || layer.kind != .Raster) return;
		History.BeginGroup();
		defer History.EndGroup(this);
		let area = rect.Intersect(CanvasRect);
		if (area.IsEmpty) return;
		if (op == .Over) GrowLayer(layer, area);
		let local = BeginPixelEdit(layer, area);
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let cx = lx + layer.x, cy = ly + layer.y;
				let c = coverage[(cy - rect.y) * rect.width + (cx - rect.x)] * SelectionAt(cx, cy);
				if (c <= 0) continue;
				PaintPixel(layer.pixels.Ptr + (ly * layer.width + lx) * 4, color, c, op);
			}
		EndPixelEdit();
	}

	/// Paints `color` at coverage `c` (0..1) onto one straight-alpha pixel.
	public static void PaintPixel(uint8* p, uint8[4] color, float c, ImagePaintOp op)
	{
		let da = p[3] / 255.0f, s = c * (color[3] / 255.0f);
		switch (op)
		{
		case .Erase:
			p[3] = (uint8)(da * (1 - c) * 255 + 0.5f);
		case .PreserveAlpha:
			for (int k < 3) p[k] = (uint8)(p[k] + ((float)color[k] - p[k]) * s + 0.5f);
		case .Over:
			if (s <= 0) return;
			let oa = s + da * (1 - s);
			for (int k < 3) p[k] = (uint8)Math.Clamp((int32)((color[k] * s + p[k] * da * (1 - s)) / oa + 0.5f), 0, 255);
			p[3] = (uint8)Math.Clamp((int32)(oa * 255 + 0.5f), 0, 255);
		}
	}

	/// Grows a raster layer (transparent padding) so it covers `canvasArea`; recorded as a size swap with no pixel
	/// copy in history. Refused silently above `MaxSide`, in which case painting clips to the existing layer.
	public void GrowLayer(ImageLayer layer, ImageRect canvasArea)
	{
		if (layer == null || layer.kind != .Raster || canvasArea.IsEmpty) return;
		let target = Union(layer.Bounds, canvasArea);
		if (target.x == layer.x && target.y == layer.y && target.width == layer.width && target.height == layer.height) return;
		if (target.width > MaxSide || target.height > MaxSide) return;
		let grown = new List<uint8>(target.width * target.height * 4);
		grown.Count = target.width * target.height * 4;
		Internal.MemSet(grown.Ptr, 0, grown.Count);
		for (int32 row < layer.height)
			Internal.MemCpy(grown.Ptr + ((row + layer.y - target.y) * target.width + (layer.x - target.x)) * 4,
				layer.pixels.Ptr + row * layer.width * 4, layer.width * 4);
		let edit = new ImageLayerGeometryEdit(layer.id, layer.x, layer.y, layer.width, layer.height, layer.pixels);
		layer.pixels = grown;
		layer.x = target.x; layer.y = target.y; layer.width = target.width; layer.height = target.height;
		History.Push(this, edit);
	}

	// ---- paint tools ----

	/// One brush stroke through `points` (canvas coordinates). Dabs are spaced by `brush.spacing * radius`; coverage
	/// is the maximum over dabs, so a stroke never exceeds `brush.opacity`.
	public void BrushStroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush, uint8[4] color) =>
		Stroke(layer, points, brush, color, brush.preserveAlpha ? .PreserveAlpha : .Over);

	public void EraseStroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush) =>
		Stroke(layer, points, brush, .(0, 0, 0, 255), .Erase);

	void Stroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush, uint8[4] color, ImagePaintOp op)
	{
		let coverage = scope List<float>();
		if (StrokeCoverage(points, brush, let rect, coverage))
			ApplyCoverage(layer, rect, coverage, color, op);
	}

	/// The canvas rectangle a stroke covers and its coverage (maximum over dabs, including `brush.opacity`); false when
	/// the stroke paints nothing. Shared by the colour tools and the normal-map brushes.
	public bool StrokeCoverage(Span<ImagePoint> points, ImageBrush brush, out ImageRect rect, List<float> coverage)
	{
		rect = default;
		if (points.Length == 0 || brush.radius <= 0 || brush.opacity <= 0) return false;
		float minX = points[0].x, minY = points[0].y, maxX = minX, maxY = minY;
		for (let p in points) { minX = Math.Min(minX, p.x); minY = Math.Min(minY, p.y); maxX = Math.Max(maxX, p.x); maxY = Math.Max(maxY, p.y); }
		let pad = brush.radius + 1;
		rect = Cover(minX - pad, minY - pad, maxX + pad, maxY + pad).Intersect(CanvasRect);
		if (rect.IsEmpty) return false;
		coverage.Count = rect.width * rect.height;
		Internal.MemSet(coverage.Ptr, 0, coverage.Count * sizeof(float));
		let dabs = scope List<ImagePoint>();
		dabs.Add(points[0]);
		let step = Math.Max(0.5f, brush.radius * brush.spacing);
		for (int i = 1; i < points.Length; i++)
		{
			let a = points[i - 1], b = points[i];
			let length = Math.Sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
			let count = Math.Max(1, (int)Math.Ceiling(length / step));
			for (int k = 1; k <= count; k++)
				dabs.Add(.(a.x + (b.x - a.x) * k / count, a.y + (b.y - a.y) * k / count));
		}
		let inner = brush.radius * Math.Clamp(brush.hardness, 0, 1);
		let edge = brush.radius - inner + 1;
		for (let dab in dabs)
		{
			let dabRect = Cover(dab.x - pad, dab.y - pad, dab.x + pad, dab.y + pad).Intersect(rect);
			for (int32 y = dabRect.y; y < dabRect.y + dabRect.height; y++)
				for (int32 x = dabRect.x; x < dabRect.x + dabRect.width; x++)
				{
					let dx = x + 0.5f - dab.x, dy = y + 0.5f - dab.y;
					let d = Math.Sqrt(dx * dx + dy * dy);
					let c = Math.Clamp((brush.radius + 0.5f - d) / edge, 0, 1) * brush.opacity;
					let at = (y - rect.y) * rect.width + (x - rect.x);
					if (c > coverage[at]) coverage[at] = c;
				}
		}
		return true;
	}

	/// A straight antialiased line `lineWidth` wide with round caps.
	public void DrawLine(ImageLayer layer, ImagePoint from, ImagePoint to, float lineWidth, uint8[4] color)
	{
		let half = lineWidth * 0.5f;
		if (half <= 0) return;
		let rect = Cover(Math.Min(from.x, to.x) - half - 1, Math.Min(from.y, to.y) - half - 1, Math.Max(from.x, to.x) + half + 1,
			Math.Max(from.y, to.y) + half + 1).Intersect(CanvasRect);
		if (rect.IsEmpty) return;
		let coverage = scope List<float>();
		coverage.Count = rect.width * rect.height;
		for (int32 y < rect.height)
			for (int32 x < rect.width)
				coverage[y * rect.width + x] = Math.Clamp(half + 0.5f - SegmentDistance(rect.x + x + 0.5f, rect.y + y + 0.5f, from, to), 0, 1);
		ApplyCoverage(layer, rect, coverage, color, .Over);
	}

	/// A rectangle or ellipse inside `bounds`, filled or as an outline `lineWidth` wide.
	public void DrawShape(ImageLayer layer, ImageShape shape, ImageRect bounds, bool filled, float lineWidth, uint8[4] color)
	{
		let rect = bounds.Intersect(CanvasRect);
		if (rect.IsEmpty) return;
		let coverage = scope List<float>();
		ShapeCoverage(shape, bounds.x, bounds.y, bounds.x + bounds.width, bounds.y + bounds.height, filled, lineWidth, rect, coverage);
		ApplyCoverage(layer, rect, coverage, color, .Over);
	}

	/// Fills the selection (or the whole canvas) with `color`, source-over.
	public void FillSelection(ImageLayer layer, uint8[4] color)
	{
		let rect = SelectionBounds();
		if (rect.IsEmpty) return;
		let coverage = scope List<float>();
		coverage.Count = rect.width * rect.height;
		for (int i < coverage.Count) coverage[i] = 1;
		ApplyCoverage(layer, rect, coverage, color, .Over);
	}

	/// Marks (1, in `mask`, `area`-sized) the pixels of `area` that match the one at (x, y) as `FloodFill` describes and
	/// returns their bounds. `pixels` is RGBA8 covering `bounds`, which holds `area`, which holds (x, y).
	static ImageRect FloodMask(uint8* pixels, ImageRect bounds, ImageRect area, int32 x, int32 y, int32 tolerance, bool contiguous, List<uint8> mask)
	{
		uint8* PixelAt(int32 cx, int32 cy) => pixels + ((cy - bounds.y) * bounds.width + cx - bounds.x) * 4;
		uint8[4] seed = default;
		Internal.MemCpy(&seed[0], PixelAt(x, y), 4);
		bool Matches(int32 cx, int32 cy)
		{
			let p = PixelAt(cx, cy);
			if (p[3] == 0 && seed[3] == 0) return true;
			for (int k < 4) if (Math.Abs((int32)p[k] - seed[k]) > tolerance) return false;
			return true;
		}
		mask.Count = area.width * area.height;
		Internal.MemSet(mask.Ptr, 0, mask.Count);
		int32 left = x, top = y, right = x, bottom = y;
		void Mark(int32 cx, int32 cy)
		{
			mask[(cy - area.y) * area.width + cx - area.x] = 1;
			left = Math.Min(left, cx); right = Math.Max(right, cx); top = Math.Min(top, cy); bottom = Math.Max(bottom, cy);
		}
		if (contiguous)
		{
			let stack = scope List<(int32 x, int32 y)>();
			void Visit(int32 nx, int32 ny)
			{
				if (!area.Contains(nx, ny) || mask[(ny - area.y) * area.width + nx - area.x] != 0 || !Matches(nx, ny)) return;
				Mark(nx, ny);
				stack.Add((nx, ny));
			}
			stack.Add((x, y));
			Mark(x, y);
			while (stack.Count > 0)
			{
				let next = stack.PopBack();
				Visit(next.x - 1, next.y); Visit(next.x + 1, next.y); Visit(next.x, next.y - 1); Visit(next.x, next.y + 1);
			}
		}
		else
		{
			for (int32 cy = area.y; cy < area.y + area.height; cy++)
				for (int32 cx = area.x; cx < area.x + area.width; cx++)
					if (Matches(cx, cy)) Mark(cx, cy);
		}
		return .(left, top, right - left + 1, bottom - top + 1);
	}

	/// Bucket fill from the canvas pixel (x, y) on `layer`: pixels whose RGBA differs from the seed by at most
	/// `tolerance` in every channel (all fully transparent pixels count as equal), 4-connected when `contiguous`.
	public void FloodFill(ImageLayer layer, int32 x, int32 y, uint8[4] color, int32 tolerance = 0, bool contiguous = true)
	{
		if (layer == null || layer.kind != .Raster || x < 0 || y < 0 || x >= width || y >= height) return;
		History.BeginGroup();
		defer History.EndGroup(this);
		GrowLayer(layer, CanvasRect);
		let area = layer.Bounds.Intersect(CanvasRect);
		if (!area.Contains(x, y)) return;
		let mask = scope List<uint8>();
		let rect = FloodMask(layer.pixels.Ptr, layer.Bounds, area, x, y, tolerance, contiguous, mask);
		let coverage = scope List<float>();
		coverage.Count = rect.width * rect.height;
		for (int32 cy < rect.height)
			for (int32 cx < rect.width)
				coverage[cy * rect.width + cx] = mask[(rect.y + cy - area.y) * area.width + rect.x + cx - area.x];
		// The filled region takes the fill colour itself (not source-over), so refilling a region replaces it.
		let local = BeginPixelEdit(layer, rect);
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let cx = lx + layer.x, cy = ly + layer.y;
				let c = coverage[(cy - rect.y) * rect.width + cx - rect.x] * SelectionAt(cx, cy);
				if (c <= 0) continue;
				let p = layer.pixels.Ptr + (ly * layer.width + lx) * 4;
				for (int k < 4) p[k] = (uint8)(p[k] + ((float)color[k] - p[k]) * c + 0.5f);
			}
		EndPixelEdit();
	}

	/// Sets or multiplies alpha inside the selection (straight colour is kept, so alpha edits are reversible by value).
	public void AdjustAlpha(ImageLayer layer, ImageAlphaMode mode, float value)
	{
		if (layer == null || layer.kind != .Raster) return;
		let rect = SelectionBounds().Intersect(layer.Bounds);
		let local = BeginPixelEdit(layer, rect);
		let target = Math.Clamp(value, 0, 1) * 255;
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let m = SelectionAt(lx + layer.x, ly + layer.y);
				if (m <= 0) continue;
				let p = layer.pixels.Ptr + (ly * layer.width + lx) * 4;
				let a = (float)p[3];
				let next = mode == .Set ? a + (target - a) * m : a * (1 + (Math.Clamp(value, 0, 1) - 1) * m);
				p[3] = (uint8)Math.Clamp((int32)(next + 0.5f), 0, 255);
			}
		EndPixelEdit();
	}

	/// Colour picker: a layer's own straight RGBA (null layer = the composite), false off the canvas or layer.
	public bool PickColor(int32 x, int32 y, ImageLayer layer, out uint8[4] color)
	{
		color = default;
		if (x < 0 || y < 0 || x >= width || y >= height) return false;
		if (layer == null) { color = CompositePixel(x, y); return true; }
		if (layer.kind != .Raster || !layer.Bounds.Contains(x, y)) return false;
		Internal.MemCpy(&color[0], layer.pixels.Ptr + ((y - layer.y) * layer.width + x - layer.x) * 4, 4);
		return true;
	}

	// ---- move / transform ----

	/// Lifts the selected pixels of `layer` (all of it when nothing is selected), maps them through `transform` with
	/// nearest sampling (`smooth`: bilinear) and puts them back source-over; the selection moves with them. One undo step.
	public bool TransformSelection(ImageLayer layer, ImageAffine transform, bool smooth = false)
	{
		if (layer == null || layer.kind != .Raster) return false;
		ImageAffine inverse;
		if (!transform.Inverse(out inverse)) return false;
		let source = (selection == null ? layer.Bounds : SelectionBounds()).Intersect(layer.Bounds);
		if (source.IsEmpty) return false;
		float x0, y0, x1, y1, x2, y2, x3, y3;
		transform.Apply(source.x, source.y, out x0, out y0);
		transform.Apply(source.x + source.width, source.y, out x1, out y1);
		transform.Apply(source.x, source.y + source.height, out x2, out y2);
		transform.Apply(source.x + source.width, source.y + source.height, out x3, out y3);
		let pad = smooth ? 1 : 0;
		let target = Cover(Math.Min(Math.Min(x0, x1), Math.Min(x2, x3)) - pad, Math.Min(Math.Min(y0, y1), Math.Min(y2, y3)) - pad,
			Math.Max(Math.Max(x0, x1), Math.Max(x2, x3)) + pad, Math.Max(Math.Max(y0, y1), Math.Max(y2, y3)) + pad);

		History.BeginGroup();
		defer History.EndGroup(this);
		GrowLayer(layer, target.Intersect(CanvasRect));
		// Lift: weighted copy of the source, then clear what was lifted.
		let lifted = scope List<uint8>();
		layer.ReadRegion(.(source.x - layer.x, source.y - layer.y, source.width, source.height), lifted);
		BeginPixelEdit(layer, Union(source, target.Intersect(layer.Bounds)));
		for (int32 y < source.height)
			for (int32 x < source.width)
			{
				let m = selection == null ? 1 : SelectionAt(source.x + x, source.y + y);
				let l = lifted.Ptr + (y * source.width + x) * 4;
				let p = layer.pixels.Ptr + ((source.y + y - layer.y) * layer.width + source.x + x - layer.x) * 4;
				l[3] = (uint8)(l[3] * m + 0.5f);
				if (m >= 1) Internal.MemSet(p, 0, 4);
				else p[3] = (uint8)(p[3] * (1 - m) + 0.5f);
			}
		let place = target.Intersect(layer.Bounds);
		for (int32 y = place.y; y < place.y + place.height; y++)
			for (int32 x = place.x; x < place.x + place.width; x++)
			{
				float sx, sy;
				inverse.Apply(x + 0.5f, y + 0.5f, out sx, out sy);
				let p = layer.pixels.Ptr + ((y - layer.y) * layer.width + x - layer.x) * 4;
				if (smooth)
				{
					// shortcut: bilinear only, so shrinking below half size aliases; area-average if that ever shows
					let fx = sx - 0.5f - source.x, fy = sy - 0.5f - source.y;
					let bx = (int32)Math.Floor(fx), by = (int32)Math.Floor(fy);
					float[4] sum = default;
					for (int32 k < 4)
					{
						let tx = bx + (k & 1), ty = by + (k >> 1);
						if (tx < 0 || ty < 0 || tx >= source.width || ty >= source.height) continue;
						let t = lifted.Ptr + (ty * source.width + tx) * 4;
						let weight = ((k & 1) != 0 ? fx - bx : 1 - (fx - bx)) * ((k >> 1) != 0 ? fy - by : 1 - (fy - by)) * t[3] / 255.0f;
						for (int channel < 3) sum[channel] += t[channel] * weight;
						sum[3] += weight;
					}
					if (sum[3] <= 0.001f) continue;
					uint8[4] color = .((uint8)(sum[0] / sum[3] + 0.5f), (uint8)(sum[1] / sum[3] + 0.5f), (uint8)(sum[2] / sum[3] + 0.5f), 255);
					PaintPixel(p, color, Math.Min(sum[3], 1), .Over);
					continue;
				}
				let ix = (int32)Math.Floor(sx) - source.x, iy = (int32)Math.Floor(sy) - source.y;
				if (ix < 0 || iy < 0 || ix >= source.width || iy >= source.height) continue;
				let s = lifted.Ptr + (iy * source.width + ix) * 4;
				if (s[3] == 0) continue;
				let sa = s[3] / 255.0f, da = p[3] / 255.0f;
				let oa = sa + da * (1 - sa);
				for (int k < 3) p[k] = (uint8)Math.Clamp((int32)((s[k] * sa + p[k] * da * (1 - sa)) / oa + 0.5f), 0, 255);
				p[3] = (uint8)Math.Clamp((int32)(oa * 255 + 0.5f), 0, 255);
			}
		EndPixelEdit();
		if (selection != null)
		{
			let moved = new List<uint8>(width * height);
			moved.Count = width * height;
			for (int32 y < height)
				for (int32 x < width)
				{
					float sx, sy;
					inverse.Apply(x + 0.5f, y + 0.5f, out sx, out sy);
					let ix = (int32)Math.Floor(sx), iy = (int32)Math.Floor(sy);
					moved[y * width + x] = ix >= 0 && iy >= 0 && ix < width && iy < height ? selection[iy * width + ix] : 0;
				}
			ReplaceSelection(moved);
		}
		return true;
	}

	/// With nothing selected (or on a vector layer) this is the non-destructive layer offset; otherwise the selected pixels move.
	public bool MoveSelection(ImageLayer layer, int32 dx, int32 dy)
	{
		if (layer == null || (dx == 0 && dy == 0)) return false;
		if (selection != null && layer.kind == .Raster) return TransformSelection(layer, .Translate(dx, dy));
		var props = layer.Properties;
		props.x += dx; props.y += dy;
		return SetLayerProperties(layer.id, props);
	}

	ImageRect TransformPivotRect(ImageLayer layer) => selection == null ? layer.Bounds : SelectionBounds();

	public bool FlipSelection(ImageLayer layer, bool horizontal)
	{
		if (layer == null) return false;
		let r = TransformPivotRect(layer);
		let cx = r.x + r.width * 0.5f, cy = r.y + r.height * 0.5f;
		return TransformSelection(layer, horizontal ? .About(cx, cy, -1, 0, 0, 1) : .About(cx, cy, 1, 0, 0, -1));
	}

	/// Rotates by 90 degrees about the selection (or layer) centre; clockwise on screen (y down).
	public bool RotateSelection90(ImageLayer layer, bool clockwise)
	{
		if (layer == null) return false;
		let r = TransformPivotRect(layer);
		let cx = r.x + r.width * 0.5f, cy = r.y + r.height * 0.5f;
		return TransformSelection(layer, clockwise ? .About(cx, cy, 0, 1, -1, 0) : .About(cx, cy, 0, -1, 1, 0));
	}

	/// Scales about the selection's (or layer's) top-left corner.
	public bool ScaleSelection(ImageLayer layer, float sx, float sy)
	{
		if (layer == null) return false;
		let r = TransformPivotRect(layer);
		return TransformSelection(layer, .About(r.x, r.y, sx, 0, 0, sy));
	}

	// ---- canvas ----

	/// Changes the canvas size; existing content moves by (offsetX, offsetY). Layers, guides and pixels are not cut,
	/// so a crop or shrink is non-destructive and undo restores everything. The selection is cleared. One undo step.
	public bool ResizeCanvas(int32 newWidth, int32 newHeight, int32 offsetX = 0, int32 offsetY = 0)
	{
		if (newWidth <= 0 || newHeight <= 0 || newWidth > MaxSide || newHeight > MaxSide) return false;
		if (newWidth == width && newHeight == height && offsetX == 0 && offsetY == 0) return true;
		History.BeginGroup();
		defer History.EndGroup(this);
		ReplaceSelection(null);
		let edit = new ImageCanvasEdit(width, height, newWidth, newHeight, offsetX, offsetY);
		edit.Redo(this);
		History.Push(this, edit);
		return true;
	}

	public bool Crop(ImageRect rect)
	{
		if (rect.IsEmpty) return false;
		return ResizeCanvas(rect.width, rect.height, -rect.x, -rect.y);
	}

	public bool CropToSelection()
	{
		let rect = SelectionBounds().Intersect(CanvasRect);
		return !rect.IsEmpty && Crop(rect);
	}
}

extension ImageRect
{
	public bool Contains(int32 px, int32 py) => px >= x && py >= y && px < x + width && py < y + height;
}

// ---- D6b undo steps ----

/// Several edits recorded as one undo step (see `ImageHistory.BeginGroup`).
class ImageCompoundEdit : ImageEdit
{
	public List<ImageEdit> edits = new .() ~ DeleteContainerAndItems!(_);
	int mBytes;
	public void Seal() { mBytes = 0; for (let edit in edits) mBytes += edit.Bytes; }
	public override void Undo(ImageDocument document) { for (int i = edits.Count - 1; i >= 0; i--) edits[i].Undo(document); }
	public override void Redo(ImageDocument document) { for (let edit in edits) edit.Redo(document); }
	public override int Bytes => mBytes;
}

/// Swaps the document's selection mask with the one held here; undo and redo are the same swap.
class ImageSelectionEdit : ImageEdit
{
	List<uint8> mHeld ~ delete _;
	int mBytes;
	public this(List<uint8> held) { mHeld = held; mBytes = (held?.Count ?? 0) + 32; }
	void Swap(ImageDocument document) { let current = document.selection; document.selection = mHeld; mHeld = current; }
	public override void Undo(ImageDocument document) => Swap(document);
	public override void Redo(ImageDocument document) => Swap(document);
	public override int Bytes => mBytes;
}

/// Swaps a raster layer's offset, size and pixel buffer (layer growth); no pixel copy.
class ImageLayerGeometryEdit : ImageEdit
{
	uint32 mLayerId;
	int32 mX, mY, mWidth, mHeight;
	List<uint8> mPixels ~ delete _;
	int mBytes;
	public this(uint32 layerId, int32 x, int32 y, int32 width, int32 height, List<uint8> pixels)
	{
		mLayerId = layerId; mX = x; mY = y; mWidth = width; mHeight = height; mPixels = pixels; mBytes = pixels.Count + 32;
	}
	void Swap(ImageDocument document)
	{
		let layer = document.Find(mLayerId);
		Swap!(layer.x, mX); Swap!(layer.y, mY); Swap!(layer.width, mWidth); Swap!(layer.height, mHeight);
		let current = layer.pixels; layer.pixels = mPixels; mPixels = current;
	}
	public override void Undo(ImageDocument document) => Swap(document);
	public override void Redo(ImageDocument document) => Swap(document);
	public override int Bytes => mBytes;
}

/// Canvas size change with every layer offset and guide moved by (dx, dy).
class ImageCanvasEdit : ImageEdit
{
	int32 mBeforeW, mBeforeH, mAfterW, mAfterH, mDx, mDy;
	public this(int32 beforeW, int32 beforeH, int32 afterW, int32 afterH, int32 dx, int32 dy)
	{
		mBeforeW = beforeW; mBeforeH = beforeH; mAfterW = afterW; mAfterH = afterH; mDx = dx; mDy = dy;
	}
	void Apply(ImageDocument document, int32 w, int32 h, int32 dx, int32 dy)
	{
		document.width = w; document.height = h;
		for (let layer in document.layers) { layer.x += dx; layer.y += dy; }
		for (int i < document.guides.Count)
		{
			var guide = document.guides[i];
			guide.position += guide.vertical ? dx : dy;
			document.guides[i] = guide;
		}
	}
	public override void Undo(ImageDocument document) => Apply(document, mBeforeW, mBeforeH, -mDx, -mDy);
	public override void Redo(ImageDocument document) => Apply(document, mAfterW, mAfterH, mDx, mDy);
	public override int Bytes => 32;
}
