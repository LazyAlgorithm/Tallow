using System;
using System.Collections;

namespace Tallow;

/// The Photoshop- and Illustrator-style half of the image editor: lasso and wand selections, gradient, colour
/// adjustments, clipboard, merging, crop, free transform and strokes that show while they are painted. The document
/// commands are one undo step each. Checked by `ImageEditingTest.bf` in `--image2d-test`.
enum ImageAdjustment : uint8 { BrightnessContrast, HueSaturation, Levels, Invert, Desaturate, GaussianBlur }

struct ImageAdjustSettings
{
	public ImageAdjustment kind;
	/// -1..1
	public float brightness, contrast;
	/// Degrees, then -1..1
	public float hue, saturation, lightness;
	/// Input levels 0..1 and the midtone gamma
	public float black = 0, white = 1, gamma = 1;
	/// Canvas pixels
	public float blur = 4;
	public this(ImageAdjustment kind) { this = default; this.kind = kind; white = 1; gamma = 1; blur = 4; }

	static float Hue(float p, float q, float t)
	{
		let h = t < 0 ? t + 1 : (t > 1 ? t - 1 : t);
		if (h < 1.0f / 6) return p + (q - p) * 6 * h;
		if (h < 0.5f) return q;
		if (h < 2.0f / 3) return p + (q - p) * (2.0f / 3 - h) * 6;
		return p;
	}

	/// One straight RGB colour in 0..1 (every kind but the blur).
	public void Apply(float* c)
	{
		switch (kind)
		{
		case .BrightnessContrast:
			let slope = contrast >= 0 ? 1 / Math.Max(1 - contrast, 0.004f) : 1 + contrast;
			for (int k < 3) c[k] = (c[k] - 0.5f) * slope + 0.5f + brightness;
		case .Levels:
			for (int k < 3) c[k] = Math.Pow(Math.Clamp((c[k] - black) / Math.Max(white - black, 1.0f / 255), 0, 1), 1 / Math.Max(gamma, 0.01f));
		case .Invert:
			for (int k < 3) c[k] = 1 - c[k];
		case .Desaturate:
			c[0] = c[1] = c[2] = (Math.Max(Math.Max(c[0], c[1]), c[2]) + Math.Min(Math.Min(c[0], c[1]), c[2])) * 0.5f;
		case .HueSaturation:
			let max = Math.Max(Math.Max(c[0], c[1]), c[2]), min = Math.Min(Math.Min(c[0], c[1]), c[2]);
			let range = max - min;
			var h = 0.0f, l = (max + min) * 0.5f;
			var s = range <= 0 ? 0 : range / (1 - Math.Abs(2 * l - 1));
			if (range > 0)
			{
				if (max == c[0]) h = (c[1] - c[2]) / range + (c[1] < c[2] ? 6 : 0);
				else if (max == c[1]) h = (c[2] - c[0]) / range + 2;
				else h = (c[0] - c[1]) / range + 4;
				h /= 6;
			}
			h += hue / 360; h -= Math.Floor(h);
			s = Math.Clamp(s * (1 + saturation), 0, 1);
			l = lightness >= 0 ? l + (1 - l) * lightness : l * (1 + lightness);
			let q = l < 0.5f ? l * (1 + s) : l + s - l * s, p = 2 * l - q;
			c[0] = Hue(p, q, h + 1.0f / 3); c[1] = Hue(p, q, h); c[2] = Hue(p, q, h - 1.0f / 3);
		case .GaussianBlur:
		}
	}
}

extension ImageDocument
{
	// ---- selections ----

