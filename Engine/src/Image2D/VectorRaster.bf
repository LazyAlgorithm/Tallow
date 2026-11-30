using System;
using System.Collections;

namespace Tallow;

/// D7b: the CPU rasterizer for one vector layer at one output size.
///
/// Curves are flattened in path space (within `Tolerance` output pixels), strokes are built there as a union of convex
/// pieces (segment quads, joins, caps, all wound the same way), and every vertex is then mapped to the output and
/// snapped to 1/256 pixel. Coverage is integer: 16 sample rows per pixel with exact horizontal spans, so the same
/// document gives the same pixels. Each path paints its fill (open paths close implicitly), then its stroke, source
/// over, bottom first. See docs/2d-suite/evidence/d7/rasterization.md.
class VectorRaster
{
	/// Maximum distance (output pixels) between a curve or round join and the polygon drawn for it.
	public const double Tolerance = 0.05;
	const int One = 256;
	const int SampleRows = 16;
	const int FullCoverage = One * SampleRows;
	const int MaxCurveSteps = 4096;
	const int MaxArcSteps = 1024;
	/// Output coordinates are clamped here so fixed-point conversion cannot overflow.
	const double MaxDevice = 1e9;

	struct Point
	{
		public double x, y;
		public this(double x, double y) { this.x = x; this.y = y; }
		public static Point operator+(Point a, Point b) => .(a.x + b.x, a.y + b.y);
		public static Point operator-(Point a, Point b) => .(a.x - b.x, a.y - b.y);
		public static Point operator*(Point a, double s) => .(a.x * s, a.y * s);
		public double Length => Math.Sqrt(x * x + y * y);
		/// A quarter turn from +x toward +y.
		public Point Perp => .(-y, x);
		public static double Cross(Point a, Point b) => a.x * b.y - a.y * b.x;
		public static double Dot(Point a, Point b) => a.x * b.x + a.y * b.y;
	}

	/// Fixed-point edge with y0 < y1; `dir` is +1 when the contour ran downward.
	struct Edge
	{
		public int64 x0, y0, x1, y1;
		public int32 dir;
	}

	struct Crossing
	{
		public int64 x;
		public int32 dir;
	}

	/// One flattened chord of a stroke: unit direction and, where it starts at an anchor, the exact curve tangents.
	struct Piece
	{
		public Point a, b, dir, startTangent, endTangent;
		public bool atAnchor;
	}

	class Shape
	{
		public List<Edge> edges = new .() ~ delete _;
		public List<Edge> active = new .() ~ delete _;
		public int next;
		public uint8[4] color;
		public VectorFillRule rule;
		public int64 vertices, triangles;
		public int64 minX = int64.MaxValue, minY = int64.MaxValue, maxX = int64.MinValue, maxY = int64.MinValue;
	}

	/// Node space to output pixels.
	struct Mapping
	{
		public double a, b, c, d, e, f;
		public Point Apply(Point p) => .(a * p.x + c * p.y + e, b * p.x + d * p.y + f);

		/// The most any length grows (largest singular value).
		public double MaxScale
		{
			get
			{
				let sum = a * a + b * b + c * c + d * d, det = a * d - b * c;
				return Math.Sqrt((sum + Math.Sqrt(Math.Max(0, sum * sum - 4 * det * det))) / 2);
			}
		}
	}

	int32 mWidth, mHeight;
	double mOffsetX, mOffsetY, mScaleX, mScaleY;
	List<Shape> mShapes = new .() ~ DeleteContainerAndItems!(_);
	List<Crossing> mCrossings = new .() ~ delete _;
	List<int32> mFull = new .() ~ delete _;
	List<int32> mPartial = new .() ~ delete _;

	public bool IsEmpty => mShapes.IsEmpty;

	// D7d measurements: what a renderer drawing this geometry directly would be given at this output size.
	/// Fills and strokes that reach the output.
	public int ShapeCount => mShapes.Count;
	/// Flattened polygon vertices of those shapes, and the triangles a fan per contour would take.
	public int64 VertexCount { get; private set; }
	public int64 TriangleCount { get; private set; }
	/// Pixel writes of the rows rendered so far, counting every shape that covers a pixel (overdraw).
	public int64 PixelWrites { get; private set; }

	/// Prepares `drawing` for a `width` x `height` output where output = (drawing + offset) * scale.
	public this(VectorDrawing drawing, int32 width, int32 height, double offsetX = 0, double offsetY = 0, double scaleX = 1, double scaleY = 1)
	{
		mWidth = width; mHeight = height;
		mOffsetX = offsetX; mOffsetY = offsetY; mScaleX = scaleX; mScaleY = scaleY;
		mFull.Count = width + 1; mPartial.Count = width + 1;
		AddNodes(drawing.nodes, .Identity);
	}

