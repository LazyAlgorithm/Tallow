using System;
using System.Collections;

namespace Tallow;

/// D8a: tangent-space normal maps as ordinary raster layers. Directions are worked on in one canonical frame (+X right,
/// +Y up in the picture, +Z out of it); only `NormalMap.Encode`/`Decode` know the stored green convention.
/// See docs/2d-suite/evidence/d8/normal-map-core.md.

/// What the green channel stores: +Y pointing up the picture (OpenGL, glTF) or down it (DirectX).
enum NormalYConvention : uint8 { OpenGL, DirectX }
/// Where the height of a pixel comes from.
enum NormalHeightSource : uint8 { Luminance, Red, Alpha }
/// The cross section of an alpha bevel: a straight slope, or a quarter circle (steep at the outline, flat inside).
enum NormalBevelProfile : uint8 { Linear, Round }
/// Whether generated normals replace a layer's or are added on top of them (the slopes of both heights sum).
enum NormalWriteMode : uint8 { Replace, Combine }

struct NormalMapSettings
{
	public const float MaxStrength = 1024;
	public const float MaxBevel = 1024;
	public const float MaxSmooth = 64;

	/// How many pixels tall the full 0..1 height range is: a height step of 1/strength per pixel is a 45 degree slope.
	/// 0 gives a flat map; use `invert` (not a negative value) for dents.
	public float strength = 4;
	public NormalYConvention convention = .OpenGL;
	public NormalHeightSource source = .Luminance;
	/// Dark is high (luminance, red) or the sprite is pressed in (alpha).
	public bool invert;
	/// Alpha source only: round off the sprite's outline over this many pixels, measured from the nearest pixel with
	/// alpha below 128. 0 uses the alpha value itself as the height.
	public float bevel;
	public NormalBevelProfile profile = .Linear;
	/// Gaussian sigma in pixels applied to the height before slopes are taken (0 = none).
	public float smooth;
	/// Sample across the edges as a tiling texture does; otherwise edge pixels repeat (and, for a bevel, everything
	/// off the picture counts as transparent).
	public bool wrap;

	public bool Validate(String error)
	{
		// Written so that NaN fails.
		if (!(strength >= 0 && strength <= MaxStrength)) { error.AppendF("Normal strength must be 0 to {}.", MaxStrength); return false; }
		if (!(bevel >= 0 && bevel <= MaxBevel)) { error.AppendF("Bevel width must be 0 to {} pixels.", MaxBevel); return false; }
		if (!(smooth >= 0 && smooth <= MaxSmooth)) { error.AppendF("Height smoothing must be 0 to {} pixels.", MaxSmooth); return false; }
		return true;
	}
}

enum NormalConventionGuess : uint8 { Unknown, OpenGL, DirectX }

/// What `NormalMap.Inspect` found in the pixels with non-zero alpha.
struct NormalMapReport
{
	public int pixels;
	/// Pixels whose stored vector is more than 0.05 away from unit length (not a normal, or blended without
	/// renormalizing).
	public int denormalized;
	/// Pixels pointing into the surface (blue below 128).
	public int backFacing;
	public float maxLengthError;
	/// The green convention under which the slopes belong to one height field; Unknown for flat or one-directional maps
	/// and for maps that fit neither clearly.
	public NormalConventionGuess convention;

	public bool IsValid => pixels > 0 && denormalized == 0 && backFacing == 0;
}

static class NormalMap
{
	public static Vector3 Flat => .(0, 0, 1);

	public static void Encode(Vector3 normal, NormalYConvention convention, uint8* outPixel)
	{
		outPixel[0] = Channel(normal.x);
		outPixel[1] = Channel(convention == .OpenGL ? normal.y : -normal.y);
		outPixel[2] = Channel(normal.z);
	}

	static uint8 Channel(float value) => (uint8)Math.Clamp((int32)((value * 0.5f + 0.5f) * 255 + 0.5f), 0, 255);

	/// The unit direction a pixel stores; flat for a pixel that stores (almost) no direction.
	public static Vector3 Decode(uint8* pixel, NormalYConvention convention)
	{
		var v = Raw(pixel);
		if (convention == .DirectX) v.y = -v.y;
		return Normalize(v);
	}