	/// A freehand or polygonal selection: the closed outline through `points`, antialiased.
	public void SelectPolygon(Span<ImagePoint> points, ImageSelectionMode mode = .Replace)
	{
		if (points.Length < 3) return;
		let cover = scope List<uint8>(); cover.Count = width * height;
		let row = scope List<float>(); row.Count = width;
		let crossings = scope List<float>();
		for (int32 y < height)
		{
			Internal.MemSet(row.Ptr, 0, width * sizeof(float));
			for (int sub < 4)
			{
				let sy = y + (sub + 0.5f) / 4;
				crossings.Clear();
				for (int i < points.Length)
				{
					let a = points[i], b = points[(i + 1) % points.Length];
					if ((a.y <= sy) != (b.y <= sy)) crossings.Add(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x));
				}
				crossings.Sort();
				for (int i = 0; i + 1 < crossings.Count; i += 2)
				{
					let x0 = Math.Max(crossings[i], 0), x1 = Math.Min(crossings[i + 1], (float)width);
					for (var x = (int32)x0; x < x1; x++) row[x] += (Math.Min(x1, (float)x + 1) - Math.Max(x0, (float)x)) * 0.25f;
				}
			}
			for (int32 x < width) cover[y * width + x] = (uint8)(Math.Min(row[x], 1) * 255 + 0.5f);
		}
		ReplaceSelection(CombineSelection(cover, mode));
	}

	/// The magic wand: selects what `FloodFill` would fill, on `layer` or (null) on the visible picture.
	public bool SelectSimilar(ImageLayer layer, int32 x, int32 y, int32 tolerance, bool contiguous, ImageSelectionMode mode = .Replace)
	{
		if (layer != null && layer.kind != .Raster) return false;
		let bounds = layer == null ? CanvasRect : layer.Bounds;
		let area = bounds.Intersect(CanvasRect);
		if (!area.Contains(x, y)) return false;
		let flat = scope List<uint8>();
		if (layer == null) Composite(flat);
		let mask = scope List<uint8>();
		FloodMask(layer == null ? flat.Ptr : layer.pixels.Ptr, bounds, area, x, y, tolerance, contiguous, mask);
		let cover = scope List<uint8>(); cover.Count = width * height;
		Internal.MemSet(cover.Ptr, 0, cover.Count);
		for (int32 row < area.height)
			for (int32 col < area.width)
				if (mask[row * area.width + col] != 0) cover[(area.y + row) * width + area.x + col] = 255;
		ReplaceSelection(CombineSelection(cover, mode));
		return true;
	}

	// ---- pixels ----

	/// Delete: erases the selected pixels.
	public void ClearSelection(ImageLayer layer)
	{
		let rect = SelectionBounds();
		if (rect.IsEmpty) return;
		let coverage = scope List<float>(); coverage.Count = rect.width * rect.height;
		for (int i < coverage.Count) coverage[i] = 1;
		ApplyCoverage(layer, rect, coverage, .(0, 0, 0, 255), .Erase);
	}

	/// Blends `from` to `to` along the line `start`-`end` (or outward from `start`) over the selection or the canvas.
	public void DrawGradient(ImageLayer layer, ImagePoint start, ImagePoint end, uint8[4] from, uint8[4] to, bool radial)
	{
		let dx = end.x - start.x, dy = end.y - start.y, squared = dx * dx + dy * dy;
		let rect = SelectionBounds();
		if (layer == null || layer.kind != .Raster || squared <= 0 || rect.IsEmpty) return;
		History.BeginGroup();
		defer History.EndGroup(this);
		GrowLayer(layer, rect);
		let local = BeginPixelEdit(layer, rect);
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let cx = lx + layer.x, cy = ly + layer.y;
				let c = SelectionAt(cx, cy);
				if (c <= 0) continue;
				let px = cx + 0.5f - start.x, py = cy + 0.5f - start.y;
				let t = Math.Clamp(radial ? Math.Sqrt((px * px + py * py) / squared) : (px * dx + py * dy) / squared, 0, 1);
				uint8[4] color = default;
				for (int k < 4) color[k] = (uint8)(from[k] + ((float)to[k] - from[k]) * t + 0.5f);
				PaintPixel(layer.pixels.Ptr + (ly * layer.width + lx) * 4, color, c, .Over);
			}
		EndPixelEdit();
	}

	/// A colour adjustment or blur of the selected pixels of a raster layer (all of it when nothing is selected).
	public bool Adjust(ImageLayer layer, ImageAdjustSettings settings)
	{
		if (layer == null || layer.kind != .Raster) return false;
		let area = selection == null ? layer.Bounds : SelectionBounds().Intersect(layer.Bounds);
		if (area.IsEmpty) return false;
		let blurred = scope List<float>();
		let local = BeginPixelEdit(layer, area);
		if (settings.kind == .GaussianBlur) Blur(layer, local, settings.blur, blurred);
		for (int32 y < local.height)
			for (int32 x < local.width)
			{
				let m = selection == null ? 1 : SelectionAt(area.x + x, area.y + y);
				let p = layer.pixels.Ptr + ((local.y + y) * layer.width + local.x + x) * 4;
				if (m <= 0) continue;
				if (settings.kind == .GaussianBlur)
				{
					// blended premultiplied, so transparent pixels lend no colour
					let b = &blurred[(y * local.width + x) * 4];
					let before = p[3] / 255.0f, alpha = before + (b[3] - before) * m;
					for (int k < 3)
						if (alpha > 0) p[k] = (uint8)Math.Clamp((int32)((p[k] * before + (b[k] - p[k] * before) * m) / alpha + 0.5f), 0, 255);
					p[3] = (uint8)Math.Clamp((int32)(alpha * 255 + 0.5f), 0, 255);
					continue;
				}
				if (p[3] == 0) continue;
				float[3] c = .(p[0] / 255.0f, p[1] / 255.0f, p[2] / 255.0f);
				settings.Apply(&c[0]);
				for (int k < 3) p[k] = (uint8)(p[k] + (Math.Clamp(c[k], 0, 1) * 255 - p[k]) * m + 0.5f);
			}
		EndPixelEdit();
		return true;
	}

	/// The Gaussian blur (as three box blurs) of a layer-local rectangle: premultiplied colour 0..255 and alpha 0..1.
	/// Past the layer's edge its border pixels repeat.
	static void Blur(ImageLayer layer, ImageRect rect, float sigma, List<float> output)
	{
		let r = Math.Max(1, (int32)Math.Round((Math.Sqrt(4 * sigma * sigma + 1) - 1) * 0.5f));
		let work = ImageRect(rect.x - r * 3, rect.y - r * 3, rect.width + r * 6, rect.height + r * 6).Intersect(.(0, 0, layer.width, layer.height));
		let data = scope List<float>(); data.Count = work.width * work.height * 4;
		for (int32 y < work.height)
			for (int32 x < work.width)
			{
				let s = layer.pixels.Ptr + ((work.y + y) * layer.width + work.x + x) * 4;
				let d = &data[(y * work.width + x) * 4];
				d[3] = s[3] / 255.0f;
				for (int k < 3) d[k] = s[k] * d[3];
			}
		let line = scope List<float>(); line.Count = Math.Max(work.width, work.height) * 4;
		void Pass(float* first, int count, int stride)
		{
			for (int channel < 4)
			{
				double sum = 0;
				for (int i = -r; i <= r; i++) sum += first[Math.Clamp(i, 0, count - 1) * stride + channel];
				for (int i < count)
				{
					line[i * 4 + channel] = (float)(sum / (r * 2 + 1));
					sum += first[Math.Min(i + r + 1, count - 1) * stride + channel] - first[Math.Max(i - r, 0) * stride + channel];
				}
			}
			for (int i < count) Internal.MemCpy(first + i * stride, &line[i * 4], 4 * sizeof(float));
		}
		for (int pass < 3)
		{
			for (int32 y < work.height) Pass(&data[y * work.width * 4], work.width, 4);
			for (int32 x < work.width) Pass(&data[x * 4], work.height, work.width * 4);
		}
		output.Count = rect.width * rect.height * 4;
		for (int32 y < rect.height)
			Internal.MemCpy(&output[y * rect.width * 4], &data[((rect.y - work.y + y) * work.width + rect.x - work.x) * 4], rect.width * 4 * sizeof(float));
	}

	// ---- layers ----

	/// The selected pixels of a raster layer, or (null) of the visible picture, as a layer outside the document that
	/// the caller owns; null when there are none.
	public ImageLayer CopyPixels(ImageLayer layer)
	{
		if (layer != null && layer.kind != .Raster) return null;
		let bounds = layer == null ? CanvasRect : layer.Bounds;
		let rect = selection == null ? bounds : SelectionBounds().Intersect(bounds);
		if (rect.IsEmpty) return null;
		let copy = new ImageLayer();
		copy.kind = .Raster; copy.x = rect.x; copy.y = rect.y; copy.width = rect.width; copy.height = rect.height;
		if (layer == null)
		{
			let flat = scope List<uint8>();
			Composite(flat);
			copy.pixels.Count = rect.width * rect.height * 4;
			for (int32 y < rect.height)
				Internal.MemCpy(&copy.pixels[y * rect.width * 4], &flat[((rect.y + y) * width + rect.x) * 4], rect.width * 4);
		}
		else layer.ReadRegion(.(rect.x - layer.x, rect.y - layer.y, rect.width, rect.height), copy.pixels);
		if (selection != null)
			for (int32 y < rect.height)
				for (int32 x < rect.width)
				{
					var alpha = ref copy.pixels[(y * rect.width + x) * 4 + 3];
					alpha = (uint8)(alpha * SelectionAt(rect.x + x, rect.y + y) + 0.5f);
				}
		return copy;
	}

	/// Adds a copy of `source` (from this or another document) as a new layer.
	public ImageLayer InsertCopy(ImageLayer source, StringView name, int index = -1)
	{
		let layer = new ImageLayer();
		layer.CopyFrom(source);
		layer.id = nextLayerId++;
		layer.name.Set(name);
		return InsertLayer(layer, index);
	}

	/// Replaces `count` layers from `first` by one canvas-sized raster layer that looks like them on their own (hidden
	/// ones are dropped). It keeps the lowest layer's name, blend mode and place; what lies off the canvas is cut.
	public ImageLayer MergeLayers(int first, int count, String error)
	{
		if (first < 0 || count < 1 || first + count > layers.Count) return null;
		let flat = scope List<uint8>();
		if (!CompositeScaled(flat, width, height, error, count, first)) return null;
		let bottom = layers[first];
		let merged = new ImageLayer();
		merged.id = nextLayerId++; merged.name.Set(bottom.name); merged.kind = .Raster; merged.blend = bottom.blend;
		merged.width = width; merged.height = height;
		merged.pixels.AddRange(flat);
		History.BeginGroup();
		for (int i < count) RemoveLayer(layers[first].id);
		InsertLayer(merged, first);
		History.EndGroup(this);
		return merged;
	}

	/// Turns a vector layer into pixels at the canvas size; opacity, blend mode and visibility stay as they are.
	public ImageLayer RasterizeLayer(ImageLayer layer, String error)
	{
		if (layer == null || layer.kind != .Vector) return null;
		let before = layer.Properties;
		var shown = before; shown.visible = true; shown.opacity = 1;
		layer.Properties = shown;
		let flat = scope List<uint8>();
		let ok = CompositeScaled(flat, width, height, error, 1, IndexOf(layer.id));
		layer.Properties = before;
		if (!ok) return null;
		let index = IndexOf(layer.id);
		let raster = new ImageLayer();
		raster.id = nextLayerId++; raster.name.Set(layer.name); raster.kind = .Raster; raster.Properties = before;
		raster.x = 0; raster.y = 0; raster.width = width; raster.height = height;
		raster.pixels.AddRange(flat);
		History.BeginGroup();
		RemoveLayer(layer.id);
		InsertLayer(raster, index);
		History.EndGroup(this);
		return raster;
	}

	/// The layer on its own, `size` x `size` RGBA8, the canvas fitted and centred in it (layer panel thumbnails).
	public void Thumbnail(ImageLayer layer, int32 size, List<uint8> output)
	{
		output.Count = size * size * 4;
		Internal.MemSet(output.Ptr, 0, output.Count);
		let scale = (float)size / Math.Max(width, height);
		let w = Math.Clamp((int32)(width * scale + 0.5f), 1, size), h = Math.Clamp((int32)(height * scale + 0.5f), 1, size);
		let left = (size - w) / 2, top = (size - h) / 2;
		VectorRaster raster = layer.kind == .Vector ? PrepareVector(layer, w, h, null) : null;
		defer { delete raster; }
		let row = scope List<float>(); row.Count = w * 4;
		for (int32 y < h)
		{
			if (layer.kind == .Vector)
			{
				if (raster == null) return;
				Internal.MemSet(row.Ptr, 0, row.Count * sizeof(float));
				if (raster.IsEmpty || !raster.RenderRow(y, row.Ptr)) continue;
			}
			for (int32 x < w)
			{
				let target = &output[((top + y) * size + left + x) * 4];
				if (layer.kind == .Vector) { ResolvePixel(&row[x * 4], target); continue; }
				let lx = (int32)((x + 0.5f) * width / w) - layer.x, ly = (int32)((y + 0.5f) * height / h) - layer.y;
				if (lx >= 0 && ly >= 0 && lx < layer.width && ly < layer.height)
					Internal.MemCpy(target, layer.pixels.Ptr + (ly * layer.width + lx) * 4, 4);
			}
		}
	}
}

