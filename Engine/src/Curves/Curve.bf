using System;
using System.Collections;

namespace Tallow;

/// One point a curve goes through.
struct CurvePoint
{
	public Vector3 position;
	/// Which way and how far the curve leaves the point, as the handle in the Scene view (it arrives along the same line
	/// from the other side). Zero: worked out from the points either side.
	public Vector3 handle;
	/// Degrees it leans over to its right.
	public float roll;
	/// How wide it is here, as a multiple.
	public float width = 1;
	/// A sharp corner, instead of curving through.
	public bool corner;

	public this() { this = default; width = 1; }
	public this(Vector3 position)
	{
		this = default;
		this.position = position;
		width = 1;
	}
}

/// A place along a curve: where it is, which way it goes and which way is up there.
[CRepr]
struct CurveSample
{
	public Vector3 position;
	public Vector3 forward;
	public Vector3 up;
	/// Metres from the start, along the curve.
	public float distance;
	public float width;
	/// How much wider a mesh has to be here to keep its width round a sharp corner.
	public float miter;

	public Vector3 Right => Vector3.Cross(up, forward);
}

/// Curves worked out as samples close together, and meshes run along them. Everything that has a curve goes through
/// here: the Curve Path component, and C#'s Curve (CSharpCurves).
static class CurveMath
{
	public const int MaxSamples = 20000;

	/// The curve through the points, sampled at least every `spacing` metres and closer in short bends. Upright keeps
	/// its up as near to straight up as it can (roads); otherwise it turns as little as possible (loops, pipes).
	public static void Sample(Span<CurvePoint> points, bool closed, bool upright, float spacing, List<CurveSample> samples)
	{
		samples.Clear();
		let count = points.Length;
		if (count == 0)
			return;
		if (count == 1)
		{
			samples.Add(.() { position = points[0].position, forward = .Forward, up = .Up, width = points[0].width, miter = 1 });
			return;
		}
		let loop = closed && count > 2;
		let pieces = loop ? count : count - 1;
		Vector3 Leaving(int i) => Handle(points, loop, upright, i, 1);
		Vector3 Arriving(int i) => Handle(points, loop, upright, i, -1);
		float rough = 0;
		for (int i < pieces)
			rough += Rough(points[i].position, points[i].position + Leaving(i), points[(i + 1) % count].position + Arriving((i + 1) % count), points[(i + 1) % count].position);
		let step = Math.Max(Math.Max(spacing, 0.01f), rough / (MaxSamples / 2));
		let rolls = scope List<float>();
		for (int i < pieces)
		{
			let a = points[i], b = points[(i + 1) % count];
			let p0 = a.position, p3 = b.position;
			let p1 = p0 + Leaving(i), p2 = p3 + Arriving((i + 1) % count);
			let length = Rough(p0, p1, p2, p3);
			let straight = (p3 - p0).Length > length * 0.99999f;
			let most = Math.Max((MaxSamples / 2) / pieces, 1);
			let steps = Math.Clamp((int)Math.Ceiling(length / step), straight ? 1 : Math.Min(8, most), Math.Max(most, (int)Math.Ceiling(length / step)));
			for (int s < steps)
			{
				let t = (float)s / steps;
				Add(p0, p1, p2, p3, t, a, b);
			}
			if (i == pieces - 1)
				Add(p0, p1, p2, p3, 1, a, b);
		}
		void Add(Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, float t, CurvePoint a, CurvePoint b)
		{
			let u = 1 - t;
			CurveSample sample = default;
			sample.position = p0 * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + p3 * (t * t * t);
			var way = (p1 - p0) * (u * u) + (p2 - p1) * (2 * u * t) + (p3 - p2) * (t * t);
			if (way.LengthSquared < 1e-10f)
				way = p3 - p0;
			sample.forward = way.LengthSquared > 1e-12f ? way.Normalized : (samples.IsEmpty ? Vector3.Forward : samples.Back.forward);
			let ease = t * t * (3 - 2 * t);
			sample.width = Mathf.Lerp(a.width, b.width, ease);
			sample.miter = 1;
			sample.distance = samples.IsEmpty ? 0 : samples.Back.distance + (sample.position - samples.Back.position).Length;
			// A corner: the way halfway between coming and going, widened to match.
			if (t == 0 && !samples.IsEmpty)
				Corner(ref sample, samples.Back.position);
			samples.Add(sample);
			rolls.Add(Mathf.Lerp(a.roll, b.roll, ease));
		}
		if (loop)
		{
			// The seam is a point like the others.
			var start = samples[0];
			Corner(ref start, samples[samples.Count - 2].position);
			samples[0].forward = start.forward;
			samples[0].miter = start.miter;
			samples.Back.forward = start.forward;
			samples.Back.miter = start.miter;
		}
		Stand(samples, upright, loop);
		for (int i < samples.Count)
		{
			if (rolls[i] != 0)
				samples[i].up = Quaternion.AngleAxis(-rolls[i], samples[i].forward) * samples[i].up;
		}
	}