	static Vector3 Raw(uint8* pixel) => .(pixel[0] / 127.5f - 1, pixel[1] / 127.5f - 1, pixel[2] / 127.5f - 1);

	public static Vector3 Normalize(Vector3 v)
	{
		let length = v.Length;
		return length > 0.0001f ? .(v.x / length, v.y / length, v.z / length) : Flat;
	}

	/// Adds the height field behind `detail` to the one behind `base`: their slopes sum.
	public static Vector3 Combine(Vector3 baseNormal, Vector3 detail)
	{
		let bz = Math.Max(baseNormal.z, 0.001f), dz = Math.Max(detail.z, 0.001f);
		return Normalize(.(baseNormal.x / bz + detail.x / dz, baseNormal.y / bz + detail.y / dz, 1));
	}

	static int32 Index(int32 i, int32 count, bool wrap) =>
		wrap ? ((i % count) + count) % count : Math.Clamp(i, 0, count - 1);

	/// The height (0..1) of every pixel of straight-alpha RGBA8, after bevel, inversion and smoothing. Transparent
	/// pixels are at height 0 (luminance and red are scaled by alpha), so a sprite's colour under alpha 0 is ignored.
	public static void HeightField(Span<uint8> rgba, int32 width, int32 height, NormalMapSettings settings, List<float> outHeight)
	{
		let count = width * height;
		outHeight.Count = count;
		if (settings.source == .Alpha && settings.bevel > 0)
			Bevel(rgba, width, height, settings, outHeight);
		else
			for (int i < count)
			{
				let p = rgba.Ptr + i * 4;
				let alpha = p[3] / 255.0f;
				float h;
				switch (settings.source)
				{
				case .Alpha: h = alpha;
				case .Red: h = (settings.invert ? 255 - p[0] : p[0]) / 255.0f * alpha;
				default:
					let luminance = (0.2126f * p[0] + 0.7152f * p[1] + 0.0722f * p[2]) / 255.0f;
					h = (settings.invert ? 1 - luminance : luminance) * alpha;
				}
				outHeight[i] = h;
			}
		if (settings.source == .Alpha && settings.invert)
			for (int i < count) outHeight[i] = 1 - outHeight[i];
		if (settings.smooth > 0)
			Gaussian(outHeight.Ptr, width, height, 1, settings.smooth, settings.wrap);
	}

	/// Height from the Euclidean distance to the nearest outside (alpha below 128) pixel centre.
	static void Bevel(Span<uint8> rgba, int32 width, int32 height, NormalMapSettings settings, List<float> outHeight)
	{
		// Distances past the bevel width do not matter, so a margin that wide holds everything the edges can see.
		let pad = (int32)Math.Ceiling(settings.bevel) + 1;
		let w = width + pad * 2, h = height + pad * 2;
		const double Far = 1e12;
		let field = scope List<double>();
		field.Count = w * h;
		for (int32 y < h)
			for (int32 x < w)
			{
				var sx = x - pad, sy = y - pad;
				if (settings.wrap) { sx = Index(sx, width, true); sy = Index(sy, height, true); }
				let inside = sx >= 0 && sy >= 0 && sx < width && sy < height && rgba[(sy * width + sx) * 4 + 3] >= 128;
				field[y * w + x] = inside ? Far : 0;
			}
		let side = Math.Max(w, h);
		let line = scope List<double>(); line.Count = side;
		let result = scope List<double>(); result.Count = side;
		let sites = scope List<int32>(); sites.Count = side;
		let bounds = scope List<double>(); bounds.Count = side + 1;
		for (int32 x < w)
		{
			for (int32 y < h) line[y] = field[y * w + x];
			DistanceLine(line, h, result, sites, bounds);
			for (int32 y < h) field[y * w + x] = result[y];
		}
		for (int32 y < h)
		{
			for (int32 x < w) line[x] = field[y * w + x];
			DistanceLine(line, w, result, sites, bounds);
			for (int32 x < w) field[y * w + x] = result[x];
		}
		for (int32 y < height)
			for (int32 x < width)
			{
				let squared = field[(y + pad) * w + x + pad];
				var t = 0.0f;
				// The outline lies half a pixel from the nearest outside centre.
				if (squared > 0) t = Math.Clamp(((float)Math.Sqrt(squared) - 0.5f) / settings.bevel, 0, 1);
				if (settings.profile == .Round) t = Math.Sqrt(Math.Max(0, 1 - (1 - t) * (1 - t)));
				outHeight[y * width + x] = t;
			}
	}