// ---- transform box ----

enum ImageBoxHandle : uint8 { None, Move, Rotate, TopLeft, Top, TopRight, Right, BottomRight, Bottom, BottomLeft, Left }

/// The box with eight handles around a selection. `transform` maps the box `min`-`max` to where it is shown.
struct ImageBox
{
	public Vector2 min, max;
	public VectorAffine transform = .Identity;
	public this(Vector2 min, Vector2 max) { this.min = min; this.max = max; transform = .Identity; }
	public Vector2 Center => (min + max) * 0.5f;

	/// A handle's place in the untransformed box.
	public Vector2 At(ImageBoxHandle handle)
	{
		let c = Center;
		switch (handle)
		{
		case .TopLeft: return min;
		case .Top: return .(c.x, min.y);
		case .TopRight: return .(max.x, min.y);
		case .Right: return .(max.x, c.y);
		case .BottomRight: return max;
		case .Bottom: return .(c.x, max.y);
		case .BottomLeft: return .(min.x, max.y);
		case .Left: return .(min.x, c.y);
		default: return c;
		}
	}

	/// What a press at `p` grabs: a handle within `reach`, the inside, or the ring outside a corner that rotates.
	public ImageBoxHandle Hit(Vector2 p, float reach)
	{
		if (!transform.Invert(let inverse)) return .None;
		let q = inverse.Apply(p);
		let inside = q.x >= min.x && q.y >= min.y && q.x <= max.x && q.y <= max.y;
		// a box too small for its handles can still be moved
		let across = (transform.Apply(max) - transform.Apply(min)).Length;
		if (inside && across < reach * 6) return .Move;
		var best = ImageBoxHandle.None;
		var distance = reach;
		for (int h = (int)ImageBoxHandle.TopLeft; h <= (int)ImageBoxHandle.Left; h++)
		{
			let d = (transform.Apply(At((ImageBoxHandle)h)) - p).Length;
			if (d <= distance) { distance = d; best = (ImageBoxHandle)h; }
		}
		if (best != .None) return best;
		if (inside) return .Move;
		for (let corner in ImageBoxHandle[4](.TopLeft, .TopRight, .BottomRight, .BottomLeft))
			if ((transform.Apply(At(corner)) - p).Length <= reach * 4) return .Rotate;
		return .None;
	}

