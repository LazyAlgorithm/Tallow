using System;
using System.Collections;

namespace Tallow;

/// D7a: the editable vector source behind an `ImageLayerKind.Vector` layer.
///
/// A drawing is a tree of groups and paths (bottom first). A path is a list of cubic Bézier anchor points, each with
/// in/out handles stored as offsets from the anchor, open or closed, plus fill/stroke style (colour, width, join, cap,
/// miter limit, fill rule). Every node carries an affine transform in its parent's space and a stable ID, so editor
/// selections survive undo. The layer stores the drawing as `tvec 1` text (`Serialize`/`Parse`); the `.timage` file
/// keeps that text verbatim and only `ImageDocument.EditVector` parses it, so every vector edit is one undo step.
/// `VectorRaster` draws it. See docs/2d-suite/evidence/d7/vector-model.md.
enum VectorNodeKind : uint8 { Group, Path }
enum VectorPointKind : uint8 { Corner, Smooth, Symmetric }
enum VectorJoin : uint8 { Miter, Round, Bevel }
enum VectorCap : uint8 { Butt, Round, Square }
enum VectorFillRule : uint8 { NonZero, EvenOdd }

/// x' = a*x + c*y + e, y' = b*x + d*y + f.
struct VectorAffine
{
	public float a, b, c, d, e, f;

	public this(float a, float b, float c, float d, float e, float f) { this.a = a; this.b = b; this.c = c; this.d = d; this.e = e; this.f = f; }

	public static VectorAffine Identity => .(1, 0, 0, 1, 0, 0);
	public static VectorAffine Translate(float x, float y) => .(1, 0, 0, 1, x, y);
	public static VectorAffine Scale(float sx, float sy, Vector2 pivot) => .(sx, 0, 0, sy, pivot.x - pivot.x * sx, pivot.y - pivot.y * sy);

	/// Exact for multiples of 90 degrees, so quarter turns of integer geometry stay integer.
	public static VectorAffine Rotate(float degrees, Vector2 pivot)
	{
		float cos, sin;
		let turns = degrees / 90;
		if (turns == Math.Round(turns))
		{
			let quarter = (((int)turns % 4) + 4) % 4;
			cos = quarter == 0 ? 1 : (quarter == 2 ? -1 : 0);
			sin = quarter == 1 ? 1 : (quarter == 3 ? -1 : 0);
		}
		else
		{
			let radians = degrees * (Math.PI_d / 180);
			cos = (float)Math.Cos(radians); sin = (float)Math.Sin(radians);
		}
		return Translate(pivot.x, pivot.y) * VectorAffine(cos, sin, -sin, cos, 0, 0) * Translate(-pivot.x, -pivot.y);
	}

	/// `l * r` applies `r` first, then `l`.
	public static VectorAffine operator*(VectorAffine l, VectorAffine r) =>
		.(l.a * r.a + l.c * r.b, l.b * r.a + l.d * r.b,
		  l.a * r.c + l.c * r.d, l.b * r.c + l.d * r.d,
		  l.a * r.e + l.c * r.f + l.e, l.b * r.e + l.d * r.f + l.f);

	public Vector2 Apply(Vector2 p) => .(a * p.x + c * p.y + e, b * p.x + d * p.y + f);
	public Vector2 ApplyVector(Vector2 v) => .(a * v.x + c * v.y, b * v.x + d * v.y);
	public float Determinant => a * d - b * c;

	/// False (identity) when the transform collapses the plane, e.g. a zero scale.
	public bool Invert(out VectorAffine inverse)
	{
		inverse = .Identity;
		let det = (double)a * d - (double)b * c;
		if (!(Math.Abs(det) > 1e-12)) return false;
		let ia = d / det, ib = -b / det, ic = -c / det, id = a / det;
		inverse = .((float)ia, (float)ib, (float)ic, (float)id, (float)-(ia * e + ic * f), (float)-(ib * e + id * f));
		return true;
	}
	public bool IsIdentity => a == 1 && b == 0 && c == 0 && d == 1 && e == 0 && f == 0;
	public bool Equals(VectorAffine o) => a == o.a && b == o.b && c == o.c && d == o.d && e == o.e && f == o.f;
}

/// An anchor and its Bézier handles, stored as offsets from the anchor (moving the anchor carries them along).
struct VectorPoint
{
	public Vector2 position, handleIn, handleOut;
	public VectorPointKind kind;

	public this(float x, float y) { position = .(x, y); handleIn = .Zero; handleOut = .Zero; kind = .Corner; }
	public this(Vector2 position, Vector2 handleIn, Vector2 handleOut, VectorPointKind kind)
	{
		this.position = position; this.handleIn = handleIn; this.handleOut = handleOut; this.kind = kind;
	}
}

struct VectorStyle
{
	public bool fill;
	public uint8[4] fillColor;
	public bool stroke;
	public uint8[4] strokeColor;
	public float strokeWidth;
	public VectorJoin join;
	public VectorCap cap;
	public float miterLimit;
	public VectorFillRule fillRule;