	/// One pass of the exact squared distance transform (Felzenszwalb and Huttenlocher).
	static void DistanceLine(List<double> f, int32 n, List<double> outD, List<int32> v, List<double> z)
	{
		int32 k = 0;
		v[0] = 0;
		z[0] = -1e30; z[1] = 1e30;
		for (int32 q = 1; q < n; q++)
		{
			double s;
			while (true)
			{
				let p = v[k];
				s = ((f[q] + (double)q * q) - (f[p] + (double)p * p)) / (2.0 * (q - p));
				if (s > z[k]) break;
				k--;
			}
			k++;
			v[k] = q; z[k] = s; z[k + 1] = 1e30;
		}
		k = 0;
		for (int32 q < n)
		{
			while (z[k + 1] < q) k++;
			let d = (double)(q - v[k]);
			outD[q] = d * d + f[v[k]];
		}
	}

	/// Separable Gaussian blur of `channels` interleaved floats per pixel, in place.
	public static void Gaussian(float* values, int32 width, int32 height, int32 channels, float sigma, bool wrap)
	{
		let radius = (int32)Math.Ceiling(sigma * 3);
		if (radius <= 0) return;
		let kernel = scope List<float>();
		float total = 0;
		for (int32 i = -radius; i <= radius; i++)
		{
			let weight = (float)Math.Exp(-(double)i * i / (2.0 * sigma * sigma));
			kernel.Add(weight);
			total += weight;
		}
		for (int i < kernel.Count) kernel[i] /= total;
		let line = scope List<float>();
		line.Count = Math.Max(width, height) * channels;
		for (int32 pass < 2)
		{
			let length = pass == 0 ? width : height, lines = pass == 0 ? height : width;
			let step = pass == 0 ? channels : width * channels, stride = pass == 0 ? width * channels : channels;
			for (int32 l < lines)
			{
				let start = values + l * stride;
				for (int32 i < length)
					for (int32 c < channels) line[i * channels + c] = start[i * step + c];
				for (int32 i < length)
					for (int32 c < channels)
					{
						float sum = 0;
						for (int32 k = -radius; k <= radius; k++)
							sum += line[Index(i + k, length, wrap) * channels + c] * kernel[k + radius];
						start[i * step + c] = sum;
					}
			}
		}
	}

	/// The normal of one pixel of a height field (row 0 at the top), from Sobel slopes: exact on a linear ramp.
	public static Vector3 FromHeight(Span<float> heights, int32 width, int32 height, int32 x, int32 y, float strength, bool wrap)
	{
		let left = Index(x - 1, width, wrap), right = Index(x + 1, width, wrap);
		let above = Index(y - 1, height, wrap) * width, below = Index(y + 1, height, wrap) * width, row = y * width;
		let sumRight = heights[above + right] + 2 * heights[row + right] + heights[below + right];
		let sumLeft = heights[above + left] + 2 * heights[row + left] + heights[below + left];
		let bottom = heights[below + left] + 2 * heights[below + x] + heights[below + right];
		let top = heights[above + left] + 2 * heights[above + x] + heights[above + right];
		let dx = (sumRight - sumLeft) / 8, dDown = (bottom - top) / 8;
		// A surface rising to the right leans left; one rising down the picture leans up it.
		return Normalize(.(-strength * dx, strength * dDown, 1));
	}