	/// The box's transform after dragging `handle` from `press` to `now`. `constrain` (Shift): proportional, 15 degree
	/// steps or one axis; `fromCenter` (Alt): scales about the centre.
	public VectorAffine Drag(ImageBoxHandle handle, Vector2 press, Vector2 now, bool constrain, bool fromCenter)
	{
		if (handle == .None) return transform;
		if (handle == .Move)
		{
			var delta = now - press;
			if (constrain) { if (Math.Abs(delta.x) >= Math.Abs(delta.y)) delta.y = 0; else delta.x = 0; }
			return VectorAffine.Translate(delta.x, delta.y) * transform;
		}
		if (handle == .Rotate)
		{
			let center = transform.Apply(Center);
			var degrees = (Math.Atan2(now.y - center.y, now.x - center.x) - Math.Atan2(press.y - center.y, press.x - center.x)) * 180 / Math.PI_f;
			if (constrain) degrees = Math.Round(degrees / 15) * 15;
			return VectorAffine.Rotate(degrees, center) * transform;
		}
		if (!transform.Invert(let inverse)) return transform;
		let grabbed = At(handle);
		let anchor = fromCenter ? Center : min + max - grabbed;
		let moved = grabbed + inverse.Apply(now) - inverse.Apply(press);
		float Factor(float from, float to, float pivot)
		{
			if (Math.Abs(from - pivot) < 1e-4f) return 1;
			let f = (to - pivot) / (from - pivot);
			return Math.Abs(f) < 0.001f ? (f < 0 ? -0.001f : 0.001f) : f;
		}
		var sx = Factor(grabbed.x, moved.x, anchor.x), sy = Factor(grabbed.y, moved.y, anchor.y);
		if (constrain)
		{
			if (handle == .Left || handle == .Right) sy = Math.Abs(sx);
			else if (handle == .Top || handle == .Bottom) sx = Math.Abs(sy);
			else
			{
				let size = Math.Max(Math.Abs(sx), Math.Abs(sy));
				sx = sx < 0 ? -size : size; sy = sy < 0 ? -size : size;
			}
		}
		return transform * VectorAffine.Scale(sx, sy, anchor);
	}
}

