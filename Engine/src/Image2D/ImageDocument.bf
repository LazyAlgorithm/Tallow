using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D6a: the layered, versioned native image document (`.timage`) behind the 2D image editor.
///
/// Layers are stored bottom first. Raster layers keep straight-alpha RGBA8 pixels (top row first) at their own size
/// and canvas offset; visibility, order, opacity, blend mode and offset are non-destructive and only meet at
/// `Composite`/export time. A vector layer keeps its editable source text (`VectorDrawing`) and is rasterized at the
/// output size by `VectorRaster` only while compositing; its offset moves the drawing.
/// Every change goes through `History`, so it can be undone and redone. See docs/2d-suite/evidence/d6/document.md.
/// Stored by number in `.timage` files: only append.
enum ImageBlendMode : uint8 { Normal, Multiply, Screen, Add, Darken, Lighten, Overlay, HardLight, SoftLight, ColorDodge, ColorBurn, Difference, Exclusion, Count }
enum ImageLayerKind : uint8 { Raster, Vector, Count }

struct ImageRect
{
	public int32 x, y, width, height;
	public this(int32 x, int32 y, int32 width, int32 height) { this.x = x; this.y = y; this.width = width; this.height = height; }
	public bool IsEmpty => width <= 0 || height <= 0;
	public ImageRect Intersect(ImageRect other)
	{
		let left = Math.Max(x, other.x), top = Math.Max(y, other.y);
		let right = Math.Min(x + width, other.x + other.width), bottom = Math.Min(y + height, other.y + other.height);
		return .(left, top, Math.Max(0, right - left), Math.Max(0, bottom - top));
	}
}

struct ImageGuide
{
	public bool vertical;
	public float position;
}

/// The non-destructive per-layer settings one property edit changes together.
struct ImageLayerProperties : IEquatable<ImageLayerProperties>
{
	public bool visible;
	public float opacity;
	public ImageBlendMode blend;
	public int32 x, y;
	public bool Equals(ImageLayerProperties other) =>
		visible == other.visible && opacity == other.opacity && blend == other.blend && x == other.x && y == other.y;
	public static bool operator==(ImageLayerProperties a, ImageLayerProperties b) => a.Equals(b);
}

class ImageLayer
{
	public uint32 id;
	public String name = new .() ~ delete _;
	public ImageLayerKind kind;
	public bool visible = true;
	public float opacity = 1;
	public ImageBlendMode blend;
	public int32 x, y;
	public int32 width, height;
	/// Straight-alpha RGBA8, top row first; empty for a vector layer.
	public List<uint8> pixels = new .() ~ delete _;
	/// The raster file this layer was imported from. Informational: the file is never rewritten.
	public String importedFrom = new .() ~ delete _;
	/// Editable vector source text (D7); empty for a raster layer.
	public String vectorSource = new .() ~ delete _;

	public ImageLayerProperties Properties
	{
		get => .() { visible = visible, opacity = opacity, blend = blend, x = x, y = y };
		set { visible = value.visible; opacity = value.opacity; blend = value.blend; x = value.x; y = value.y; }
	}

	public ImageRect Bounds => .(x, y, width, height);

	public void CopyFrom(ImageLayer other)
	{
		id = other.id; name.Set(other.name); kind = other.kind; Properties = other.Properties;
		width = other.width; height = other.height;
		pixels.Clear(); pixels.AddRange(other.pixels);
		importedFrom.Set(other.importedFrom); vectorSource.Set(other.vectorSource);
	}

	/// Copies a layer-local rectangle (already clipped to the layer) out of or into `pixels`.
	public void ReadRegion(ImageRect rect, List<uint8> outBytes)
	{
		outBytes.Clear();
		outBytes.Reserve(rect.width * rect.height * 4);
		for (int32 row = 0; row < rect.height; row++)
			outBytes.AddRange(Span<uint8>(pixels.Ptr + ((rect.y + row) * width + rect.x) * 4, rect.width * 4));
	}

	public void WriteRegion(ImageRect rect, Span<uint8> bytes)
	{
		for (int32 row = 0; row < rect.height; row++)
			Internal.MemCpy(pixels.Ptr + ((rect.y + row) * width + rect.x) * 4, bytes.Ptr + row * rect.width * 4, rect.width * 4);
	}
}

class ImageDocument
{
	public const uint16 FormatMajor = 1;
	public const uint16 FormatMinor = 1;
	public const String Extension = ".timage";
	public const int32 MaxSide = 16384;

	public int32 width, height;
	/// Bottom layer first.
	public List<ImageLayer> layers = new .() ~ DeleteContainerAndItems!(_);
	public List<ImageGuide> guides = new .() ~ delete _;
	public uint32 nextLayerId = 1;
	public ImageHistory History = new .() ~ delete _;
	/// D6b: canvas-sized selection coverage (0..255 per pixel), or null when nothing is selected (tools then act on
	/// everything). Changed only through recorded edits; not saved in the document.
	public List<uint8> selection ~ delete _;
	/// D6c: export format/destination/texture metadata, saved in the document (`EXPT` chunk).
	public ImageExportSettings exportSettings = new .() ~ delete _;
	/// D6c: trailer chunks (and so fields of a newer minor version) this engine does not know, written back unchanged.
	public List<ImageChunk> unknownChunks = new .() ~ DeleteContainerAndItems!(_);

	public this() {}
	public this(int32 width, int32 height) { this.width = width; this.height = height; }

	public bool IsDirty => History.IsDirty;

	public static bool SameBytes(Span<uint8> a, Span<uint8> b) =>
		a.Length == b.Length && (a.Length == 0 || Internal.MemCmp(a.Ptr, b.Ptr, a.Length) == 0);