	static void Corner(ref CurveSample sample, Vector3 before)
	{
		let arriving = sample.position - before;
		if (arriving.LengthSquared < 1e-12f)
			return;
		let cosine = Vector3.Dot(arriving.Normalized, sample.forward);
		// Bends this slight are just the curve, one step to the next.
		if (cosine > 0.95f || cosine < -0.99f)
			return;
		sample.forward = (arriving.Normalized + sample.forward).Normalized;
		sample.miter = Math.Min(1 / Math.Sqrt((1 + cosine) * 0.5f), 3);
	}

	/// Gives each sample its up.
	static void Stand(List<CurveSample> samples, bool upright, bool loop)
	{
		var up = Vector3.Up;
		for (int i < samples.Count)
		{
			let forward = samples[i].forward;
			var side = upright ? Vector3.Up - forward * forward.y : up - forward * Vector3.Dot(up, forward);
			// Straight up or down there is no upright: it carries on from the last one.
			if (side.LengthSquared < 0.0025f)
			{
				side = up - forward * Vector3.Dot(up, forward);
				if (side.LengthSquared < 1e-6f)
					side = Vector3.Cross(forward, Math.Abs(forward.x) < 0.9f ? Vector3(1, 0, 0) : Vector3(0, 0, 1));
			}
			up = side.Normalized;
			samples[i].up = up;
		}
		if (upright || !loop)
			return;
		// Round a loop it comes back turned: the difference is spread over the whole length.
		let first = samples[0];
		let last = samples.Back;
		let twist = Math.Atan2(Vector3.Dot(Vector3.Cross(last.up, first.up), first.forward), Vector3.Dot(last.up, first.up)) * 180 / Mathf.PI;
		for (int i < samples.Count)
			samples[i].up = Quaternion.AngleAxis(twist * samples[i].distance / Math.Max(last.distance, 1e-6f), samples[i].forward) * samples[i].up;
	}