	public static VectorStyle Default => .() { fill = true, fillColor = .(0, 0, 0, 255), stroke = false, strokeColor = .(0, 0, 0, 255),
		strokeWidth = 1, join = .Miter, cap = .Butt, miterLimit = 4, fillRule = .NonZero };
}

class VectorNode
{
	public uint32 id;
	public VectorNodeKind kind;
	public String name = new .() ~ delete _;
	public VectorAffine transform = .Identity;
	// Path data.
	public VectorStyle style = .Default;
	public bool closed;
	public List<VectorPoint> points = new .() ~ delete _;
	// Group data (bottom first).
	public List<VectorNode> children = new .() ~ DeleteContainerAndItems!(_);

	/// A deep copy whose nodes take fresh IDs from `nextId`.
	public VectorNode Clone(ref uint32 nextId)
	{
		let copy = new VectorNode();
		copy.id = nextId++; copy.kind = kind; copy.name.Set(name); copy.transform = transform; copy.style = style; copy.closed = closed;
		copy.points.AddRange(points);
		for (let child in children) copy.children.Add(child.Clone(ref nextId));
		return copy;
	}

	public int SegmentCount => kind != .Path || points.Count < 2 ? 0 : (closed ? points.Count : points.Count - 1);

	/// Control points of segment `i` (point i to point i+1, the last one wrapping when closed), in path space.
	public void Segment(int i, out Vector2 p0, out Vector2 p1, out Vector2 p2, out Vector2 p3)
	{
		let from = points[i], to = points[(i + 1) % points.Count];
		p0 = from.position; p1 = from.position + from.handleOut; p2 = to.position + to.handleIn; p3 = to.position;
	}
}

struct VectorSnapSettings
{
	/// Grid spacing in canvas pixels; 0 turns grid snapping off.
	public float grid;
	/// A point the grid passes through (drawing space), e.g. the canvas origin seen from an offset layer.
	public Vector2 gridOrigin;
	public bool guides;
	public bool points;
	/// Maximum distance (canvas pixels) a position moves to snap.
	public float threshold;
}

enum VectorSnapKind : uint8 { None, Grid, Guide, Point }

struct VectorSnapResult
{
	public Vector2 position;
	public VectorSnapKind x, y;
}

class VectorDrawing
{
	public const int Version = 1;
	public const int MaxDepth = 64;
	public const float MaxCoordinate = 1e7f;
	public const int MaxPoints = 1 << 20;
	/// Circle approximation constant: handle length / radius for a quarter arc.
	public const float Kappa = 0.55228475f;

	/// Top-level nodes, bottom first.
	public List<VectorNode> nodes = new .() ~ DeleteContainerAndItems!(_);
	public uint32 nextId = 1;

	// ---- lookup ----

	public VectorNode Find(uint32 id) => Locate(id, let list, let index, let parent) ? list[index] : null;

	/// Finds `id`; `list` is the list that holds it and `parent` its group (null at the top level).
	public bool Locate(uint32 id, out List<VectorNode> list, out int index, out VectorNode parent)
	{
		list = null; index = -1; parent = null;
		return LocateIn(nodes, null, id, ref list, ref index, ref parent);
	}

	static bool LocateIn(List<VectorNode> items, VectorNode owner, uint32 id, ref List<VectorNode> list, ref int index, ref VectorNode parent)
	{
		for (int i < items.Count)
		{
			let node = items[i];
			if (node.id == id) { list = items; index = i; parent = owner; return true; }
			if (node.kind == .Group && LocateIn(node.children, node, id, ref list, ref index, ref parent)) return true;
		}
		return false;
	}

	/// Node space to drawing (layer) space: every ancestor's transform, then the node's own.
	public VectorAffine WorldTransform(uint32 id)
	{
		var result = VectorAffine.Identity;
		if (!WorldIn(nodes, id, .Identity, ref result)) return .Identity;
		return result;
	}

	static bool WorldIn(List<VectorNode> items, uint32 id, VectorAffine outer, ref VectorAffine result)
	{
		for (let node in items)
		{
			let world = outer * node.transform;
			if (node.id == id) { result = world; return true; }
			if (node.kind == .Group && WorldIn(node.children, id, world, ref result)) return true;
		}
		return false;
	}

	// ---- structure edits ----

	/// Adds a path at the top of `parentGroup` (0 = the drawing). Returns null when the parent is not a group.
	public VectorNode AddPath(StringView name, Span<VectorPoint> points, bool closed, VectorStyle style, uint32 parentGroup = 0)
	{
		List<VectorNode> target = nodes;
		if (parentGroup != 0)
		{
			let group = Find(parentGroup);
			if (group == null || group.kind != .Group) return null;
			target = group.children;
		}
		let node = new VectorNode();
		node.id = nextId++; node.kind = .Path; node.name.Set(name); node.closed = closed; node.style = style;
		node.points.AddRange(points);
		target.Add(node);
		return node;
	}

	public bool Delete(uint32 id)
	{
		if (!Locate(id, let list, let index, ?)) return false;
		delete list[index];
		list.RemoveAt(index);
		return true;
	}