extension ImageEditorSession
{
	// ---- modifier keys, set by the window ----

	/// Shift during a drag: squares and circles, 45 degree lines, one axis, proportional scaling.
	public bool constrain;
	/// Alt during a drag: shapes and scaling go from the centre; a move leaves a copy behind.
	public bool fromCenter;
	public bool gradientRadial;
	/// Bilinear sampling in Free Transform; off keeps pixel art crisp.
	public bool smoothTransform = true;
	/// The crop frame waiting for Enter; empty when there is none.
	public ImageRect cropRect;
	/// The adjustment the open dialog edits.
	public ImageAdjustSettings adjust = .(.BrightnessContrast);

	// ---- repaint area ----

	bool mDirtyAll = true;
	ImageRect mDirty;

	/// Like `Touch`, when only canvas pixels inside `rect` changed.
	void TouchRect(ImageRect rect) { mRevision++; mDirty = ImageDocument.Union(mDirty, rect.Intersect(document.CanvasRect)); }

	/// The canvas area to redraw since the last call; the caller is the one owner of the canvas texture.
	public ImageRect TakeDirty()
	{
		let rect = mDirtyAll ? document.CanvasRect : mDirty;
		mDirtyAll = false; mDirty = default;
		return rect;
	}

	// ---- steps shown while they are being changed ----

	int64 mLivePush;

	/// Runs `step`, replacing the live step before it, so a drag or slider shows the real result and leaves one step.
	void LiveStep(delegate void() step)
	{
		UndoLive();
		let before = document.History.Pushes;
		step();
		mLivePush = document.History.Pushes != before ? document.History.Pushes : 0;
		Touch();
	}

	void KeepLive() => mLivePush = 0;

	void UndoLive()
	{
		if (mLivePush != 0 && mLivePush == document.History.Pushes && document.History.Undo(document)) document.History.DropRedo();
		mLivePush = 0;
		Touch();
	}

	// ---- live strokes ----