	public int IndexOf(uint32 id)
	{
		for (int i < layers.Count)
			if (layers[i].id == id) return i;
		return -1;
	}

	public ImageLayer Find(uint32 id) { let index = IndexOf(id); return index < 0 ? null : layers[index]; }

	// ---- edits (all recorded in History) ----

	/// A transparent canvas-sized raster layer, inserted at `index` (-1 = on top).
	public ImageLayer AddRasterLayer(StringView name, int index = -1)
	{
		let layer = new ImageLayer();
		layer.id = nextLayerId++; layer.name.Set(name); layer.kind = .Raster;
		layer.width = width; layer.height = height;
		layer.pixels.Count = width * height * 4;
		Internal.MemSet(layer.pixels.Ptr, 0, layer.pixels.Count);
		return InsertLayer(layer, index);
	}

	public ImageLayer AddVectorLayer(StringView name, StringView source, int index = -1)
	{
		let layer = new ImageLayer();
		layer.id = nextLayerId++; layer.name.Set(name); layer.kind = .Vector; layer.vectorSource.Set(source);
		return InsertLayer(layer, index);
	}

	/// Imports a PNG/JPG/TGA/BMP picture as a new raster layer with its decoded RGBA8 values kept exactly (no
	/// premultiplication, colour-space change or resampling). The source file is only read.
	/// `warning` (optional) gets a note when the source has more precision than the 8-bit layer keeps (16-bit PNG).
	public Result<ImageLayer> ImportRaster(StringView path, StringView name, String error, int index = -1, String warning = null)
	{
		int32 w = 0, h = 0;
		let decoded = Native.tn_image_load(path.ToScopeCStr!(), &w, &h);
		if (decoded == null)
		{
			error.AppendF("Could not decode raster image {}.", path);
			return .Err;
		}
		defer Native.tn_image_free(decoded);
		if (w <= 0 || h <= 0 || w > MaxSide || h > MaxSide)
		{
			error.AppendF("Raster image {} is {}x{}; sides must be 1..{}.", path, w, h, MaxSide);
			return .Err;
		}
		let layer = new ImageLayer();
		layer.id = nextLayerId++; layer.name.Set(name); layer.kind = .Raster;
		layer.width = w; layer.height = h; layer.importedFrom.Set(path);
		layer.pixels.AddRange(Span<uint8>(decoded, w * h * 4));
		let depth = SourceBitDepth(path);
		if (depth > 8)
		{
			let note = scope $"{path} has {depth}-bit channels; the layer keeps 8 bits per channel (the source file is unchanged).";
			Log.Warning(note);
			warning?.AppendF("{}\n", note);
		}
		return InsertLayer(layer, index);
	}

	/// Bits per channel of a PNG source (IHDR), 8 for other formats or unreadable files.
	public static int SourceBitDepth(StringView path)
	{
		let stream = scope FileStream();
		if (stream.Open(path, .Read, .Read) case .Err) return 8;
		uint8[26] head = default;
		if (!(stream.TryRead(.(&head[0], 26)) case .Ok(26))) return 8;
		let png = head[0] == 0x89 && head[1] == 'P' && head[2] == 'N' && head[3] == 'G' &&
			head[12] == 'I' && head[13] == 'H' && head[14] == 'D' && head[15] == 'R';
		return png ? head[24] : 8;
	}

	ImageLayer InsertLayer(ImageLayer layer, int index)
	{
		let at = index < 0 || index > layers.Count ? layers.Count : index;
		layers.Insert(at, layer);
		History.Push(this, new ImageLayerStructureEdit(layer, at, true));
		return layer;
	}

	public bool RemoveLayer(uint32 id)
	{
		let index = IndexOf(id);
		if (index < 0) return false;
		let layer = layers[index];
		layers.RemoveAt(index);
		History.Push(this, new ImageLayerStructureEdit(layer, index, false));
		return true;
	}

	public bool MoveLayer(uint32 id, int newIndex)
	{
		let from = IndexOf(id);
		if (from < 0 || newIndex < 0 || newIndex >= layers.Count || from == newIndex) return false;
		ImageLayerOrderEdit.Move(layers, from, newIndex);
		History.Push(this, new ImageLayerOrderEdit(from, newIndex));
		return true;
	}

	public bool SetLayerProperties(uint32 id, ImageLayerProperties properties)
	{
		let layer = Find(id);
		if (layer == null || !(properties.opacity >= 0 && properties.opacity <= 1) || properties.blend >= .Count) return false;
		let before = layer.Properties;
		if (before == properties) return true;
		layer.Properties = properties;
		History.Push(this, new ImageLayerPropertyEdit(id, before, properties));
		return true;
	}

	/// Starts a pixel edit of the canvas rectangle `canvasRect` on a raster layer; tools change `layer.pixels` inside
	/// the returned layer-local rectangle and then call `EndPixelEdit`. Returns an empty rectangle when nothing of the
	/// layer is covered.
	public ImageRect BeginPixelEdit(ImageLayer layer, ImageRect canvasRect)
	{
		Runtime.Assert(mPending == null, "an image pixel edit is already open");
		if (layer == null || layer.kind != .Raster) return default;
		let local = ImageRect(canvasRect.x - layer.x, canvasRect.y - layer.y, canvasRect.width, canvasRect.height)
			.Intersect(.(0, 0, layer.width, layer.height));
		if (local.IsEmpty) return default;
		mPending = new ImagePixelEdit(layer.id, local);
		layer.ReadRegion(local, mPending.before);
		return local;
	}