	/// Puts sibling nodes into a new identity-transform group at the topmost member's place, keeping their order.
	public VectorNode Group(Span<uint32> ids, StringView name)
	{
		if (ids.Length == 0) return null;
		List<VectorNode> list = null;
		let indices = scope List<int>();
		for (let id in ids)
		{
			if (!Locate(id, let items, let index, ?) || (list != null && items != list) || indices.Contains(index)) return null;
			list = items; indices.Add(index);
		}
		indices.Sort();
		let group = new VectorNode();
		group.id = nextId++; group.kind = .Group; group.name.Set(name);
		for (let index in indices) group.children.Add(list[index]);
		let insertAt = indices.Back - (indices.Count - 1);
		for (int i = indices.Count - 1; i >= 0; i--) list.RemoveAt(indices[i]);
		list.Insert(insertAt, group);
		return group;
	}

	/// Replaces a group by its children in place; the group's transform is folded into each child so nothing moves.
	public bool Ungroup(uint32 groupId)
	{
		if (!Locate(groupId, let list, let index, ?) || list[index].kind != .Group) return false;
		let group = list[index];
		list.RemoveAt(index);
		for (int i < group.children.Count)
		{
			let child = group.children[i];
			child.transform = group.transform * child.transform;
			list.Insert(index + i, child);
		}
		group.children.Clear();
		delete group;
		return true;
	}

	/// Applies `transform` (in the node's parent space) on top of the node's current transform.
	public bool TransformNode(uint32 id, VectorAffine transform)
	{
		let node = Find(id);
		if (node == null) return false;
		node.transform = transform * node.transform;
		return true;
	}

	// ---- point edits (path space) ----

	VectorNode PathPoint(uint32 pathId, int index)
	{
		let node = Find(pathId);
		return node != null && node.kind == .Path && index >= 0 && index < node.points.Count ? node : null;
	}

	/// Moves an anchor; its handles move with it.
	public bool MovePoint(uint32 pathId, int index, Vector2 position)
	{
		let node = PathPoint(pathId, index);
		if (node == null) return false;
		node.points[index].position = position;
		return true;
	}

	/// Sets one handle (offset from the anchor). Smooth points keep the opposite handle collinear at its own length;
	/// symmetric points mirror it; corner points leave it alone.
	public bool SetHandle(uint32 pathId, int index, bool outHandle, Vector2 offset)
	{
		let node = PathPoint(pathId, index);
		if (node == null) return false;
		var point = ref node.points[index];
		if (outHandle) point.handleOut = offset; else point.handleIn = offset;
		Constrain(ref point, outHandle);
		return true;
	}

	public bool SetPointKind(uint32 pathId, int index, VectorPointKind kind)
	{
		let node = PathPoint(pathId, index);
		if (node == null) return false;
		var point = ref node.points[index];
		point.kind = kind;
		Constrain(ref point, true);
		return true;
	}

	static void Constrain(ref VectorPoint point, bool keepOut)
	{
		if (point.kind == .Corner) return;
		let kept = keepOut ? point.handleOut : point.handleIn;
		var other = keepOut ? point.handleIn : point.handleOut;
		if (point.kind == .Symmetric) other = .(-kept.x, -kept.y);
		else
		{
			let keptLength = kept.Length, otherLength = other.Length;
			if (keptLength > 0 && otherLength > 0) other = kept * (-otherLength / keptLength);
		}
		if (keepOut) point.handleIn = other; else point.handleOut = other;
	}

	/// Splits segment `segment` at parameter `t` (0..1) with de Casteljau, adding a smooth point without changing
	/// the curve's shape. Returns the new point's index, or -1.
	public int InsertPoint(uint32 pathId, int segment, float t)
	{
		let node = Find(pathId);
		if (node == null || node.kind != .Path || segment < 0 || segment >= node.SegmentCount || !(t > 0 && t < 1)) return -1;
		node.Segment(segment, let p0, let p1, let p2, let p3);
		let p01 = Vector2.Lerp(p0, p1, t), p12 = Vector2.Lerp(p1, p2, t), p23 = Vector2.Lerp(p2, p3, t);
		let p012 = Vector2.Lerp(p01, p12, t), p123 = Vector2.Lerp(p12, p23, t);
		let mid = Vector2.Lerp(p012, p123, t);
		let next = (segment + 1) % node.points.Count;
		node.points[segment].handleOut = p01 - p0;
		node.points[next].handleIn = p23 - p3;
		node.points.Insert(segment + 1, VectorPoint(mid, p012 - mid, p123 - mid, .Smooth));
		return segment + 1;
	}

	/// Removes an anchor; a path keeps at least one point.
	public bool RemovePoint(uint32 pathId, int index)
	{
		let node = PathPoint(pathId, index);
		if (node == null || node.points.Count < 2) return false;
		node.points.RemoveAt(index);
		return true;
	}

	// ---- primitives (anchor lists in path space) ----