	/// A whole normal map (opaque RGBA8, same size) from straight-alpha RGBA8. Pixels whose source alpha is 0 are flat,
	/// except for an alpha source, where the outline's slope reaches them.
	public static bool Generate(Span<uint8> rgba, int32 width, int32 height, NormalMapSettings settings, List<uint8> outRgba, String error)
	{
		if (width <= 0 || height <= 0 || rgba.Length != width * height * 4) { error.Append("The height source has no pixels."); return false; }
		if (!settings.Validate(error)) return false;
		let heights = scope List<float>();
		HeightField(rgba, width, height, settings, heights);
		outRgba.Count = width * height * 4;
		for (int32 y < height)
			for (int32 x < width)
			{
				let at = y * width + x;
				var normal = Flat;
				if (settings.source == .Alpha || rgba[at * 4 + 3] != 0)
					normal = FromHeight(heights, width, height, x, y, settings.strength, settings.wrap);
				let p = outRgba.Ptr + at * 4;
				Encode(normal, settings.convention, p);
				p[3] = 255;
			}
		return true;
	}

	/// Checks stored vectors and, from how the slopes vary, which green convention they follow: slopes taken from one
	/// height field satisfy d(slope x)/d(down) = -d(slope up)/d(right), which a flipped green channel breaks.
	public static NormalMapReport Inspect(Span<uint8> rgba, int32 width, int32 height)
	{
		var report = NormalMapReport();
		if (width <= 0 || height <= 0 || rgba.Length != width * height * 4) return report;
		for (int i < width * height)
		{
			let p = rgba.Ptr + i * 4;
			if (p[3] == 0) continue;
			report.pixels++;
			let error = Math.Abs(Raw(p).Length - 1);
			report.maxLengthError = Math.Max(report.maxLengthError, error);
			if (error > 0.05f) report.denormalized++;
			if (p[2] < 128) report.backFacing++;
		}
		// The stored slopes (x and green over z) of a pixel; false where there is no usable normal.
		bool Slopes(int32 x, int32 y, out float sx, out float sy)
		{
			sx = sy = 0;
			let p = rgba.Ptr + (y * width + x) * 4;
			if (p[3] == 0) return false;
			let v = Raw(p);
			if (v.z < 0.1f) return false;
			sx = v.x / v.z; sy = v.y / v.z;
			return true;
		}
		double openGL = 0, directX = 0;
		for (int32 y = 1; y < height - 1; y++)
			for (int32 x = 1; x < width - 1; x++)
			{
				float leftY = 0, rightY = 0, topX = 0, bottomX = 0;
				if (!Slopes(x - 1, y, ?, out leftY) || !Slopes(x + 1, y, ?, out rightY) ||
					!Slopes(x, y - 1, out topX, ?) || !Slopes(x, y + 1, out bottomX, ?))
					continue;
				let xDown = (double)(bottomX - topX), yRight = (double)(rightY - leftY);
				openGL += (xDown + yRight) * (xDown + yRight);
				directX += (xDown - yRight) * (xDown - yRight);
			}
		// One must explain the slopes at least twice as well as the other.
		if (openGL < directX * 0.5) report.convention = .OpenGL;
		else if (directX < openGL * 0.5) report.convention = .DirectX;
		return report;
	}
}

extension ImageDocument
{
	/// A raster layer's pixels placed on a transparent canvas-sized buffer.
	void CanvasPixels(ImageLayer layer, List<uint8> outRgba)
	{
		outRgba.Count = width * height * 4;
		Internal.MemSet(outRgba.Ptr, 0, outRgba.Count);
		let area = layer.Bounds.Intersect(CanvasRect);
		for (int32 y = area.y; y < area.y + area.height; y++)
			Internal.MemCpy(outRgba.Ptr + (y * width + area.x) * 4,
				layer.pixels.Ptr + ((y - layer.y) * layer.width + area.x - layer.x) * 4, area.width * 4);
	}