	public void EndPixelEdit()
	{
		if (mPending == null) return;
		let edit = mPending;
		mPending = null;
		let layer = Find(edit.layerId);
		layer.ReadRegion(edit.rect, edit.after);
		if (SameBytes(edit.before, edit.after)) { delete edit; return; }
		History.Push(this, edit);
	}

	ImagePixelEdit mPending ~ delete _;

	/// The simplest pixel tool: sets a canvas rectangle of a raster layer to one straight-alpha colour.
	public void FillRect(ImageLayer layer, ImageRect canvasRect, uint8[4] color)
	{
		var rgba = color;
		let local = BeginPixelEdit(layer, canvasRect);
		for (int32 row = local.y; row < local.y + local.height; row++)
			for (int32 col = local.x; col < local.x + local.width; col++)
				Internal.MemCpy(layer.pixels.Ptr + (row * layer.width + col) * 4, &rgba, 4);
		EndPixelEdit();
	}

	// ---- compositing and export ----

	static float Blend(ImageBlendMode mode, float backdrop, float source)
	{
		switch (mode)
		{
		case .Multiply: return backdrop * source;
		case .Screen: return backdrop + source - backdrop * source;
		case .Add: return Math.Min(1.0f, backdrop + source);
		case .Darken: return Math.Min(backdrop, source);
		case .Lighten: return Math.Max(backdrop, source);
		case .Overlay: return Blend(.HardLight, source, backdrop);
		case .HardLight: return source <= 0.5f ? backdrop * 2 * source : Blend(.Screen, backdrop, 2 * source - 1);
		case .SoftLight:
			if (source <= 0.5f) return backdrop - (1 - 2 * source) * backdrop * (1 - backdrop);
			let curve = backdrop <= 0.25f ? ((16 * backdrop - 12) * backdrop + 4) * backdrop : Math.Sqrt(backdrop);
			return backdrop + (2 * source - 1) * (curve - backdrop);
		case .ColorDodge: return backdrop <= 0 ? 0 : (source >= 1 ? 1 : Math.Min(1.0f, backdrop / (1 - source)));
		case .ColorBurn: return backdrop >= 1 ? 1 : (source <= 0 ? 0 : 1 - Math.Min(1.0f, (1 - backdrop) / source));
		case .Difference: return Math.Abs(backdrop - source);
		case .Exclusion: return backdrop + source - 2 * backdrop * source;
		default: return source;
		}
	}

	/// Flattens visible layers into canvas-sized straight-alpha RGBA8 (`CompositeScaled` at 1x). A vector layer whose
	/// source cannot be read contributes nothing.
	public void Composite(List<uint8> outPixels) => CompositeScaled(outPixels, width, height);

	/// The pixel size of an export at `scale`: each side rounded half up, at least 1, at most `MaxSide`.
	public bool ScaledSize(float scale, out int32 outWidth, out int32 outHeight, String error)
	{
		outWidth = outHeight = 0;
		let w = Math.Floor((double)width * scale + 0.5), h = Math.Floor((double)height * scale + 0.5);
		if (!(scale > 0) || !(w <= MaxSide && h <= MaxSide))
		{
			error.AppendF("A {}x{} image at {}x is larger than {} pixels a side.", width, height, scale, MaxSide);
			return false;
		}
		outWidth = Math.Max(1, (int32)w); outHeight = Math.Max(1, (int32)h);
		return true;
	}

	/// The rasterizer for a vector layer at an `outWidth` x `outHeight` output; null when its source cannot be read.
	VectorRaster PrepareVector(ImageLayer layer, int32 outWidth, int32 outHeight, String error)
	{
		let drawing = scope VectorDrawing();
		let why = scope String();
		if (!ReadVector(layer, drawing, why))
		{
			error?.AppendF("Vector layer '{}' cannot be rasterized: {}.", layer.name, why);
			return null;
		}
		return new VectorRaster(drawing, outWidth, outHeight, layer.x, layer.y,
			(double)outWidth / width, (double)outHeight / height);
	}