	/// Axis-aligned rectangle, clockwise on screen from the top-left; `radius` > 0 rounds the corners.
	public static void Rectangle(List<VectorPoint> outPoints, float x, float y, float width, float height, float radius = 0)
	{
		outPoints.Clear();
		let r = Math.Clamp(radius, 0, Math.Min(Math.Abs(width), Math.Abs(height)) / 2);
		if (r == 0)
		{
			outPoints.Add(.(x, y)); outPoints.Add(.(x + width, y)); outPoints.Add(.(x + width, y + height)); outPoints.Add(.(x, y + height));
			return;
		}
		let k = r * Kappa, sx = Math.Sign(width), sy = Math.Sign(height);
		let rx = r * sx, ry = r * sy, kx = k * sx, ky = k * sy;
		let right = x + width, bottom = y + height;
		outPoints.Add(.(.(x + rx, y), .(-kx, 0), .Zero, .Corner));
		outPoints.Add(.(.(right - rx, y), .Zero, .(kx, 0), .Corner));
		outPoints.Add(.(.(right, y + ry), .(0, -ky), .Zero, .Corner));
		outPoints.Add(.(.(right, bottom - ry), .Zero, .(0, ky), .Corner));
		outPoints.Add(.(.(right - rx, bottom), .(kx, 0), .Zero, .Corner));
		outPoints.Add(.(.(x + rx, bottom), .Zero, .(-kx, 0), .Corner));
		outPoints.Add(.(.(x, bottom - ry), .(0, ky), .Zero, .Corner));
		outPoints.Add(.(.(x, y + ry), .Zero, .(0, -ky), .Corner));
	}

	/// Four symmetric cubic arcs starting at the right-most point (error < 0.03% of the radius).
	public static void Ellipse(List<VectorPoint> outPoints, float cx, float cy, float rx, float ry)
	{
		outPoints.Clear();
		let kx = rx * Kappa, ky = ry * Kappa;
		outPoints.Add(.(.(cx + rx, cy), .(0, -ky), .(0, ky), .Symmetric));
		outPoints.Add(.(.(cx, cy + ry), .(kx, 0), .(-kx, 0), .Symmetric));
		outPoints.Add(.(.(cx - rx, cy), .(0, ky), .(0, -ky), .Symmetric));
		outPoints.Add(.(.(cx, cy - ry), .(-kx, 0), .(kx, 0), .Symmetric));
	}

	/// Regular polygon (sides >= 3) or, with `innerRadius` > 0, a star with `sides` tips; first vertex straight up.
	public static void Polygon(List<VectorPoint> outPoints, float cx, float cy, float radius, int sides, float innerRadius = 0)
	{
		outPoints.Clear();
		let count = Math.Max(sides, 3) * (innerRadius > 0 ? 2 : 1);
		for (int i < count)
		{
			let r = innerRadius > 0 && (i & 1) == 1 ? innerRadius : radius;
			let angle = Math.PI_d * 2 * i / count - Math.PI_d / 2;
			outPoints.Add(.(cx + (float)(Math.Cos(angle) * r), cy + (float)(Math.Sin(angle) * r)));
		}
	}

	public static void Line(List<VectorPoint> outPoints, Vector2 from, Vector2 to)
	{
		outPoints.Clear();
		outPoints.Add(.(from.x, from.y)); outPoints.Add(.(to.x, to.y));
	}

	// ---- geometry ----

	/// Exact bounds of a node's curves in drawing space (stroke width not included). False when there is no geometry.
	public bool Bounds(uint32 id, out Vector2 min, out Vector2 max)
	{
		min = .(float.MaxValue, float.MaxValue); max = .(-float.MaxValue, -float.MaxValue);
		let node = Find(id);
		if (node == null) return false;
		// WorldTransform already includes the node's own transform.
		BoundsOf(node, WorldTransform(id), ref min, ref max, true);
		return min.x <= max.x;
	}

	static void BoundsOf(VectorNode node, VectorAffine world, ref Vector2 min, ref Vector2 max, bool worldIncludesNode)
	{
		let transform = worldIncludesNode ? world : world * node.transform;
		if (node.kind == .Group)
		{
			for (let child in node.children) BoundsOf(child, transform, ref min, ref max, false);
			return;
		}
		for (let point in node.points) Include(transform.Apply(point.position), ref min, ref max);
		for (int i < node.SegmentCount)
		{
			node.Segment(i, var p0, var p1, var p2, var p3);
			// An affine map of a Bézier curve is the Bézier curve of the mapped control points.
			p0 = transform.Apply(p0); p1 = transform.Apply(p1); p2 = transform.Apply(p2); p3 = transform.Apply(p3);
			for (int axis < 2)
			{
				let a0 = (double)(axis == 0 ? p0.x : p0.y), a1 = (double)(axis == 0 ? p1.x : p1.y);
				let a2 = (double)(axis == 0 ? p2.x : p2.y), a3 = (double)(axis == 0 ? p3.x : p3.y);
				// Derivative / 3 = qa t^2 + qb t + qc.
				let qa = -a0 + 3 * a1 - 3 * a2 + a3, qb = 2 * (a0 - 2 * a1 + a2), qc = a1 - a0;
				double[2] roots = default;
				int rootCount = 0;
				if (Math.Abs(qa) < 1e-12)
				{
					if (Math.Abs(qb) > 1e-12) roots[rootCount++] = -qc / qb;
				}
				else
				{
					let disc = qb * qb - 4 * qa * qc;
					if (disc >= 0)
					{
						let s = Math.Sqrt(disc);
						roots[rootCount++] = (-qb + s) / (2 * qa);
						roots[rootCount++] = (-qb - s) / (2 * qa);
					}
				}
				for (int r < rootCount)
				{
					let t = roots[r];
					if (t > 0 && t < 1) Include(Evaluate(p0, p1, p2, p3, (float)t), ref min, ref max);
				}
			}
		}
	}