	/// Moves the normals of `target` inside `rect` towards `wanted(canvasX, canvasY, current)` by
	/// `coverage` times the selection, as one undo step. A transparent pixel counts as flat and becomes opaque. The
	/// callback returns false to leave a pixel alone. A change to the picture the export shows records its texture
	/// kind and green convention in the export settings, in the same step (NoteNormalExport).
	void EditNormals(ImageLayer target, ImageRect rect, Span<float> coverage, NormalYConvention convention,
		delegate bool(int32 x, int32 y, Vector3 current, out Vector3 normal) wanted)
	{
		History.BeginGroup();
		defer History.EndGroup(this);
		let area = rect.Intersect(CanvasRect);
		if (area.IsEmpty) return;
		GrowLayer(target, area);
		let local = BeginPixelEdit(target, area);
		bool changed = false;
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let cx = lx + target.x, cy = ly + target.y;
				var c = SelectionAt(cx, cy);
				if (!coverage.IsEmpty) c *= coverage[(cy - rect.y) * rect.width + (cx - rect.x)];
				if (c <= 0) continue;
				let p = target.pixels.Ptr + (ly * target.width + lx) * 4;
				let current = p[3] == 0 ? NormalMap.Flat : NormalMap.Decode(p, convention);
				Vector3 normal;
				if (!wanted(cx, cy, current, out normal)) continue;
				if (c < 1)
					normal = NormalMap.Normalize(.(current.x + (normal.x - current.x) * c, current.y + (normal.y - current.y) * c,
						current.z + (normal.z - current.z) * c));
				let before = *(uint32*)p;
				NormalMap.Encode(normal, convention, p);
				p[3] = 255;
				changed |= *(uint32*)p != before;
			}
		EndPixelEdit();
		if (changed) NoteNormalExport(target, convention);
	}

	/// When `layer` is the topmost visible layer, the exported picture is its normal map: the export settings then say
	/// `textureKind = normal` and the green convention written. Nothing is recorded when they already do.
	void NoteNormalExport(ImageLayer layer, NormalYConvention convention)
	{
		for (int i = layers.Count - 1; i >= 0; i--)
		{
			let top = layers[i];
			if (!top.visible || top.opacity <= 0) continue;
			if (top != layer) return;
			let settings = scope ImageExportSettings();
			settings.CopyFrom(exportSettings);
			settings.texture.Content = .Normal;
			settings.texture.NormalY = convention;
			SetExportSettings(settings);
			return;
		}
	}

	/// Writes the normal map of `source` (a raster layer, read before anything changes, so it may be `target`) into
	/// `target` over the selection or the whole canvas. One undo step.
	public bool GenerateNormalMap(ImageLayer target, ImageLayer source, NormalMapSettings settings, String error,
		NormalWriteMode mode = .Replace)
	{
		if (target == null || target.kind != .Raster) { error.Append("Normals are written to a raster layer."); return false; }
		if (source == null || source.kind != .Raster) { error.Append("The height source must be a raster layer."); return false; }
		let pixels = scope List<uint8>();
		CanvasPixels(source, pixels);
		let normals = scope List<uint8>();
		if (!NormalMap.Generate(pixels, width, height, settings, normals, error)) return false;
		let rect = SelectionBounds();
		EditNormals(target, rect, default, settings.convention, scope [&] (x, y, current, normal) =>
			{
				let p = normals.Ptr + (y * width + x) * 4;
				normal = NormalMap.Decode(p, settings.convention);
				if (mode == .Combine)
				{
					// A flat detail pixel leaves the stored normal byte for byte.
					if (p[0] == 128 && p[1] == 128 && p[2] == 255) return false;
					normal = NormalMap.Combine(current, normal);
				}
				return true;
			});
		return true;
	}

	/// A new canvas-sized normal-map layer on top, generated from `source` or (null) from the visible composite. The
	/// selection is not applied: the whole layer is written. One undo step; null (with `error`) records nothing.
	public ImageLayer AddNormalMapLayer(ImageLayer source, NormalMapSettings settings, StringView name, String error)
	{
		if (source != null && source.kind != .Raster) { error.Append("The height source must be a raster layer."); return null; }
		let pixels = scope List<uint8>();
		if (source == null)
		{
			if (!CompositeScaled(pixels, width, height, error)) return null;
		}
		else
			CanvasPixels(source, pixels);
		let normals = scope List<uint8>();
		if (!NormalMap.Generate(pixels, width, height, settings, normals, error)) return null;
		History.BeginGroup();
		defer History.EndGroup(this);
		let layer = AddRasterLayer(name);
		BeginPixelEdit(layer, CanvasRect);
		layer.WriteRegion(CanvasRect, normals);
		EndPixelEdit();
		NoteNormalExport(layer, settings.convention);
		return layer;
	}

	/// Paints one direction (canonical frame: +Y up, +Z out; `NormalMap.Flat` flattens) with the brush. False for a
	/// vector layer or a direction that is zero, not finite or pointing into the surface.
	public bool NormalBrushStroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush, Vector3 direction,
		NormalYConvention convention)
	{
		let length = direction.Length;
		if (layer == null || layer.kind != .Raster || !(length > 0.0001f && length < 1e6f) || !(direction.z >= 0)) return false;
		let coverage = scope List<float>();
		if (!StrokeCoverage(points, brush, let rect, coverage)) return true;
		let unit = NormalMap.Normalize(direction);
		EditNormals(layer, rect, coverage, convention, scope [&] (x, y, current, normal) =>
			{
				normal = unit;
				return true;
			});
		return true;
	}

	/// Raises (positive `depth`) or dents (negative) the surface along the stroke and adds that relief to the normals
	/// already there. `depth` is the relief's height in pixels; `brush.hardness` shapes its sides and `brush.opacity`
	/// scales it.
	public bool NormalEmbossStroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush, float depth,
		NormalYConvention convention)
	{
		if (layer == null || layer.kind != .Raster || !(Math.Abs(depth) <= NormalMapSettings.MaxStrength)) return false;
		var shape = brush;
		shape.opacity = 1;
		let relief = scope List<float>();
		if (depth == 0 || brush.opacity <= 0) return true;
		if (!StrokeCoverage(points, shape, let rect, relief)) return true;
		// Smoothstep rounds the top and the foot of the relief.
		for (int i < relief.Count) relief[i] = relief[i] * relief[i] * (3 - 2 * relief[i]);
		let strength = depth * Math.Min(brush.opacity, 1);
		EditNormals(layer, rect, default, convention, scope [&] (x, y, current, normal) =>
			{
				let detail = NormalMap.FromHeight(relief, rect.width, rect.height, x - rect.x, y - rect.y, strength, false);
				normal = NormalMap.Combine(current, detail);
				return detail.x != 0 || detail.y != 0;
			});
		return true;
	}

	/// Softens the normals under the brush with a Gaussian of `sigma` pixels, keeping them unit length.
	public bool NormalBlurStroke(ImageLayer layer, Span<ImagePoint> points, ImageBrush brush, float sigma, bool wrap = false)
	{
		if (layer == null || layer.kind != .Raster || !(sigma > 0 && sigma <= NormalMapSettings.MaxSmooth)) return false;
		let coverage = scope List<float>();
		if (StrokeCoverage(points, brush, let rect, coverage))
			BlurRect(layer, rect, coverage, sigma, wrap);
		return true;
	}

	/// Blurs the selected normals (or the whole canvas). `wrap` samples across the canvas edges for tiling maps.
	public bool BlurNormals(ImageLayer layer, float sigma, bool wrap = false)
	{
		if (layer == null || layer.kind != .Raster || !(sigma > 0 && sigma <= NormalMapSettings.MaxSmooth)) return false;
		let rect = SelectionBounds().Intersect(layer.Bounds);
		if (!rect.IsEmpty)
			BlurRect(layer, rect, default, sigma, wrap);
		return true;
	}

	/// Blur never grows the layer and leaves transparent pixels alone; they do not contribute to their neighbours.
	void BlurRect(ImageLayer layer, ImageRect rect, Span<float> coverage, float sigma, bool wrap)
	{
		let area = rect.Intersect(layer.Bounds).Intersect(CanvasRect);
		if (area.IsEmpty) return;
		// Only what the kernel can reach is gathered; a wrapping blur that crosses an edge reads the far side through
		// canvas coordinates.
		let pad = (int32)Math.Ceiling(sigma * 3);
		let w = area.width + pad * 2, h = area.height + pad * 2;
		// x, y, z weighted by presence, then the presence itself. The green channel blurs the same in both conventions.
		let field = scope List<float>();
		field.Count = w * h * 4;
		for (int32 gy < h)
			for (int32 gx < w)
			{
				var cx = area.x - pad + gx, cy = area.y - pad + gy;
				if (wrap) { cx = ((cx % width) + width) % width; cy = ((cy % height) + height) % height; }
				let f = field.Ptr + (gy * w + gx) * 4;
				f[0] = f[1] = f[2] = f[3] = 0;
				if (!CanvasRect.Contains(cx, cy) || !layer.Bounds.Contains(cx, cy)) continue;
				let p = layer.pixels.Ptr + ((cy - layer.y) * layer.width + cx - layer.x) * 4;
				if (p[3] == 0) continue;
				let n = NormalMap.Decode(p, .OpenGL);
				f[0] = n.x; f[1] = n.y; f[2] = n.z; f[3] = 1;
			}
		// The gathered window has its own margin, so its border clamping never reaches the pixels written below.
		NormalMap.Gaussian(field.Ptr, w, h, 4, sigma, false);
		let local = BeginPixelEdit(layer, area);
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let cx = lx + layer.x, cy = ly + layer.y;
				var c = SelectionAt(cx, cy);
				if (!coverage.IsEmpty) c *= coverage[(cy - rect.y) * rect.width + (cx - rect.x)];
				let p = layer.pixels.Ptr + (ly * layer.width + lx) * 4;
				if (c <= 0 || p[3] == 0) continue;
				let f = field.Ptr + ((cy - area.y + pad) * w + cx - area.x + pad) * 4;
				let current = NormalMap.Decode(p, .OpenGL);
				let blurred = NormalMap.Normalize(.(f[0] / f[3], f[1] / f[3], f[2] / f[3]));
				let n = NormalMap.Normalize(.(current.x + (blurred.x - current.x) * c, current.y + (blurred.y - current.y) * c,
					current.z + (blurred.z - current.z) * c));
				NormalMap.Encode(n, .OpenGL, p);
			}
		EndPixelEdit();
	}

	/// Makes the selected opaque pixels valid normals again (after colour tools or blending): unit length, and any
	/// pointing into the surface laid flat against it.
	public bool RenormalizeNormals(ImageLayer layer)
	{
		if (layer == null || layer.kind != .Raster) return false;
		let local = BeginPixelEdit(layer, SelectionBounds().Intersect(layer.Bounds));
		for (int32 ly = local.y; ly < local.y + local.height; ly++)
			for (int32 lx = local.x; lx < local.x + local.width; lx++)
			{
				let p = layer.pixels.Ptr + (ly * layer.width + lx) * 4;
				if (p[3] == 0 || SelectionAt(lx + layer.x, ly + layer.y) < 0.5f) continue;
				var n = NormalMap.Decode(p, .OpenGL);
				if (p[2] < 128) n = NormalMap.Normalize(.(n.x, n.y, 0.004f));
				NormalMap.Encode(n, .OpenGL, p);
			}
		EndPixelEdit();
		return true;
	}

	/// Converts a whole normal layer between the OpenGL and DirectX conventions (255 - green; doing it twice restores
	/// every byte). The selection is ignored: a map must not mix conventions. A stated `normalY` follows the flip of
	/// the exported layer: the convention its slopes show, or the other one when they do not tell.
	public bool FlipNormalGreen(ImageLayer layer)
	{
		if (layer == null || layer.kind != .Raster) return false;
		History.BeginGroup();
		defer History.EndGroup(this);
		let local = BeginPixelEdit(layer, layer.Bounds);
		for (int i = 0; i < local.width * local.height; i++)
			layer.pixels[i * 4 + 1] = (uint8)(255 - layer.pixels[i * 4 + 1]);
		EndPixelEdit();
		if (let stated = exportSettings.texture.NormalY)
		{
			NormalYConvention flipped = .OpenGL;
			let seen = InspectNormals(layer).convention;
			if (seen == .DirectX || (seen == .Unknown && stated == .OpenGL)) flipped = .DirectX;
			NoteNormalExport(layer, flipped);
		}
		return true;
	}

	/// `NormalMap.Inspect` of a raster layer's own pixels.
	public NormalMapReport InspectNormals(ImageLayer layer) =>
		layer == null || layer.kind != .Raster ? default : NormalMap.Inspect(layer.pixels, layer.width, layer.height);
}