	/// Flattens visible layers into `outWidth` x `outHeight` straight-alpha RGBA8 using W3C separable blending and
	/// source-over. Vector layers are rasterized at that size; raster layers are area-averaged to it (exact at 1x,
	/// pixel repetition at whole-number upscales). Works one row at a time so a large canvas costs a few rows of
	/// scratch memory. A fully transparent result pixel is written as 0,0,0,0. Returns false (with `error`) when a
	/// visible vector layer could not be read and so is missing from the result. `layerCount` composites only that many
	/// layers, starting at `firstLayer`. With `region` only those output pixels are written; the rest keep their values.
	public bool CompositeScaled(List<uint8> outPixels, int32 outWidth, int32 outHeight, String error = null, int layerCount = -1,
		int firstLayer = 0, ImageRect? region = null)
	{
		let used = Span<ImageLayer>(layers.Ptr + firstLayer, layerCount < 0 ? layers.Count - firstLayer : Math.Min(layerCount, layers.Count - firstLayer));
		let clip = ImageRect(0, 0, outWidth, outHeight).Intersect(region ?? .(0, 0, outWidth, outHeight));
		outPixels.Count = outWidth * outHeight * 4;
		bool complete = true;
		let vectors = scope List<VectorRaster>();
		defer { for (let raster in vectors) delete raster; }
		for (let layer in used)
		{
			VectorRaster raster = null;
			if (layer.kind == .Vector && layer.visible && layer.opacity > 0)
			{
				raster = PrepareVector(layer, outWidth, outHeight, complete ? error : null);
				if (raster == null) complete = false;
			}
			vectors.Add(raster);
		}
		let scaled = outWidth != width || outHeight != height;
		let row = scope List<float>(); row.Count = outWidth * 4;
		let layerRow = scope List<float>(); layerRow.Count = outWidth * 4;
		let resampled = scope List<uint8>(); resampled.Count = outWidth * 4;
		for (int32 y = clip.y; y < clip.y + clip.height; y++)
		{
			Internal.MemSet(row.Ptr, 0, row.Count * sizeof(float));
			for (let layer in used)
			{
				if (!layer.visible || layer.opacity <= 0) continue;
				if (layer.kind == .Vector)
				{
					let raster = vectors[@layer.Index];
					if (raster == null || raster.IsEmpty) continue;
					Internal.MemSet(layerRow.Ptr, 0, layerRow.Count * sizeof(float));
					if (!raster.RenderRow(y, layerRow.Ptr)) continue;
					for (int32 x = clip.x; x < clip.x + clip.width; x++)
					{
						if (layerRow[x * 4 + 3] <= 0) continue;
						// Through RGBA8, so a vector layer composites exactly like a raster layer holding its pixels.
						uint8[4] pixel = default;
						ResolvePixel(&layerRow[x * 4], &pixel[0]);
						BlendPixel(&row[x * 4], &pixel[0], layer.opacity, layer.blend);
					}
				}
				else if (scaled)
				{
					ResampleRow(layer, y, outWidth, outHeight, resampled.Ptr, let x0, let x1);
					for (int32 x = x0; x < x1; x++)
						BlendPixel(&row[x * 4], &resampled[x * 4], layer.opacity, layer.blend);
				}
				else
				{
					let ly = y - layer.y;
					if (ly < 0 || ly >= layer.height) continue;
					let x0 = Math.Max(clip.x, layer.x), x1 = Math.Min(clip.x + clip.width, layer.x + layer.width);
					for (int32 x = x0; x < x1; x++)
						BlendPixel(&row[x * 4], layer.pixels.Ptr + (ly * layer.width + (x - layer.x)) * 4, layer.opacity, layer.blend);
				}
			}
			let outRow = outPixels.Ptr + y * outWidth * 4;
			for (int32 x = clip.x; x < clip.x + clip.width; x++)
				ResolvePixel(&row[x * 4], outRow + x * 4);
		}
		return complete;
	}

	/// Area-averages output row `y` of a raster layer (premultiplied, integer weights). Fills pixels `x0` to `x1`.
	void ResampleRow(ImageLayer layer, int32 y, int32 outWidth, int32 outHeight, uint8* outRow, out int32 x0, out int32 x1)
	{
		x0 = x1 = 0;
		// Horizontal positions are in 1/outWidth canvas pixels, vertical ones in 1/outHeight.
		let top = (int64)y * height, bottom = top + height;
		let firstRow = Math.Max(top / outHeight, (int64)layer.y);
		let endRow = Math.Min((bottom + outHeight - 1) / outHeight, (int64)layer.y + layer.height);
		let left = Math.Max((int64)layer.x, 0), right = Math.Min((int64)layer.x + layer.width, width);
		if (firstRow >= endRow || left >= right) return;
		x0 = (int32)(left * outWidth / width);
		x1 = (int32)((right * outWidth + width - 1) / width);
		let total = (int64)width * height;
		for (int32 x = x0; x < x1; x++)
		{
			let from = (int64)x * width, to = from + width;
			let firstColumn = Math.Max(from / outWidth, left);
			let endColumn = Math.Min((to + outWidth - 1) / outWidth, right);
			int64 alpha = 0;
			int64[3] color = default;
			for (int64 sy = firstRow; sy < endRow; sy++)
			{
				let wy = Math.Min(bottom, (sy + 1) * outHeight) - Math.Max(top, sy * outHeight);
				for (int64 sx = firstColumn; sx < endColumn; sx++)
				{
					let weight = wy * (Math.Min(to, (sx + 1) * outWidth) - Math.Max(from, sx * outWidth));
					let p = layer.pixels.Ptr + ((sy - layer.y) * layer.width + (sx - layer.x)) * 4;
					let a = weight * p[3];
					alpha += a;
					for (int c < 3) color[c] += a * p[c];
				}
			}
			let outPixel = outRow + x * 4;
			let resolved = (alpha + total / 2) / total;
			for (int c < 3) outPixel[c] = resolved > 0 ? (uint8)((color[c] + alpha / 2) / alpha) : 0;
			outPixel[3] = (uint8)resolved;
		}
	}

	/// Blends one straight-alpha RGBA8 source pixel onto a premultiplied float backdrop pixel.
	static void BlendPixel(float* dst, uint8* src, float opacity, ImageBlendMode blend)
	{
		let alphaS = src[3] / 255.0f * opacity;
		if (alphaS <= 0) return;
		let alphaB = dst[3];
		for (int c < 3)
		{
			// dst holds premultiplied colour; recover the straight backdrop for the blend function.
			let cb = alphaB > 0 ? dst[c] / alphaB : 0;
			let cs = src[c] / 255.0f;
			let mixed = (1 - alphaB) * cs + alphaB * Blend(blend, cb, cs);
			dst[c] = alphaS * mixed + dst[c] * (1 - alphaS);
		}
		dst[3] = alphaS + alphaB * (1 - alphaS);
	}