	static void Include(Vector2 p, ref Vector2 min, ref Vector2 max)
	{
		min = .(Math.Min(min.x, p.x), Math.Min(min.y, p.y));
		max = .(Math.Max(max.x, p.x), Math.Max(max.y, p.y));
	}

	public static Vector2 Evaluate(Vector2 p0, Vector2 p1, Vector2 p2, Vector2 p3, float t)
	{
		let u = 1 - t;
		let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t;
		return .(p0.x * w0 + p1.x * w1 + p2.x * w2 + p3.x * w3, p0.y * w0 + p1.y * w1 + p2.y * w2 + p3.y * w3);
	}

	/// Calls `visit` with every anchor in drawing space (path ID, point index, position).
	public void ForEachWorldPoint(delegate void(uint32, int, Vector2) visit) => VisitPoints(nodes, .Identity, visit);

	static void VisitPoints(List<VectorNode> items, VectorAffine outer, delegate void(uint32, int, Vector2) visit)
	{
		for (let node in items)
		{
			let world = outer * node.transform;
			if (node.kind == .Group) { VisitPoints(node.children, world, visit); continue; }
			for (int i < node.points.Count) visit(node.id, i, world.Apply(node.points[i].position));
		}
	}

	// ---- snapping ----

	/// Snaps a drawing-space position. An anchor within the threshold wins outright (both axes; the point being
	/// dragged, `excludePath`/`excludePoint`, is skipped). Otherwise each axis independently takes the nearest guide
	/// or grid line within the threshold, a guide winning a tie.
	public VectorSnapResult Snap(Vector2 position, VectorSnapSettings settings, List<ImageGuide> guides, uint32 excludePath = 0, int excludePoint = -1)
	{
		VectorSnapResult result = .() { position = position, x = .None, y = .None };
		let threshold = settings.threshold;
		if (threshold <= 0) return result;
		if (settings.points)
		{
			var best = threshold;
			var found = false;
			var target = Vector2.Zero;
			ForEachWorldPoint(scope [&] (path, index, world) =>
			{
				if (path == excludePath && index == excludePoint) return;
				let distance = (world - position).Length;
				if (distance <= best && (!found || distance < best)) { best = distance; target = world; found = true; }
			});
			if (found) { result.position = target; result.x = result.y = .Point; return result; }
		}
		for (int axis < 2)
		{
			let value = axis == 0 ? position.x : position.y;
			var bestDistance = threshold;
			var snapped = value;
			var kind = VectorSnapKind.None;
			if (settings.guides && guides != null)
			{
				for (let guide in guides)
				{
					if (guide.vertical != (axis == 0)) continue;
					let distance = Math.Abs(guide.position - value);
					if (distance <= bestDistance && (kind == .None || distance < bestDistance)) { bestDistance = distance; snapped = guide.position; kind = .Guide; }
				}
			}
			if (settings.grid > 0)
			{
				let origin = axis == 0 ? settings.gridOrigin.x : settings.gridOrigin.y;
				let line = Math.Round((value - origin) / settings.grid) * settings.grid + origin;
				let distance = Math.Abs(line - value);
				if (distance <= bestDistance && (kind == .None || distance < bestDistance)) { bestDistance = distance; snapped = line; kind = .Grid; }
			}
			if (axis == 0) { result.position.x = snapped; result.x = kind; } else { result.position.y = snapped; result.y = kind; }
		}
		return result;
	}

	// ---- text form ----
	//
	//   tvec 1
	//   next <u32>
	//   group <id> "<name>" [transform a b c d e f]
	//     path <id> "<name>" open|closed fill none|#RRGGBBAA stroke none|#RRGGBBAA width <f> join miter|round|bevel
	//          cap butt|round|square miter <f> rule nonzero|evenodd [transform a b c d e f]
	//       p corner|smooth|symmetric <x> <y> <in x> <in y> <out x> <out y>
	//     end
	//   end
	//
	// Floats are written round-trip exact ("R"); names are quoted with \" \\ \n escapes. Parsing is strict: unknown
	// keywords, a future version, non-finite or out-of-range numbers, duplicate/zero IDs or IDs >= next, unbalanced
	// blocks and nesting deeper than MaxDepth are refused.

	public void Serialize(String output)
	{
		output.AppendF("tvec {}\nnext {}\n", Version, nextId);
		WriteNodes(output, nodes, 0);
	}