	List<uint8> mStrokeBase = new .() ~ delete _;
	List<float> mStrokeCover = new .() ~ delete _;
	uint32 mStrokeLayer;
	ImageRect mStrokeRect;
	/// The stroke being painted already shows on the canvas.
	public bool LiveStroke => mStrokeLayer != 0;
	bool mHasLastPoint;
	ImagePoint mLastPoint;

	void BeginLiveStroke(ImageLayer layer)
	{
		mStrokeRect = default;
		// a layer smaller than the canvas grows only when the stroke is recorded; the window sketches those strokes
		let covered = layer.Bounds.Intersect(document.CanvasRect);
		if (covered.width != document.width || covered.height != document.height) return;
		mStrokeLayer = layer.id;
		mStrokeBase.Clear(); mStrokeBase.AddRange(layer.pixels);
		mStrokeCover.Count = document.width * document.height;
		Internal.MemSet(mStrokeCover.Ptr, 0, mStrokeCover.Count * sizeof(float));
	}

	/// Paints the part of the stroke through `points` onto the layer from its pixels at the press.
	void ExtendLiveStroke(Span<ImagePoint> points)
	{
		let layer = document.Find(mStrokeLayer);
		let coverage = scope List<float>();
		if (layer == null) return;
		if (!document.StrokeCoverage(points, brush, let rect, coverage)) return;
		let op = tool == .Eraser ? ImagePaintOp.Erase : (brush.preserveAlpha ? ImagePaintOp.PreserveAlpha : ImagePaintOp.Over);
		for (int32 y = rect.y; y < rect.y + rect.height; y++)
			for (int32 x = rect.x; x < rect.x + rect.width; x++)
			{
				let c = coverage[(y - rect.y) * rect.width + x - rect.x];
				var total = ref mStrokeCover[y * document.width + x];
				if (c <= total) continue;
				total = c;
				let at = ((y - layer.y) * layer.width + x - layer.x) * 4;
				Internal.MemCpy(&layer.pixels[at], &mStrokeBase[at], 4);
				let selected = c * document.SelectionAt(x, y);
				if (selected > 0) ImageDocument.PaintPixel(&layer.pixels[at], palette.foreground, selected, op);
			}
		mStrokeRect = ImageDocument.Union(mStrokeRect, rect);
		TouchRect(rect);
	}

	/// Puts the layer back as it was at the press.
	void EndLiveStroke()
	{
		let layer = document.Find(mStrokeLayer);
		mStrokeLayer = 0;
		if (layer == null || mStrokeRect.IsEmpty || layer.pixels.Count != mStrokeBase.Count) return;
		for (int32 y = mStrokeRect.y; y < mStrokeRect.y + mStrokeRect.height; y++)
		{
			let at = ((y - layer.y) * layer.width + mStrokeRect.x - layer.x) * 4;
			Internal.MemCpy(&layer.pixels[at], &mStrokeBase[at], mStrokeRect.width * 4);
		}
		TouchRect(mStrokeRect);
	}

	// ---- free transform (raster layers; vector objects have their box with Select Object) ----

	public bool Transforming { get; private set; }
	ImageBox mTransformBox;
	public ImageBox TransformBox => mTransformBox;
	ImageBoxHandle mBoxHandle;
	ImageBox mBoxStart;
	Vector2 mBoxPress;

	/// Ctrl+T: puts the box around the selection, or around the layer's visible pixels.
	public bool BeginTransform()
	{
		CancelDrag();
		if (ActiveLayer?.kind == .Vector)
		{
			SelectTool(.SelectObject);
			SyncVectorSelection();
			if (vectorSelection.IsEmpty) SelectAllNodes();
			return !vectorSelection.IsEmpty;
		}
		let layer = RasterLayer();
		if (layer == null) return false;
		let rect = document.selection != null ? document.SelectionBounds().Intersect(layer.Bounds) : OpaqueBounds(layer);
		if (rect.IsEmpty) { status.Set("There is nothing to transform on this layer."); return false; }
		mTransformBox = .(.(rect.x, rect.y), .(rect.x + rect.width, rect.y + rect.height));
		Transforming = true;
		Touch();
		return true;
	}

	static ImageRect OpaqueBounds(ImageLayer layer)
	{
		int32 left = layer.width, top = layer.height, right = -1, bottom = -1;
		for (int32 y < layer.height)
			for (int32 x < layer.width)
				if (layer.pixels[(y * layer.width + x) * 4 + 3] != 0)
				{
					left = Math.Min(left, x); right = Math.Max(right, x); top = Math.Min(top, y); bottom = y;
				}
		return right < 0 ? default : .(layer.x + left, layer.y + top, right - left + 1, bottom - top + 1);
	}