	/// Converts a premultiplied float pixel back to straight RGBA8; fully transparent becomes 0,0,0,0.
	static void ResolvePixel(float* p, uint8* outPx)
	{
		let alpha = p[3];
		if (alpha <= 0) { Internal.MemSet(outPx, 0, 4); return; }
		for (int c < 3)
			outPx[c] = (uint8)Math.Clamp((int32)(p[c] / alpha * 255 + 0.5f), 0, 255);
		outPx[3] = (uint8)Math.Clamp((int32)(alpha * 255 + 0.5f), 0, 255);
	}

	/// The composited value of one canvas pixel (the same arithmetic as `Composite`).
	public uint8[4] CompositePixel(int32 x, int32 y)
	{
		uint8[4] result = default;
		if (x < 0 || y < 0 || x >= width || y >= height) return result;
		float[4] acc = default;
		for (let layer in layers)
		{
			if (!layer.visible || layer.opacity <= 0) continue;
			if (layer.kind == .Vector)
			{
				let raster = PrepareVector(layer, width, height, null);
				if (raster == null) continue;
				defer delete raster;
				let layerRow = scope List<float>(); layerRow.Count = width * 4;
				Internal.MemSet(layerRow.Ptr, 0, layerRow.Count * sizeof(float));
				if (!raster.RenderRow(y, layerRow.Ptr) || layerRow[x * 4 + 3] <= 0) continue;
				uint8[4] pixel = default;
				ResolvePixel(&layerRow[x * 4], &pixel[0]);
				BlendPixel(&acc[0], &pixel[0], layer.opacity, layer.blend);
				continue;
			}
			let lx = x - layer.x, ly = y - layer.y;
			if (lx < 0 || ly < 0 || lx >= layer.width || ly >= layer.height) continue;
			BlendPixel(&acc[0], layer.pixels.Ptr + (ly * layer.width + lx) * 4, layer.opacity, layer.blend);
		}
		ResolvePixel(&acc[0], &result[0]);
		return result;
	}

	/// Writes the flattened canvas as an ordinary 8-bit RGBA PNG, replacing the destination atomically.
	public bool ExportPng(StringView path, String error) => ExportAs(path, .Png, 0, error);

	// ---- the .timage format ----
	//
	// Little endian: "TIMG", u16 major, u16 minor, i32 width, i32 height, u32 nextLayerId, u32 guideCount,
	// guides {u8 vertical, f32 position}, u32 layerCount, layers bottom first {u32 id, u8 kind, u8 visible, u8 blend,
	// u8 reserved(0), f32 opacity, i32 x, i32 y, i32 width, i32 height, str name, str importedFrom, str vectorSource,
	// u64 pixelBytes, pixels}, then u32 CRC-32 of every earlier byte. str = u32 byte count + UTF-8.
	// 1.1 (D6c) appends, before the CRC: u32 chunkCount, chunks {u8[4] tag, u32 byteCount, bytes}. "EXPT" holds the
	// export settings as UTF-8 `key = value` lines. Later minors add only chunks or keys; older readers keep unknown
	// ones verbatim. A future major is refused; 1.0 files (no chunks) still load and are written back as 1.1.

	static void Put8(List<uint8> data, uint8 v) => data.Add(v);
	static void Put16(List<uint8> data, uint16 v) { data.Add((uint8)v); data.Add((uint8)(v >> 8)); }
	static void Put32(List<uint8> data, uint32 v) { for (int i < 4) data.Add((uint8)(v >> (i * 8))); }
	static void PutF(List<uint8> data, float v) { var v; Put32(data, *(uint32*)&v); }
	static void PutStr(List<uint8> data, StringView s) { Put32(data, (uint32)s.Length); data.AddRange(Span<uint8>((uint8*)s.Ptr, s.Length)); }

	public void Serialize(List<uint8> data)
	{
		// Reserve the exact size: growing a 64 MiB+ list by doubling would briefly hold old and new buffers.
		int size = 28 + guides.Count * 5 + 4 + 8 + exportSettings.ToText(.. scope .()).Length + 4;
		for (let layer in layers) size += 52 + layer.name.Length + layer.importedFrom.Length + layer.vectorSource.Length + layer.pixels.Count;
		for (let chunk in unknownChunks) size += 8 + chunk.bytes.Count;
		data.Reserve(data.Count + size);
		data.Add((.)'T'); data.Add((.)'I'); data.Add((.)'M'); data.Add((.)'G');
		Put16(data, FormatMajor); Put16(data, FormatMinor);
		Put32(data, (uint32)width); Put32(data, (uint32)height); Put32(data, nextLayerId);
		Put32(data, (uint32)guides.Count);
		for (let guide in guides) { Put8(data, guide.vertical ? 1 : 0); PutF(data, guide.position); }
		Put32(data, (uint32)layers.Count);
		for (let layer in layers)
		{
			Put32(data, layer.id); Put8(data, (uint8)layer.kind); Put8(data, layer.visible ? 1 : 0);
			Put8(data, (uint8)layer.blend); Put8(data, 0); PutF(data, layer.opacity);
			Put32(data, (uint32)layer.x); Put32(data, (uint32)layer.y);
			Put32(data, (uint32)layer.width); Put32(data, (uint32)layer.height);
			PutStr(data, layer.name); PutStr(data, layer.importedFrom); PutStr(data, layer.vectorSource);
			Put32(data, (uint32)layer.pixels.Count); Put32(data, (uint32)((uint64)layer.pixels.Count >> 32));
			data.AddRange(layer.pixels);
		}
		Put32(data, (uint32)(unknownChunks.Count + 1));
		let settings = exportSettings.ToText(.. scope .());
		data.Add((.)'E'); data.Add((.)'X'); data.Add((.)'P'); data.Add((.)'T');
		Put32(data, (uint32)settings.Length); data.AddRange(Span<uint8>((uint8*)settings.Ptr, settings.Length));
		for (let chunk in unknownChunks)
		{
			for (int i < 4) data.Add(chunk.tag[i]);
			Put32(data, (uint32)chunk.bytes.Count); data.AddRange(chunk.bytes);
		}
		Put32(data, PackFile.Crc32(data));
	}