	static void WriteFloat(String output, float value)
	{
		output.Append(' ');
		(value == 0 ? 0f : value).ToString(output, "R", null);
	}

	static void WriteName(String output, StringView name)
	{
		output.Append(" \"");
		for (let c in name.RawChars)
		{
			if (c == '"' || c == '\\') output.Append('\\');
			if (c == '\n') { output.Append("\\n"); continue; }
			output.Append(c);
		}
		output.Append('"');
	}

	static void WriteColor(String output, bool on, uint8[4] color)
	{
		if (!on) { output.Append(" none"); return; }
		output.AppendF(" #{:X2}{:X2}{:X2}{:X2}", color[0], color[1], color[2], color[3]);
	}

	static void WriteTransform(String output, VectorAffine t)
	{
		if (t.IsIdentity) return;
		output.Append(" transform");
		WriteFloat(output, t.a); WriteFloat(output, t.b); WriteFloat(output, t.c); WriteFloat(output, t.d); WriteFloat(output, t.e); WriteFloat(output, t.f);
	}

	static void WriteNodes(String output, List<VectorNode> items, int depth)
	{
		for (let node in items)
		{
			output.Append(' ', depth * 2);
			if (node.kind == .Group)
			{
				output.AppendF("group {}", node.id); WriteName(output, node.name); WriteTransform(output, node.transform); output.Append('\n');
				WriteNodes(output, node.children, depth + 1);
			}
			else
			{
				let s = node.style;
				output.AppendF("path {}", node.id); WriteName(output, node.name);
				output.Append(node.closed ? " closed" : " open");
				output.Append(" fill"); WriteColor(output, s.fill, s.fillColor);
				output.Append(" stroke"); WriteColor(output, s.stroke, s.strokeColor);
				output.Append(" width"); WriteFloat(output, s.strokeWidth);
				output.Append(" join "); output.Append(s.join == .Miter ? "miter" : (s.join == .Round ? "round" : "bevel"));
				output.Append(" cap "); output.Append(s.cap == .Butt ? "butt" : (s.cap == .Round ? "round" : "square"));
				output.Append(" miter"); WriteFloat(output, s.miterLimit);
				output.Append(" rule "); output.Append(s.fillRule == .NonZero ? "nonzero" : "evenodd");
				WriteTransform(output, node.transform);
				output.Append('\n');
				for (let p in node.points)
				{
					output.Append(' ', depth * 2 + 2);
					output.Append("p "); output.Append(p.kind == .Corner ? "corner" : (p.kind == .Smooth ? "smooth" : "symmetric"));
					WriteFloat(output, p.position.x); WriteFloat(output, p.position.y);
					WriteFloat(output, p.handleIn.x); WriteFloat(output, p.handleIn.y);
					WriteFloat(output, p.handleOut.x); WriteFloat(output, p.handleOut.y);
					output.Append('\n');
				}
			}
			output.Append(' ', depth * 2);
			output.Append("end\n");
		}
	}

	struct Lexer
	{
		StringView mText;
		int mAt;
		public int line;
		public this(StringView text) { mText = text; mAt = 0; line = 1; }

		/// Next token on the current line into `token` (quoted strings unescaped); false at end of line or text.
		public bool Next(String token, out bool quoted) mut
		{
			token.Clear(); quoted = false;
			while (mAt < mText.Length && (mText[mAt] == ' ' || mText[mAt] == '\t' || mText[mAt] == '\r')) mAt++;
			if (mAt >= mText.Length || mText[mAt] == '\n') return false;
			if (mText[mAt] == '"')
			{
				quoted = true; mAt++;
				while (true)
				{
					if (mAt >= mText.Length || mText[mAt] == '\n') { quoted = false; token.Set("\"unterminated"); return true; }
					var c = mText[mAt++];
					if (c == '"') break;
					if (c == '\\')
					{
						if (mAt >= mText.Length) { quoted = false; token.Set("\"unterminated"); return true; }
						c = mText[mAt++];
						if (c == 'n') c = '\n';
						else if (c != '"' && c != '\\') { quoted = false; token.Set("\"bad-escape"); return true; }
					}
					token.Append(c);
				}
				return true;
			}
			while (mAt < mText.Length && !mText[mAt].IsWhiteSpace) token.Append(mText[mAt++]);
			return true;
		}

		/// Moves past the end of the current line; false at end of text.
		public bool NextLine() mut
		{
			while (mAt < mText.Length && mText[mAt] != '\n') mAt++;
			if (mAt >= mText.Length) return false;
			mAt++; line++;
			return true;
		}

		public bool AtEnd => mAt >= mText.Length;
	}

	/// Replaces this drawing with the parsed text. On refusal the drawing is left unchanged and `error` says why.
	/// Empty text is an empty drawing.
	public bool Parse(StringView text, String error)
	{
		let parsed = scope List<VectorNode>();
		defer { ClearAndDeleteItems!(parsed); }
		uint32 parsedNext = 1;
		if (!text.IsEmpty && !ParseInto(text, parsed, ref parsedNext, error)) return false;
		ClearAndDeleteItems!(nodes);
		nodes.AddRange(parsed);
		parsed.Clear();
		nextId = parsedNext;
		return true;
	}