	void AddNodes(List<VectorNode> nodes, VectorAffine outer)
	{
		for (let node in nodes)
		{
			let world = outer * node.transform;
			if (node.kind == .Group) AddNodes(node.children, world);
			else AddPath(node, world);
		}
	}

	// ---- geometry ----

	void AddPath(VectorNode node, VectorAffine world)
	{
		let style = node.style;
		let fill = style.fill && style.fillColor[3] > 0;
		let stroke = style.stroke && style.strokeColor[3] > 0 && style.strokeWidth > 0;
		if ((!fill && !stroke) || node.SegmentCount == 0) return;
		Mapping map = .() {
			a = mScaleX * world.a, b = mScaleY * world.b, c = mScaleX * world.c, d = mScaleY * world.d,
			e = mScaleX * (world.e + mOffsetX), f = mScaleY * (world.f + mOffsetY) };
		let maxScale = map.MaxScale;
		if (!(maxScale > 0) || maxScale > double.MaxValue) return;

		let pieces = scope List<Piece>();
		let outline = scope List<Point>();
		Flatten(node, Tolerance / maxScale, outline, pieces);
		if (fill)
		{
			let shape = new Shape() { color = style.fillColor, rule = style.fillRule };
			AddContour(shape, map, outline, false);
			Keep(shape);
		}
		if (stroke)
		{
			let shape = new Shape() { color = style.strokeColor, rule = .NonZero };
			Stroke(shape, map, node, pieces, maxScale);
			Keep(shape);
		}
	}

	static Point ToPoint(Vector2 v) => .(v.x, v.y);

	static Point Unit(Point v, Point fallback)
	{
		let length = v.Length;
		return length > 1e-9 ? v * (1 / length) : fallback;
	}

	/// Appends every segment's chords: `outline` gets the contour's vertices, `pieces` the non-degenerate chords.
	static void Flatten(VectorNode node, double tolerance, List<Point> outline, List<Piece> pieces)
	{
		for (int i < node.SegmentCount)
		{
			node.Segment(i, let v0, let v1, let v2, let v3);
			let p0 = ToPoint(v0), p1 = ToPoint(v1), p2 = ToPoint(v2), p3 = ToPoint(v3);
			// Wang's bound on the chord count that keeps a cubic within `tolerance`.
			let bend = Math.Max((p0 - p1 * 2 + p2).Length, (p1 - p2 * 2 + p3).Length);
			let wanted = Math.Ceiling(Math.Sqrt(0.75 * bend / tolerance));
			let steps = wanted >= MaxCurveSteps ? MaxCurveSteps : Math.Max(1, (int)wanted);
			if (i == 0) outline.Add(p0);
			let firstPiece = pieces.Count;
			var from = p0;
			for (int s = 1; s <= steps; s++)
			{
				var to = p3;
				if (s < steps)
				{
					let t = (double)s / steps, u = 1 - t;
					to = p0 * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + p3 * (t * t * t);
				}
				outline.Add(to);
				if ((to - from).Length <= 1e-9) continue;
				let dir = Unit(to - from, .(1, 0));
				pieces.Add(.() { a = from, b = to, dir = dir, startTangent = dir, endTangent = dir, atAnchor = pieces.Count == firstPiece });
				from = to;
			}
			if (pieces.Count > firstPiece)
			{
				var first = ref pieces[firstPiece];
				first.startTangent = Unit(p1 - p0, Unit(p2 - p0, Unit(p3 - p0, first.dir)));
				var last = ref pieces.Back;
				last.endTangent = Unit(p3 - p2, Unit(p3 - p1, Unit(p3 - p0, last.dir)));
			}
		}
	}