	/// Saves atomically (temporary beside the destination, then one rename) and marks the history clean.
	public bool Save(StringView path, String error)
	{
		Runtime.Assert(mPending == null, "save during an open pixel edit");
		let data = scope List<uint8>();
		Serialize(data);
		if (!AtomicFile.Write(path, StringView((char8*)data.Ptr, data.Count), "image document"))
		{
			error.AppendF("Could not save image document {}; the previous file is unchanged.", path);
			return false;
		}
		History.MarkSaved();
		return true;
	}

	struct Reader
	{
		public Span<uint8> data;
		public int at;
		public bool ok;
		public this(Span<uint8> data) { this.data = data; at = 0; ok = true; }
		public bool Has(int64 count) mut { if (!ok || count < 0 || at + count > data.Length) ok = false; return ok; }
		public uint8 U8() mut => Has(1) ? data[at++] : 0;
		public uint16 U16() mut { if (!Has(2)) return 0; let v = (uint16)((uint16)data[at] | ((uint16)data[at + 1] << 8)); at += 2; return v; }
		public uint32 U32() mut
		{
			if (!Has(4)) return 0;
			let v = (uint32)data[at] | ((uint32)data[at + 1] << 8) | ((uint32)data[at + 2] << 16) | ((uint32)data[at + 3] << 24);
			at += 4; return v;
		}
		public float F() mut { var bits = U32(); return *(float*)&bits; }
		public void Str(String outText) mut
		{
			let count = U32();
			if (count > 1 << 20 || !Has(count)) { ok = false; return; }
			outText.Append(StringView((char8*)data.Ptr + at, (int)count)); at += (int)count;
		}
	}

	/// Replaces this document's contents from `.timage` bytes. Leaves the document untouched on failure.
	public bool Deserialize(Span<uint8> data, String error)
	{
		if (data.Length < 12 || data[0] != 'T' || data[1] != 'I' || data[2] != 'M' || data[3] != 'G')
		{
			error.Append("Not a Tallow image document.");
			return false;
		}
		var reader = Reader(data);
		reader.at = 4;
		let major = reader.U16(), minor = reader.U16();
		if (major != FormatMajor)
		{
			error.AppendF("Image document format {}.{} is not supported by this engine ({}.{}).", major, minor, FormatMajor, FormatMinor);
			return false;
		}
		let stored = (uint32)data[data.Length - 4] | ((uint32)data[data.Length - 3] << 8) | ((uint32)data[data.Length - 2] << 16) | ((uint32)data[data.Length - 1] << 24);
		if (PackFile.Crc32(.(data.Ptr, data.Length - 4)) != stored)
		{
			error.Append("Image document is damaged or incomplete (checksum mismatch).");
			return false;
		}
		reader.data = .(data.Ptr, data.Length - 4);
		let w = (int32)reader.U32(), h = (int32)reader.U32(), nextId = reader.U32();
		if (w <= 0 || h <= 0 || w > MaxSide || h > MaxSide) { error.AppendF("Image document canvas {}x{} is out of range.", w, h); return false; }
		let newGuides = scope List<ImageGuide>();
		let guideCount = reader.U32();
		for (uint32 i < guideCount)
		{
			if (!reader.ok) break;
			ImageGuide guide = .() { vertical = reader.U8() != 0 };
			guide.position = reader.F();
			if (!guide.position.IsFinite) reader.ok = false;
			newGuides.Add(guide);
		}
		let newLayers = scope List<ImageLayer>();
		defer { if (newLayers.Count > 0) ClearAndDeleteItems!(newLayers); }
		let layerCount = reader.U32();
		for (uint32 i < layerCount)
		{
			if (!reader.ok) break;
			let layer = new ImageLayer();
			newLayers.Add(layer);
			layer.id = reader.U32();
			let kind = reader.U8(), visible = reader.U8(), blend = reader.U8(), reserved = reader.U8();
			layer.opacity = reader.F();
			layer.x = (int32)reader.U32(); layer.y = (int32)reader.U32();
			layer.width = (int32)reader.U32(); layer.height = (int32)reader.U32();
			reader.Str(layer.name); reader.Str(layer.importedFrom); reader.Str(layer.vectorSource);
			let pixelBytes = (uint64)reader.U32() | ((uint64)reader.U32() << 32);
			if (!reader.ok) break;
			layer.kind = (.)kind; layer.visible = visible != 0; layer.blend = (.)blend;
			let invalid = kind >= (uint8)ImageLayerKind.Count || blend >= (uint8)ImageBlendMode.Count || reserved != 0 || visible > 1 ||
				!(layer.opacity >= 0 && layer.opacity <= 1) || layer.id == 0 || layer.id >= nextId;
			let expected = layer.kind == .Raster ? (uint64)layer.width * (uint64)layer.height * 4 : 0;
			let badSize = layer.kind == .Raster ? (layer.width <= 0 || layer.height <= 0 || layer.width > MaxSide || layer.height > MaxSide) :
				(layer.width != 0 || layer.height != 0);
			if (invalid || badSize || pixelBytes != expected || !reader.Has((int64)pixelBytes)) { reader.ok = false; break; }
			for (int j < newLayers.Count - 1)
				if (newLayers[j].id == layer.id) reader.ok = false;
			layer.pixels.AddRange(Span<uint8>(reader.data.Ptr + reader.at, (int)pixelBytes));
			reader.at += (int)pixelBytes;
		}
		let newSettings = scope ImageExportSettings();
		let newChunks = scope List<ImageChunk>();
		defer { if (newChunks.Count > 0) ClearAndDeleteItems!(newChunks); }
		if (minor >= 1 && reader.ok)
		{
			let chunkCount = reader.U32();
			bool sawSettings = false;
			for (uint32 i < chunkCount)
			{
				if (!reader.ok || !reader.Has(8)) { reader.ok = false; break; }
				uint8[4] tag = default;
				for (int t < 4) tag[t] = reader.data[reader.at + t];
				reader.at += 4;
				let count = reader.U32();
				if (!reader.Has(count)) break;
				let bytes = Span<uint8>(reader.data.Ptr + reader.at, (int)count);
				reader.at += (int)count;
				if (tag[0] == 'E' && tag[1] == 'X' && tag[2] == 'P' && tag[3] == 'T')
				{
					if (sawSettings || !newSettings.Parse(StringView((char8*)bytes.Ptr, bytes.Length), error)) { reader.ok = false; break; }
					sawSettings = true;
				}
				else
				{
					let chunk = new ImageChunk() { tag = tag };
					chunk.bytes.AddRange(bytes);
					newChunks.Add(chunk);
				}
			}
		}
		if (!reader.ok || reader.at != reader.data.Length)
		{
			error.Append("Image document is malformed.");
			return false;
		}
		exportSettings.CopyFrom(newSettings);
		ClearAndDeleteItems!(unknownChunks);
		unknownChunks.AddRange(newChunks);
		newChunks.Clear();
		width = w; height = h; nextLayerId = nextId;
		guides.Clear(); guides.AddRange(newGuides);
		ClearAndDeleteItems!(layers);
		layers.AddRange(newLayers);
		newLayers.Clear();
		History.Reset();
		DeleteAndNullify!(selection);
		return true;
	}