	static bool ParseFloat(StringView token, out float value)
	{
		value = 0;
		if (token.IsEmpty) return false;
		for (let c in token.RawChars)
			if (!(c.IsDigit || c == '-' || c == '+' || c == '.' || c == 'e' || c == 'E')) return false;
		if (!(float.Parse(token) case .Ok(let parsed))) return false;
		value = parsed;
		return !value.IsNaN && !value.IsInfinity && Math.Abs(value) <= MaxCoordinate;
	}

	static bool ParseColor(StringView token, ref uint8[4] color, out bool on)
	{
		on = false;
		if (token == "none") return true;
		if (token.Length != 9 || token[0] != '#') return false;
		for (int i < 4)
		{
			int value = 0;
			for (int j < 2)
			{
				let c = token[1 + i * 2 + j];
				int digit = c.IsDigit ? c - '0' : (c >= 'A' && c <= 'F' ? c - 'A' + 10 : (c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1));
				if (digit < 0) return false;
				value = value * 16 + digit;
			}
			color[i] = (uint8)value;
		}
		on = true;
		return true;
	}

	static bool ParseInto(StringView text, List<VectorNode> outNodes, ref uint32 outNext, String error)
	{
		var lex = Lexer(text);
		let token = scope String();
		bool quoted;
		let stack = scope List<List<VectorNode>>();
		let openPaths = scope List<VectorNode>();
		let seen = scope HashSet<uint32>();
		let ids = scope List<(uint32 id, int line)>();
		stack.Add(outNodes);
		openPaths.Add(null);
		bool sawHeader = false, sawNext = false;
		uint32 next = 0;

		mixin Fail(StringView why)
		{
			error.Set(scope $"vector source line {lex.line}: {why}");
			return false;
		}

		while (true)
		{
			if (lex.Next(token, out quoted))
			{
				if (!sawHeader)
				{
					if (token != "tvec" || !lex.Next(token, out quoted)) Fail!("missing 'tvec <version>' header");
					if (!(int32.Parse(token) case .Ok(let version))) Fail!(scope $"bad version '{token}'");
					if (version > Version) Fail!(scope $"version {version} is newer than this engine's {Version}");
					if (version < 1) Fail!(scope $"bad version {version}");
					sawHeader = true;
				}
				else if (token == "next")
				{
					if (sawNext || !lex.Next(token, out quoted)) Fail!("bad 'next' line");
					if (!(uint32.Parse(token) case .Ok(let parsedNext)) || parsedNext == 0) Fail!("bad 'next' line");
					next = parsedNext;
					sawNext = true;
				}
				else if (token == "end")
				{
					if (stack.Count == 1) Fail!("'end' without an open group or path");
					let path = openPaths.PopBack();
					stack.PopBack();
					if (path != null && path.points.Count == 0) Fail!(scope $"path {path.id} has no points");
				}
				else if (token == "p")
				{
					let path = openPaths.Back;
					if (path == null) Fail!("point outside a path");
					if (path.points.Count >= MaxPoints) Fail!("too many points");
					VectorPoint point = default;
					if (!lex.Next(token, out quoted)) Fail!("point kind missing");
					if (token == "corner") point.kind = .Corner;
					else if (token == "smooth") point.kind = .Smooth;
					else if (token == "symmetric") point.kind = .Symmetric;
					else Fail!(scope $"unknown point kind '{token}'");
					float[6] v = default;
					for (int i < 6)
						if (!lex.Next(token, out quoted) || !ParseFloat(token, out v[i])) Fail!("bad point coordinate");
					point.position = .(v[0], v[1]); point.handleIn = .(v[2], v[3]); point.handleOut = .(v[4], v[5]);
					path.points.Add(point);
				}
				else if (token == "group" || token == "path")
				{
					if (openPaths.Back != null) Fail!("a path cannot contain nodes");
					if (stack.Count > MaxDepth) Fail!("nesting deeper than 64");
					let node = new VectorNode();
					node.kind = token == "group" ? .Group : .Path;
					stack.Back.Add(node);
					if (!lex.Next(token, out quoted)) Fail!("bad node id");
					if (!(uint32.Parse(token) case .Ok(let parsedId)) || parsedId == 0) Fail!("bad node id");
					node.id = parsedId;
					if (!seen.Add(node.id)) Fail!(scope $"duplicate node id {node.id}");
					ids.Add((node.id, lex.line));
					if (!lex.Next(token, out quoted) || !quoted) Fail!("node name must be a quoted string");
					node.name.Set(token);
					if (node.kind == .Path)
					{
						if (!lex.Next(token, out quoted) || (token != "open" && token != "closed")) Fail!("path must say open or closed");
						node.closed = token == "closed";
					}
					while (lex.Next(token, out quoted))
					{
						let key = scope String(token);
						if (key == "transform")
						{
							float[6] m = default;
							for (int i < 6)
								if (!lex.Next(token, out quoted) || !ParseFloat(token, out m[i])) Fail!("bad transform");
							node.transform = .(m[0], m[1], m[2], m[3], m[4], m[5]);
							continue;
						}
						if (node.kind != .Path) Fail!(scope $"unknown group key '{key}'");
						if (!lex.Next(token, out quoted)) Fail!(scope $"'{key}' needs a value");
						var style = ref node.style;
						float number;
						switch (key)
						{
						case "fill": if (!ParseColor(token, ref style.fillColor, out style.fill)) Fail!("bad fill colour");
						case "stroke": if (!ParseColor(token, ref style.strokeColor, out style.stroke)) Fail!("bad stroke colour");
						case "width":
							if (!ParseFloat(token, out number) || number < 0) Fail!("bad stroke width");
							style.strokeWidth = number;
						case "miter":
							if (!ParseFloat(token, out number) || number < 1) Fail!("bad miter limit");
							style.miterLimit = number;
						case "join":
							if (token == "miter") style.join = .Miter; else if (token == "round") style.join = .Round;
							else if (token == "bevel") style.join = .Bevel; else Fail!(scope $"unknown join '{token}'");
						case "cap":
							if (token == "butt") style.cap = .Butt; else if (token == "round") style.cap = .Round;
							else if (token == "square") style.cap = .Square; else Fail!(scope $"unknown cap '{token}'");
						case "rule":
							if (token == "nonzero") style.fillRule = .NonZero; else if (token == "evenodd") style.fillRule = .EvenOdd;
							else Fail!(scope $"unknown fill rule '{token}'");
						default: Fail!(scope $"unknown path key '{key}'");
						}
					}
					stack.Add(node.kind == .Group ? node.children : null);
					openPaths.Add(node.kind == .Path ? node : null);
					// Nothing more on this line was consumed above (the key loop ran to the end of it).
					if (!lex.NextLine()) break;
					continue;
				}
				else Fail!(scope $"unknown keyword '{token}'");
				if (lex.Next(token, out quoted)) Fail!(scope $"unexpected '{token}' at end of line");
			}
			if (!lex.NextLine()) break;
		}
		if (!sawHeader) Fail!("missing 'tvec <version>' header");
		if (!sawNext) Fail!("missing 'next' line");
		if (stack.Count != 1) Fail!("unterminated group or path (missing 'end')");
		for (let entry in ids)
			if (entry.id >= next) { error.Set(scope $"vector source line {entry.line}: node id {entry.id} is not below next {next}"); return false; }
		outNext = next;
		return true;
	}
}