	void ShowTransform(VectorAffine transform)
	{
		var m = transform;
		// a plain move stays on whole pixels, so it never softens the picture
		if (m.a == 1 && m.b == 0 && m.c == 0 && m.d == 1) { m.e = Math.Round(m.e); m.f = Math.Round(m.f); }
		mTransformBox.transform = m;
		LiveStep(scope () =>
			{
				if (!m.IsIdentity) document.TransformSelection(RasterLayer(), .(m.a, m.b, m.c, m.d, m.e, m.f), smoothTransform);
			});
	}

	/// Enter: keeps the result, one undo step.
	public void CommitTransform() { if (Transforming) { Transforming = false; KeepLive(); Touch(); } }

	/// Escape: puts the pixels back.
	public void CancelTransform() { if (Transforming) { Transforming = false; mDragging = false; UndoLive(); } }

	// ---- adjustments ----

	/// Opens an adjustment on the active raster layer; `PreviewAdjust` shows it, then `EndAdjust` keeps or drops it.
	public bool BeginAdjust(ImageAdjustment kind)
	{
		CancelDrag();
		if (RasterLayer() == null) return false;
		adjust = .(kind);
		return true;
	}

	public void PreviewAdjust() => LiveStep(scope () => { document.Adjust(RasterLayer(), adjust); });
	public void EndAdjust(bool keep) { if (keep) KeepLive(); else UndoLive(); }
	/// An adjustment without settings (Invert, Desaturate).
	public void AdjustNow(ImageAdjustment kind) { if (BeginAdjust(kind)) { PreviewAdjust(); EndAdjust(true); } }

	// ---- clipboard ----

	ImageLayer mClip ~ delete _;
	VectorDrawing mVectorClip ~ delete _;

	public bool CanPaste => mClip != null || mVectorClip != null;

	public bool Copy(bool merged = false)
	{
		CancelDrag();
		if (!merged && ActiveLayer?.kind == .Vector)
		{
			let clip = CloneSelected();
			if (clip == null) return false;
			delete mVectorClip; mVectorClip = clip;
			DeleteAndNullify!(mClip);
			return true;
		}
		let pixels = document.CopyPixels(merged ? null : RasterLayer());
		if (pixels == null || (!merged && ActiveLayer == null)) { delete pixels; status.Set("There is nothing to copy."); return false; }
		delete mClip; mClip = pixels;
		DeleteAndNullify!(mVectorClip);
		return true;
	}

	public bool Cut() => Copy() && DeleteSelected();

	/// Pixels become a new layer where they came from; objects go into the active vector layer, or a new one.
	public bool Paste()
	{
		CancelDrag();
		if (mVectorClip != null)
		{
			document.History.BeginGroup();
			if (ActiveLayer?.kind != .Vector) AddVectorLayer();
			let added = scope List<uint32>();
			let done = EditActiveVector(scope (d) =>
				{
					for (let node in mVectorClip.nodes)
					{
						let copy = node.Clone(ref d.nextId);
						copy.transform = VectorAffine.Translate(10, 10) * copy.transform;
						d.nodes.Add(copy);
						added.Add(copy.id);
					}
					return true;
				});
			document.History.EndGroup(document);
			SelectTool(.SelectObject);
			vectorSelection.Clear(); vectorSelection.AddRange(added);
			return done;
		}
		if (mClip == null) return false;
		document.History.BeginGroup();
		// the marquee is spent, as in Photoshop: the new layer is what the next command works on
		document.Deselect();
		let layer = document.InsertCopy(mClip, scope $"Layer {document.nextLayerId}", AboveActive);
		if (layer.Bounds.Intersect(document.CanvasRect).IsEmpty)
		{
			layer.x = (document.width - layer.width) / 2; layer.y = (document.height - layer.height) / 2;
		}
		document.History.EndGroup(document);
		activeLayerId = layer.id;
		MatchToolToLayer();
		Touch();
		return true;
	}

	/// Delete: selected objects or anchor on a vector layer, else the selected pixels.
	public bool DeleteSelected()
	{
		if (ActiveLayer?.kind == .Vector) return DeleteVectorSelected();
		CancelDrag();
		let layer = RasterLayer();
		if (layer == null) return false;
		document.ClearSelection(layer);
		Touch();
		return true;
	}

	// ---- layer commands ----

	int AboveActive => document.IndexOf(activeLayerId) + 1;

	/// Ctrl+J: the selected pixels (or the whole layer) as a new layer above.
	public bool DuplicateActive()
	{
		CancelDrag();
		let source = ActiveLayer;
		if (source == null) return false;
		let clip = document.selection != null && source.kind == .Raster ? document.CopyPixels(source) : null;
		defer { delete clip; }
		if (clip != null) document.History.BeginGroup();
		let layer = document.InsertCopy(clip ?? source, clip != null ? scope:: $"Layer {document.nextLayerId}" : scope:: $"{source.name} copy", AboveActive);
		if (clip != null) { document.Deselect(); document.History.EndGroup(document); }
		activeLayerId = layer.id;
		Touch();
		return true;
	}