	static bool ValidFile(StringView path)
	{
		let data = scope List<uint8>();
		if (File.ReadAll(path, data) case .Err) return false;
		let probe = scope ImageDocument();
		return probe.Deserialize(data, scope .());
	}

	/// Interrupted-save recovery (single writer per document). `AtomicFile` leaves at most `<path>.tallow-save-*`
	/// temporaries when a save is killed; the destination is either the previous save or the new one, never a mix.
	/// - destination valid: the interrupted save never committed, so every temporary is discarded;
	/// - destination absent: the newest complete, valid temporary is promoted (a first save killed before rename),
	///   and the rest are discarded;
	/// - destination present but invalid: nothing is touched and the error names it (external damage, not ours).
	/// Returns false only in the last case. `report` lists what happened.
	public static bool RecoverInterruptedSave(StringView path, String report)
	{
		let folder = Path.GetDirectoryPath(path, .. scope .());
		if (folder.IsEmpty) folder.Set(".");
		let prefix = scope String(); Path.GetFileName(path, prefix); prefix.Append(".tallow-save-");
		let temps = scope List<String>();
		defer { ClearAndDeleteItems!(temps); }
		if (Directory.Exists(folder))
			for (let entry in Directory.EnumerateFiles(folder))
			{
				let name = entry.GetFileName(.. scope .());
				if (name.StartsWith(prefix)) temps.Add(entry.GetFilePath(.. new .()));
			}
		if (temps.IsEmpty) return true;
		let exists = File.Exists(path);
		if (exists && !ValidFile(path))
		{
			report.AppendF("{} is damaged and {} interrupted save file(s) sit beside it; nothing was changed.", path, temps.Count);
			return false;
		}
		String promote = null;
		if (!exists)
		{
			DateTime newest = default;
			for (let temp in temps)
				if (ValidFile(temp))
				{
					DateTime time = default;
					if (File.GetLastWriteTimeUtc(temp) case .Ok(let t)) time = t;
					if (promote == null || time > newest) { promote = temp; newest = time; }
				}
			if (promote != null && File.Move(promote, path) case .Ok)
				report.AppendF("Recovered {} from a completed interrupted save.\n", path);
			else
				promote = null;
		}
		for (let temp in temps)
		{
			if ((Object)temp == promote) continue;
			File.Delete(temp).IgnoreError();
			report.AppendF("Discarded interrupted save {}.\n", temp);
		}
		return true;
	}

	/// Runs interrupted-save recovery, then reads the document. On failure the document is unchanged.
	public bool Load(StringView path, String error)
	{
		let report = scope String();
		if (!RecoverInterruptedSave(path, report)) { error.Append(report); return false; }
		if (!report.IsEmpty) Log.Info(report);
		let data = scope List<uint8>();
		if (File.ReadAll(path, data) case .Err)
		{
			error.AppendF("Could not read image document {}.", path);
			return false;
		}
		if (!Deserialize(data, error)) { error.AppendF(" ({})", path); return false; }
		return true;
	}
}

// ---- undo/redo ----

abstract class ImageEdit
{
	public abstract void Undo(ImageDocument document);
	public abstract void Redo(ImageDocument document);
	public abstract int Bytes { get; }
}

class ImagePixelEdit : ImageEdit
{
	public uint32 layerId;
	public ImageRect rect;
	public List<uint8> before = new .() ~ delete _;
	public List<uint8> after = new .() ~ delete _;
	public this(uint32 layerId, ImageRect rect) { this.layerId = layerId; this.rect = rect; }
	public override void Undo(ImageDocument document) => document.Find(layerId).WriteRegion(rect, before);
	public override void Redo(ImageDocument document) => document.Find(layerId).WriteRegion(rect, after);
	public override int Bytes => before.Count + after.Count;
}