/// D7a: a vector layer's source text before and after one edit.
class ImageVectorSourceEdit : ImageEdit
{
	uint32 mLayerId;
	String mBefore = new .() ~ delete _;
	String mAfter = new .() ~ delete _;
	public this(uint32 layerId, StringView before, StringView after) { mLayerId = layerId; mBefore.Set(before); mAfter.Set(after); }
	public override void Undo(ImageDocument document) => document.Find(mLayerId).vectorSource.Set(mBefore);
	public override void Redo(ImageDocument document) => document.Find(mLayerId).vectorSource.Set(mAfter);
	public override int Bytes => mBefore.Length + mAfter.Length + 64;
}

extension ImageDocument
{
	/// Parses a vector layer's source into `outDrawing`. False (with `error`) for a raster layer or unreadable source.
	public bool ReadVector(ImageLayer layer, VectorDrawing outDrawing, String error)
	{
		if (layer == null || layer.kind != .Vector) { error.Set("not a vector layer"); return false; }
		return outDrawing.Parse(layer.vectorSource, error);
	}

	/// Runs one vector edit as one undo step: parse the layer source, let `edit` change the drawing (returning false
	/// cancels), write it back. A change that leaves the serialized drawing identical records nothing. Source the
	/// engine cannot parse (a future version, damage) is refused and left exactly as it was.
	public bool EditVector(ImageLayer layer, delegate bool(VectorDrawing drawing) edit, String error)
	{
		let drawing = scope VectorDrawing();
		if (!ReadVector(layer, drawing, error)) return false;
		let before = scope String();
		drawing.Serialize(before);
		if (!edit(drawing)) { if (error.IsEmpty) error.Set("vector edit refused"); return false; }
		let after = scope String();
		drawing.Serialize(after);
		if (after == before) return true;
		History.Push(this, new ImageVectorSourceEdit(layer.id, layer.vectorSource, after));
		layer.vectorSource.Set(after);
		return true;
	}

	/// Replaces a vector layer's source with text that must parse (one undo step).
	public bool SetVectorSource(ImageLayer layer, StringView source, String error)
	{
		let drawing = scope VectorDrawing();
		if (layer == null || layer.kind != .Vector) { error.Set("not a vector layer"); return false; }
		if (!drawing.Parse(source, error)) return false;
		if (layer.vectorSource == source) return true;
		History.Push(this, new ImageVectorSourceEdit(layer.id, layer.vectorSource, source));
		layer.vectorSource.Set(source);
		return true;
	}
}