	bool Merged(ImageLayer layer, String error)
	{
		if (layer == null) { if (!error.IsEmpty) status.Set(error); return false; }
		activeLayerId = layer.id;
		MatchToolToLayer();
		Touch();
		return true;
	}

	/// Ctrl+E: joins the active layer and the one below it.
	public bool MergeDown()
	{
		CancelDrag();
		let index = document.IndexOf(activeLayerId);
		if (index < 1 || !document.layers[index].visible || !document.layers[index - 1].visible)
		{
			status.Set("Merge Down needs a visible layer below a visible layer.");
			return false;
		}
		let error = scope String();
		return Merged(document.MergeLayers(index - 1, 2, error), error);
	}

	/// Joins every visible layer into one and drops the hidden ones.
	public bool FlattenImage()
	{
		CancelDrag();
		let error = scope String();
		return document.layers.Count > 1 && Merged(document.MergeLayers(0, document.layers.Count, error), error);
	}

	public bool RasterizeActive()
	{
		CancelDrag();
		let error = scope String();
		return Merged(document.RasterizeLayer(ActiveLayer, error), error);
	}

	/// Arrow keys: moves the selected objects, or the selected pixels or layer.
	public bool Nudge(int32 dx, int32 dy)
	{
		CancelDrag();
		if (tool.IsVector) return TranslateSelection(dx, dy);
		return Done(document.MoveSelection(ActiveLayer, dx, dy));
	}

	public void DefaultColors() { palette.foreground = .(0, 0, 0, 255); palette.background = .(255, 255, 255, 255); }

	/// Enter with the Crop tool.
	public bool ApplyCrop()
	{
		let rect = cropRect;
		cropRect = default;
		return !rect.IsEmpty && Done(document.Crop(rect));
	}

	// ---- constrained drags ----

	/// `to` turned to the nearest 45 degrees around `from`, keeping its distance.
	static ImagePoint Turn45(ImagePoint from, ImagePoint to)
	{
		let dx = to.x - from.x, dy = to.y - from.y, length = Math.Sqrt(dx * dx + dy * dy);
		let angle = Math.Round(Math.Atan2(dy, dx) / (Math.PI_f / 4)) * (Math.PI_f / 4);
		return .(from.x + Math.Cos(angle) * length, from.y + Math.Sin(angle) * length);
	}

	/// The corners of a dragged frame with Shift (square) and Alt (from the centre) applied.
	void DragCorners(ImagePoint start, ImagePoint end, out ImagePoint a, out ImagePoint b)
	{
		a = start; b = end;
		if (constrain)
		{
			let side = Math.Max(Math.Abs(b.x - a.x), Math.Abs(b.y - a.y));
			b = .(a.x + (b.x < a.x ? -side : side), a.y + (b.y < a.y ? -side : side));
		}
		if (fromCenter) a = .(2 * a.x - b.x, 2 * a.y - b.y);
	}

	// ---- vector objects ----

	/// Copies of the selected objects with everything around them folded into their transforms; null when none.
	VectorDrawing CloneSelected()
	{
		SyncVectorSelection();
		let drawing = ActiveDrawing;
		if (drawing == null) return null;
		let ids = scope List<uint32>();
		TopSelected(drawing, ids);
		if (ids.IsEmpty) { status.Set("Select objects to copy."); return null; }
		let clip = new VectorDrawing();
		for (let id in ids)
		{
			let copy = drawing.Find(id).Clone(ref clip.nextId);
			copy.transform = drawing.WorldTransform(id);
			clip.nodes.Add(copy);
		}
		return clip;
	}

	/// Object > Arrange: `by` +1 forward, -1 backward among siblings; `all` goes to the front or the back.
	public bool Arrange(int by, bool all = false) => EditActiveVector(scope (d) =>
		{
			let ids = scope List<uint32>();
			TopSelected(d, ids);
			int Index(uint32 id) => d.Locate(id, ?, let index, ?) ? index : -1;
			// one place: the objects already farthest that way go first; all the way: they go last and end up outermost
			let descending = (by > 0) != all;
			ids.Sort(scope (a, b) => descending ? Index(b) <=> Index(a) : Index(a) <=> Index(b));
			for (let id in ids)
			{
				if (!d.Locate(id, let list, let index, ?)) continue;
				let to = all ? (by > 0 ? list.Count - 1 : 0) : index + by;
				if (to < 0 || to >= list.Count || to == index || (!all && ids.Contains(list[to].id))) continue;
				let node = list[index];
				list.RemoveAt(index);
				list.Insert(to, node);
			}
			return !ids.IsEmpty;
		});
}