	void Stroke(Shape shape, Mapping map, VectorNode node, List<Piece> pieces, double maxScale)
	{
		let style = node.style;
		let half = (double)style.strokeWidth / 2;
		let polygon = scope List<Point>();
		// Chord count per radian that keeps a circle of the stroke's radius within the tolerance.
		let radius = half * maxScale;
		let arcStep = radius > Tolerance ? 2 * Math.Acos(1 - Tolerance / radius) : Math.PI_d / 2;

		void Emit()
		{
			AddContour(shape, map, polygon, true);
			polygon.Clear();
		}

		/// Appends the arc around `center` from offset `from` to offset `to`, sweeping `sweep` radians.
		void Arc(Point center, Point from, Point to, double sweep)
		{
			let wanted = Math.Ceiling(Math.Abs(sweep) / arcStep);
			let steps = wanted >= MaxArcSteps ? MaxArcSteps : Math.Max(1, (int)wanted);
			let start = Math.Atan2(from.y, from.x);
			polygon.Add(center + from);
			for (int i = 1; i < steps; i++)
			{
				let angle = start + sweep * i / steps;
				polygon.Add(center + Point(Math.Cos(angle), Math.Sin(angle)) * half);
			}
			polygon.Add(center + to);
		}

		if (pieces.IsEmpty)
		{
			// Every segment has zero length: round and square caps still leave a dot.
			let center = ToPoint(node.points[0].position);
			if (style.cap == .Round)
			{
				Arc(center, .(half, 0), .(half, 0), 2 * Math.PI_d);
				Emit();
			}
			else if (style.cap == .Square)
			{
				polygon.Add(center + .(-half, -half)); polygon.Add(center + .(half, -half));
				polygon.Add(center + .(half, half)); polygon.Add(center + .(-half, half));
				Emit();
			}
			return;
		}

		for (let piece in pieces)
		{
			let n = piece.dir.Perp * half;
			polygon.Add(piece.a + n); polygon.Add(piece.b + n); polygon.Add(piece.b - n); polygon.Add(piece.a - n);
			Emit();
		}

		/// Fills the outer wedge where `prev` meets `next`. Between chords of one curve the join is always round.
		void Join(Piece prev, Piece next)
		{
			let p = next.a;
			let cross = Point.Cross(prev.dir, next.dir), dot = Point.Dot(prev.dir, next.dir);
			if (Math.Abs(cross) < 1e-12 && dot > 0) return;
			let side = cross > 0 ? -1.0 : 1.0;
			let from = prev.dir.Perp * (side * half), to = next.dir.Perp * (side * half);
			let join = next.atAnchor ? style.join : VectorJoin.Round;
			polygon.Add(p);
			if (join == .Round)
				Arc(p, from, to, -side * Math.Atan2(Math.Abs(cross), dot));
			else
			{
				polygon.Add(p + from);
				if (join == .Miter)
				{
					// Miter length / stroke width = 1 / cos(turn / 2); the limit compares its square.
					let t0 = prev.endTangent, t1 = next.startTangent;
					let tangentDot = Point.Dot(t0, t1);
					let limit = (double)style.miterLimit;
					if (tangentDot > -1 + 1e-12 && 2 <= limit * limit * (1 + tangentDot) * (1 + 1e-12))
					{
						let tip = (t0.Perp + t1.Perp) * (side * half / (1 + tangentDot));
						let whole = Point.Cross(from, to);
						if (Point.Cross(from, tip) * whole >= 0 && Point.Cross(tip, to) * whole >= 0) polygon.Add(p + tip);
					}
				}
				polygon.Add(p + to);
			}
			Emit();
		}

		for (int i = 1; i < pieces.Count; i++) Join(pieces[i - 1], pieces[i]);
		if (node.closed)
		{
			var first = pieces[0];
			first.atAnchor = true;
			Join(pieces.Back, first);
			return;
		}

		/// `outward` points away from the path at its end `p`.
		void Cap(Point p, Point outward)
		{
			if (style.cap == .Butt) return;
			let n = outward.Perp * half;
			if (style.cap == .Square)
			{
				let reach = outward * half;
				polygon.Add(p + n); polygon.Add(p + n + reach); polygon.Add(p - n + reach); polygon.Add(p - n);
			}
			else Arc(p, n, n * -1, -Math.PI_d);
			Emit();
		}

		Cap(pieces[0].a, pieces[0].dir * -1);
		Cap(pieces.Back.b, pieces.Back.dir);
	}

	static int64 Fixed(double v)
	{
		if (v != v) return 0;
		return (int64)Math.Floor(Math.Clamp(v, -MaxDevice, MaxDevice) * One + 0.5);
	}