	static float Rough(Vector3 a, Vector3 b, Vector3 c, Vector3 d)
	{
		float length = 0;
		var last = a;
		for (int i = 1; i <= 16; i++)
		{
			let t = i / 16.0f, u = 1 - t;
			let p = a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t);
			length += (p - last).Length;
			last = p;
		}
		return length;
	}

	/// The control point on one side of a point (1 leaving, -1 arriving), relative to it.
	/// Upright curves climb without overshooting: a road level between two points does not dip before the next hill.
	static Vector3 Handle(Span<CurvePoint> points, bool loop, bool upright, int i, int side)
	{
		let count = points.Length;
		let p = points[i];
		if (p.handle != .Zero && !p.corner)
			return p.handle * side;
		Vector3? Other(int way)
		{
			let at = i + way;
			if (loop)
				return points[(at + count) % count].position;
			return at >= 0 && at < count ? points[at].position : null;
		}
		let there = Other(side), behind = Other(-side);
		if (!there.HasValue)
			return .Zero;
		let toward = there.Value - p.position;
		if (p.corner || !behind.HasValue)
			return toward / 3;
		// Along the line between the neighbours, as long as its own side has room for.
		let along = there.Value - behind.Value;
		if (along.LengthSquared < 1e-12f)
			return toward / 3;
		var way = along.Normalized;
		if (upright)
		{
			// Both sides share one slope (or there would be a kink), three times the gentler side's at most.
			let ahead = toward.y / Math.Max(toward.Length, 1e-6f);
			let back = (p.position.y - behind.Value.y) / Math.Max((p.position - behind.Value).Length, 1e-6f);
			let most = (ahead * back <= 0) ? 0 : 3 * Math.Min(Math.Abs(ahead), Math.Abs(back));
			way.y = Math.Clamp(way.y, -most, most);
		}
		return way * (toward.Length / 3);
	}

	/// The place a distance along, between the two samples round it. A loop goes round again; an open curve stops at its
	/// ends.
	public static CurveSample At(List<CurveSample> samples, bool loop, float distance)
	{
		if (samples.IsEmpty)
			return .() { forward = .Forward, up = .Up, width = 1, miter = 1 };
		let total = samples.Back.distance;
		var d = distance;
		if (loop && total > 0)
			d -= Math.Floor(d / total) * total;
		if (!(d > 0) || samples.Count == 1)
			return samples[0];
		if (d >= total)
			return samples.Back;
		int low = 0, high = samples.Count - 1;
		while (high - low > 1)
		{
			let middle = (low + high) / 2;
			if (samples[middle].distance <= d)
				low = middle;
			else
				high = middle;
		}
		let a = samples[low], b = samples[high];
		let t = b.distance > a.distance ? (d - a.distance) / (b.distance - a.distance) : 0;
		CurveSample result = default;
		result.position = Vector3.Lerp(a.position, b.position, t);
		result.forward = Vector3.Lerp(a.forward, b.forward, t).Normalized;
		let up = Vector3.Lerp(a.up, b.up, t);
		result.up = (up - result.forward * Vector3.Dot(up, result.forward)).Normalized;
		result.distance = d;
		result.width = Mathf.Lerp(a.width, b.width, t);
		result.miter = 1;
		return result;
	}

	/// How far along the curve the place nearest a point is.
	public static float Nearest(List<CurveSample> samples, Vector3 point)
	{
		float best = float.MaxValue, at = 0;
		for (int i = 0; i + 1 < samples.Count; i++)
		{
			let a = samples[i], way = samples[i + 1].position - a.position;
			let length = way.LengthSquared;
			let t = length > 1e-12f ? Mathf.Clamp01(Vector3.Dot(point - a.position, way) / length) : 0;
			let away = (a.position + way * t - point).LengthSquared;
			if (away < best)
			{
				best = away;
				at = Mathf.Lerp(a.distance, samples[i + 1].distance, t);
			}
		}
		return at;
	}

	/// The samples a mesh is built from: those so near a sharp corner that the inside of the bend would fold back over
	/// itself are left out.
	static void WithoutFolds(List<CurveSample> all, Span<Vector2> outline, List<CurveSample> kept)
	{
		float half = 0;
		for (let p in outline)
			half = Math.Max(half, Math.Abs(p.x));
		for (int i < all.Count)
		{
			let sample = all[i];
			bool folds = false;
			if (i > 0 && i < all.Count - 1 && sample.miter == 1)
			{
				bool Near(int way)
				{
					for (int j = i + way; j >= 0 && j < all.Count; j += way)
					{
						let away = Math.Abs(all[j].distance - sample.distance);
						// The furthest a corner reaches: three times the half width (Corner's limit).
						if (away > half * all[j].width * 3)
							return false;
						if (all[j].miter > 1)
							return away <= half * all[j].width * Math.Sqrt(all[j].miter * all[j].miter - 1);
					}
					return false;
				}
				folds = Near(-1) || Near(1);
			}
			if (!folds)
				kept.Add(sample);
		}
	}

	/// Runs an outline along the curve: x across (to its right), y up, listed clockwise as seen looking along the curve
	/// (left to right over the top), so that the outside faces out. Closed joins its end to its start and, on an open
	/// curve, puts a cap on each end. Smooth shades round its corners (a pipe); otherwise each side is flat across.
	public static void Extrude(List<CurveSample> all, bool loop, Span<Vector2> outline, bool closed, bool smooth, float textureLength, List<MeshVertex> vertices, List<uint32> indices)
	{
		vertices.Clear();
		indices.Clear();
		let corners = outline.Length;
		if (all.Count < 2 || corners < 2)
			return;
		let samples = scope List<CurveSample>();
		WithoutFolds(all, outline, samples);
		let sides = closed && corners > 2 ? corners : corners - 1;
		let tile = textureLength > 0 ? textureLength : 1;
		Vector2 Out(int side)
		{
			let along = outline[(side + 1) % corners] - outline[side % corners];
			let length = along.Length;
			return length > 1e-9f ? Vector2(-along.y, along.x) / length : Vector2(0, 1);
		}
		let around = scope List<float>();
		around.Add(0);
		for (int s < sides)
			around.Add(around.Back + (outline[(s + 1) % corners] - outline[s]).Length);
		// A row of vertices for each sample: two for each side when flat, one for each corner when smooth.
		let row = smooth ? sides + 1 : sides * 2;
		for (let sample in samples)
		{
			let right = sample.Right;
			void Put(int corner, Vector2 normal, float across)
			{
				let p = outline[corner % corners];
				let position = sample.position + right * (p.x * sample.width * sample.miter) + sample.up * p.y;
				vertices.Add(.(position, (right * normal.x + sample.up * normal.y).Normalized, 0xFFFFFFFF, .(across, sample.distance / tile)));
			}
			if (smooth)
			{
				for (int c <= sides)
				{
					let ends = !closed && (c == 0 || c == sides);
					let normal = ends ? Out(c == 0 ? 0 : sides - 1) : Out((c + sides - 1) % sides) + Out(c % sides);
					Put(c, normal, around[c] / Math.Max(around.Back, 1e-6f));
				}
			}
			else for (int s < sides)
			{
				Put(s, Out(s), 0);
				Put(s + 1, Out(s), 1);
			}
		}
		for (int i = 0; i + 1 < samples.Count; i++)
		{
			for (int s < sides)
			{
				let a = (uint32)(i * row + (smooth ? s : s * 2)), b = a + 1;
				let c = a + (uint32)row, d = b + (uint32)row;
				indices.Add(a); indices.Add(c); indices.Add(b);
				indices.Add(b); indices.Add(c); indices.Add(d);
			}
		}
		if (loop || !closed || corners < 3)
			return;
		// shortcut: caps are fans, right for outlines that bulge outwards, triangulate them if dented outlines need closed ends
		for (int end < 2)
		{
			let sample = end == 0 ? samples[0] : samples.Back;
			let start = (uint32)vertices.Count;
			for (let p in outline)
				vertices.Add(.(sample.position + sample.Right * (p.x * sample.width * sample.miter) + sample.up * p.y, end == 0 ? -sample.forward : sample.forward, 0xFFFFFFFF, p / tile));
			for (int c = 1; c + 1 < corners; c++)
			{
				indices.Add(start);
				indices.Add(start + (uint32)(end == 0 ? c : c + 1));
				indices.Add(start + (uint32)(end == 0 ? c + 1 : c));
			}
		}
	}
}