class ImageLayerPropertyEdit : ImageEdit
{
	uint32 mLayerId;
	ImageLayerProperties mBefore, mAfter;
	public this(uint32 layerId, ImageLayerProperties before, ImageLayerProperties after) { mLayerId = layerId; mBefore = before; mAfter = after; }
	public override void Undo(ImageDocument document) => document.Find(mLayerId).Properties = mBefore;
	public override void Redo(ImageDocument document) => document.Find(mLayerId).Properties = mAfter;
	public override int Bytes => sizeof(ImageLayerProperties) * 2;
}

class ImageLayerOrderEdit : ImageEdit
{
	int mFrom, mTo;
	public this(int from, int to) { mFrom = from; mTo = to; }
	public static void Move(List<ImageLayer> layers, int from, int to) { let layer = layers[from]; layers.RemoveAt(from); layers.Insert(to, layer); }
	public override void Undo(ImageDocument document) => Move(document.layers, mTo, mFrom);
	public override void Redo(ImageDocument document) => Move(document.layers, mFrom, mTo);
	public override int Bytes => 16;
}

/// Adding or removing a layer moves the layer object itself between the document and this edit (no pixel copy):
/// whichever side does not hold it in `layers` owns it here. With linear history the layer is in exactly the state it
/// had at this step whenever it moves.
class ImageLayerStructureEdit : ImageEdit
{
	ImageLayer mHeld ~ delete _;
	int mIndex;
	bool mAdded;
	int mBytes;
	/// added: `layer` is already in the document. removed: `layer` was taken out and is now owned here.
	public this(ImageLayer layer, int index, bool added)
	{
		mIndex = index; mAdded = added; mBytes = layer.pixels.Count + 64;
		if (!added) mHeld = layer;
	}
	void Insert(ImageDocument document) { document.layers.Insert(mIndex, mHeld); mHeld = null; }
	void Remove(ImageDocument document) { mHeld = document.layers[mIndex]; document.layers.RemoveAt(mIndex); }
	public override void Undo(ImageDocument document) { if (mAdded) Remove(document); else Insert(document); }
	public override void Redo(ImageDocument document) { if (mAdded) Insert(document); else Remove(document); }
	public override int Bytes => mBytes;
}

/// Linear undo/redo with a byte budget: the oldest steps are dropped once the kept steps exceed `BudgetBytes`.
class ImageHistory
{
	List<ImageEdit> mEdits = new .() ~ DeleteContainerAndItems!(_);
	int mCursor;       // edits[0..cursor) are applied
	int mSavedCursor;  // -1 once the saved state is no longer reachable
	int mBytes;
	public int BudgetBytes = 512 * 1024 * 1024;

	public bool CanUndo => mCursor > 0;
	public bool CanRedo => mCursor < mEdits.Count;
	public int UndoCount => mCursor;
	public int RedoCount => mEdits.Count - mCursor;
	public int Bytes => mBytes;
	public bool IsDirty => mCursor != mSavedCursor;

	ImageCompoundEdit mGroup ~ delete _;
	int mGroupDepth;

	/// Collects every edit pushed until the matching `EndGroup` into one undo step (D6b tools that change a layer's
	/// size, its pixels and the selection together). Groups nest; only the outermost one records.
	public void BeginGroup() { if (mGroupDepth++ == 0) mGroup = new .(); }

	public void EndGroup(ImageDocument document)
	{
		Runtime.Assert(mGroupDepth > 0, "image history group is not open");
		if (--mGroupDepth > 0) return;
		let group = mGroup;
		mGroup = null;
		if (group.edits.Count == 0) { delete group; return; }
		if (group.edits.Count == 1) { let only = group.edits.PopBack(); delete group; Push(document, only); return; }
		group.Seal();
		Push(document, group);
	}

	public void Push(ImageDocument document, ImageEdit edit)
	{
		if (mGroup != null) { mGroup.edits.Add(edit); return; }
		DropRedo();
		Pushes++;
		mEdits.Add(edit);
		mBytes += edit.Bytes;
		mCursor++;
		while (mBytes > BudgetBytes && mEdits.Count > 1)
		{
			let oldest = mEdits.PopFront();
			mBytes -= oldest.Bytes;
			delete oldest;
			mCursor--;
			mSavedCursor = mSavedCursor > 0 ? mSavedCursor - 1 : -1;
		}
	}

	/// How many steps were ever recorded, to tell whether a command recorded one (`UndoCount` stays level when the
	/// budget drops an old step for a new one).
	public int64 Pushes { get; private set; }

	public void DropRedo()
	{
		while (mEdits.Count > mCursor)
		{
			let dropped = mEdits.PopBack();
			mBytes -= dropped.Bytes;
			delete dropped;
		}
		if (mSavedCursor > mCursor) mSavedCursor = -1;
	}

	public bool Undo(ImageDocument document)
	{
		Runtime.Assert(mGroup == null, "image history group is still open");
		if (!CanUndo) return false;
		mEdits[--mCursor].Undo(document);
		return true;
	}

	public bool Redo(ImageDocument document)
	{
		Runtime.Assert(mGroup == null, "image history group is still open");
		if (!CanRedo) return false;
		mEdits[mCursor++].Redo(document);
		return true;
	}

	public void MarkSaved() => mSavedCursor = mCursor;

	public void Reset()
	{
		ClearAndDeleteItems!(mEdits);
		mCursor = mSavedCursor = 0;
		mBytes = 0;
	}
}