	/// Adds one closed contour (path space). `orient` winds it positively first, so overlapping stroke pieces unite
	/// under the nonzero rule whatever direction they were built in.
	void AddContour(Shape shape, Mapping map, List<Point> points, bool orient)
	{
		let count = points.Count;
		if (count < 3) return;
		shape.vertices += count; shape.triangles += count - 2;
		bool reverse = false;
		if (orient)
		{
			double area = 0;
			for (int i < count) area += Point.Cross(points[i] - points[0], points[(i + 1) % count] - points[0]);
			reverse = area < 0;
		}
		let first = map.Apply(points[reverse ? count - 1 : 0]);
		let firstX = Fixed(first.x), firstY = Fixed(first.y);
		var x = firstX, y = firstY;
		for (int i = 1; i <= count; i++)
		{
			var toX = firstX, toY = firstY;
			if (i < count)
			{
				let p = map.Apply(points[reverse ? count - 1 - i : i]);
				toX = Fixed(p.x); toY = Fixed(p.y);
			}
			shape.minX = Math.Min(shape.minX, x); shape.maxX = Math.Max(shape.maxX, x);
			shape.minY = Math.Min(shape.minY, y); shape.maxY = Math.Max(shape.maxY, y);
			if (toY > y) shape.edges.Add(.() { x0 = x, y0 = y, x1 = toX, y1 = toY, dir = 1 });
			else if (toY < y) shape.edges.Add(.() { x0 = toX, y0 = toY, x1 = x, y1 = y, dir = -1 });
			x = toX; y = toY;
		}
	}

	void Keep(Shape shape)
	{
		if (shape.edges.IsEmpty || shape.maxX <= 0 || shape.maxY <= 0 || shape.minX >= (int64)mWidth * One || shape.minY >= (int64)mHeight * One)
		{
			delete shape;
			return;
		}
		shape.edges.Sort(scope (l, r) => l.y0 <=> r.y0);
		VertexCount += shape.vertices; TriangleCount += shape.triangles;
		mShapes.Add(shape);
	}

	// ---- coverage ----

	/// Paints row `y` over `row` (premultiplied RGBA floats, `width` pixels). Rows must be requested in increasing
	/// order. Returns false when no shape reaches the row.
	public bool RenderRow(int32 y, float* row)
	{
		let top = (int64)y * One, bottom = top + One;
		let right = (int64)mWidth * One;
		bool painted = false;
		for (let shape in mShapes)
		{
			if (shape.maxY <= top || shape.minY >= bottom) continue;
			while (shape.next < shape.edges.Count && shape.edges[shape.next].y0 < bottom)
				shape.active.Add(shape.edges[shape.next++]);
			for (int i = shape.active.Count - 1; i >= 0; i--)
				if (shape.active[i].y1 <= top) shape.active.RemoveAtFast(i);

			int low = mWidth, high = -1;
			for (int sample < SampleRows)
			{
				let sy = top + sample * (One / SampleRows) + One / SampleRows / 2;
				mCrossings.Clear();
				for (let edge in shape.active)
				{
					if (sy < edge.y0 || sy >= edge.y1) continue;
					let x = edge.x0 + (int64)Math.Floor((double)(sy - edge.y0) * (double)(edge.x1 - edge.x0) / (double)(edge.y1 - edge.y0));
					mCrossings.Add(.() { x = x, dir = edge.dir });
				}
				mCrossings.Sort(scope (l, r) => l.x <=> r.x);
				int winding = 0;
				int64 start = 0;
				bool inside = false;
				for (let crossing in mCrossings)
				{
					winding += crossing.dir;
					let now = shape.rule == .NonZero ? winding != 0 : (winding & 1) != 0;
					if (now == inside) continue;
					inside = now;
					if (now) { start = crossing.x; continue; }
					let a = Math.Max(start, 0), b = Math.Min(crossing.x, right);
					if (b <= a) continue;
					let pa = (int)(a / One), pb = (int)(b / One);
					if (pa == pb) mPartial[pa] += (int32)(b - a);
					else
					{
						mPartial[pa] += (int32)(One - a % One);
						mFull[pa + 1] += One; mFull[pb] -= One;
						mPartial[pb] += (int32)(b % One);
					}
					low = Math.Min(low, pa); high = Math.Max(high, pb);
				}
			}
			if (high < 0) continue;
			int32 run = 0;
			for (int x = low; x <= high; x++)
			{
				run += mFull[x];
				let coverage = run + mPartial[x];
				mFull[x] = 0; mPartial[x] = 0;
				if (coverage <= 0 || x >= mWidth) continue;
				let alpha = shape.color[3] / 255.0f * ((float)Math.Min(coverage, FullCoverage) / FullCoverage);
				let dst = row + x * 4;
				for (int c < 3) dst[c] = shape.color[c] / 255.0f * alpha + dst[c] * (1 - alpha);
				dst[3] = alpha + dst[3] * (1 - alpha);
				PixelWrites++;
				painted = true;
			}
		}
		return painted;
	}
}
