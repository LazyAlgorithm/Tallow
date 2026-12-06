using System;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// A convex point set inflated by radius: circle = 1 point, capsule and segment
// = 2, box and polygon = their corners. One distance routine covers every pair.
struct ConvexProxy
{
	public int count;
	public float radius;
	public Vector2D[PolygonShape.MaxVertices] points;

	public void Add(Vector2D point) mut
	{
		points[count++] = point;
	}

	public int Support(Vector2D direction)
	{
		int best = 0;
		float bestDot = Vector2D.Dot(points[0], direction);
		for (int i = 1; i < count; i++)
		{
			float dot = Vector2D.Dot(points[i], direction);
			if (dot > bestDot)
			{
				best = i;
				bestDot = dot;
			}
		}
		return best;
	}
}

struct ProxyDistance
{
	// Surface separation; negative is penetration depth.
	public float distance;
	public Vector2D pointA;
	public Vector2D pointB;
	// Unit, from B toward A.
	public Vector2D normal;
}

// Deterministic 2D GJK with an EPA fallback for overlapping cores: fixed
// iteration caps, lowest index wins ties, no heap use.
static class ConvexDistance
{
	// Cores closer than this are resolved by EPA (the GJK normal is noise there).
	private const float CoreEpsilon = 0.00001f;
	private const int MaxIterations = 64;
	// A Minkowski difference of two 64-gons has at most 128 corners.
	private const int MaxPolytope = PolygonShape.MaxVertices * 2 + 4;

	// A vertex of the Minkowski difference B - A.
	struct Vertex
	{
		public Vector2D a;
		public Vector2D b;
		public Vector2D w;
		public int indexA;
		public int indexB;
		public float weight;
	}

	// offsetA translates A (used to sweep it).
	// The GJK simplex supplies a distance upper bound even when the closest
	// features have not converged. EPA's penetration estimate is for witnesses.
	public static ProxyDistance Compute(ConvexProxy* proxyA, Vector2D offsetA, ConvexProxy* proxyB,
		float* upperSeparation = null)
	{
		ProxyDistance result = default;
		Vector2D pointA, pointB;
		bool validWitness = true;
		if (!Gjk(proxyA, offsetA, proxyB, out pointA, out pointB, upperSeparation != null ? &validWitness : null))
		{
			Vector2D delta = pointA - pointB;
			float length = delta.Length;
			result.normal = delta / length;
			result.distance = length;
			if (upperSeparation != null)
				*upperSeparation = length - (proxyA.radius + proxyB.radius);
		}
		else
		{
			if (upperSeparation != null)
				*upperSeparation = validWitness ? (pointA - pointB).Length - (proxyA.radius + proxyB.radius) : float.MaxValue;
			float depth;
			Epa(proxyA, offsetA, proxyB, out result.normal, out depth, out pointA, out pointB);
			result.distance = -depth;
		}

		result.distance -= proxyA.radius + proxyB.radius;
		result.pointA = pointA - result.normal * proxyA.radius;
		result.pointB = pointB + result.normal * proxyB.radius;
		return result;
	}

	private static Vertex MakeVertex(ConvexProxy* proxyA, Vector2D offsetA, int indexA, ConvexProxy* proxyB, int indexB)
	{
		Vertex v = default;
		v.indexA = indexA;
		v.indexB = indexB;
		v.a = proxyA.points[indexA] + offsetA;
		v.b = proxyB.points[indexB];
		v.w = v.b - v.a;
		return v;
	}

	private static Vertex Support(ConvexProxy* proxyA, Vector2D offsetA, ConvexProxy* proxyB, Vector2D direction)
	{
		return MakeVertex(proxyA, offsetA, proxyA.Support(-direction), proxyB, proxyB.Support(direction));
	}

	// Returns true when the cores overlap or touch; otherwise the closest points.
	private static bool Gjk(ConvexProxy* proxyA, Vector2D offsetA, ConvexProxy* proxyB, out Vector2D pointA, out Vector2D pointB,
		bool* validWitness)
	{
		Vertex[3] simplex = default;
		simplex[0] = MakeVertex(proxyA, offsetA, 0, proxyB, 0);
		int count = 1;

		for (int iteration = 0; iteration < MaxIterations; iteration++)
		{
			if (count == 2)
				SolveEdge(ref simplex, ref count);
			else if (count == 3)
				SolveTriangle(ref simplex, ref count);
			else
				simplex[0].weight = 1.0f;

			if (count == 3)
				break;

			Vector2D closest = simplex[0].w * simplex[0].weight;
			if (count == 2)
				closest += simplex[1].w * simplex[1].weight;
			if (closest.LengthSquared <= CoreEpsilon * CoreEpsilon)
				break;

			// For an edge, the perpendicular is more accurate than the closest point.
			Vector2D direction = -closest;
			if (count == 2)
			{
				Vector2D perpendicular = (simplex[1].w - simplex[0].w).Perp;
				direction = Vector2D.Dot(perpendicular, direction) >= 0.0f ? perpendicular : -perpendicular;
			}

			Vertex next = Support(proxyA, offsetA, proxyB, direction);
			bool repeated = false;
			for (int i = 0; i < count; i++)
				repeated |= simplex[i].indexA == next.indexA && simplex[i].indexB == next.indexB;
			// Ties along a flat face offer new corners that get no closer; stop there.
			if (repeated || Vector2D.Dot(next.w - simplex[0].w, direction) <= CoreEpsilon * direction.Length)
				break;
			simplex[count++] = next;
		}

		pointA = .Zero;
		pointB = .Zero;
		// A capped loop can leave the last simplex unsolved.
		if (count == 3)
			SolveTriangle(ref simplex, ref count);
		if (count == 3)
		{
			// Validate a zero upper bound without the float area products used
			// by simplex reduction, which can underflow for thin triangles.
			if (validWitness != null)
			{
				double ab = CrossDouble(simplex[0].w, simplex[1].w);
				double bc = CrossDouble(simplex[1].w, simplex[2].w);
				double ca = CrossDouble(simplex[2].w, simplex[0].w);
				double area = ab + bc + ca;
				*validWitness = (area > 0.0 && ab >= 0.0 && bc >= 0.0 && ca >= 0.0)
					|| (area < 0.0 && ab <= 0.0 && bc <= 0.0 && ca <= 0.0);
			}
			return true;
		}
		if (count == 2)
			SolveEdge(ref simplex, ref count);
		else
			simplex[0].weight = 1.0f;
		for (int i = 0; i < count; i++)
		{
			pointA += simplex[i].a * simplex[i].weight;
			pointB += simplex[i].b * simplex[i].weight;
		}
		return (pointA - pointB).LengthSquared <= CoreEpsilon * CoreEpsilon;
	}

	private static double CrossDouble(Vector2D a, Vector2D b) => (double)a.x * b.y - (double)a.y * b.x;

	private static void SolveEdge(ref Vertex[3] simplex, ref int count)
	{
		Vector2D a = simplex[0].w;
		Vector2D edge = simplex[1].w - a;
		float lengthSquared = edge.LengthSquared;
		float t = lengthSquared > 0.0f ? -Vector2D.Dot(a, edge) / lengthSquared : 0.0f;
		if (t <= 0.0f)
		{
			simplex[0].weight = 1.0f;
			count = 1;
		}
		else if (t >= 1.0f)
		{
			simplex[0] = simplex[1];
			simplex[0].weight = 1.0f;
			count = 1;
		}
		else
		{
			simplex[0].weight = 1.0f - t;
			simplex[1].weight = t;
			count = 2;
		}
	}

	// Keeps the triangle (count 3) when it contains the origin, else its closest edge.
	private static void SolveTriangle(ref Vertex[3] simplex, ref int count)
	{
		Vector2D a = simplex[0].w;
		Vector2D b = simplex[1].w;
		Vector2D c = simplex[2].w;
		float area = Vector2D.Cross(b - a, c - a);
		if (area != 0.0f
			&& Vector2D.Cross(b - a, -a) * area >= 0.0f
			&& Vector2D.Cross(c - b, -b) * area >= 0.0f
			&& Vector2D.Cross(a - c, -c) * area >= 0.0f)
			return;

		Vertex[3] best = default;
		int bestCount = 0;
		float bestSquared = float.MaxValue;
		for (int i = 0; i < 3; i++)
		{
			Vertex[3] edge = default;
			edge[0] = simplex[i];
			edge[1] = simplex[(i + 1) % 3];
			int edgeCount = 2;
			SolveEdge(ref edge, ref edgeCount);
			Vector2D closest = edge[0].w * edge[0].weight;
			if (edgeCount == 2)
				closest += edge[1].w * edge[1].weight;
			if (closest.LengthSquared < bestSquared)
			{
				bestSquared = closest.LengthSquared;
				best = edge;
				bestCount = edgeCount;
			}
		}
		simplex = best;
		count = bestCount;
	}

	// Penetration of overlapping cores: grow a polytope inside B - A until its
	// edge nearest the origin lies on the boundary.
	private static void Epa(ConvexProxy* proxyA, Vector2D offsetA, ConvexProxy* proxyB,
		out Vector2D normal, out float depth, out Vector2D pointA, out Vector2D pointB)
	{
		Vertex[MaxPolytope] polytope = default;
		polytope[0] = Support(proxyA, offsetA, proxyB, .(1.0f, 0.0f));
		polytope[1] = Support(proxyA, offsetA, proxyB, .(-1.0f, 0.0f));
		if ((polytope[1].w - polytope[0].w).LengthSquared <= CoreEpsilon * CoreEpsilon)
			polytope[1] = Support(proxyA, offsetA, proxyB, .(0.0f, 1.0f));
		if ((polytope[1].w - polytope[0].w).LengthSquared <= CoreEpsilon * CoreEpsilon)
			polytope[1] = Support(proxyA, offsetA, proxyB, .(0.0f, -1.0f));

		Vector2D line = polytope[1].w - polytope[0].w;
		Vector2D side = line.LengthSquared > 0.0f ? line.Perp.Normalized : Vector2D(0.0f, 1.0f);
		polytope[2] = Support(proxyA, offsetA, proxyB, side);
		if (Math.Abs(Vector2D.Dot(polytope[2].w - polytope[0].w, side)) <= CoreEpsilon)
			polytope[2] = Support(proxyA, offsetA, proxyB, -side);

		float height = Vector2D.Dot(polytope[2].w - polytope[0].w, side);
		if (line.LengthSquared == 0.0f || Math.Abs(height) <= CoreEpsilon)
		{
			// Flat difference (point or collinear segments): the cores only touch.
			normal = side;
			depth = 0.0f;
			pointA = polytope[0].a;
			pointB = polytope[0].b;
			float lengthSquared = line.LengthSquared;
			if (lengthSquared > 0.0f)
			{
				float s = Math.Clamp(-Vector2D.Dot(polytope[0].w, line) / lengthSquared, 0.0f, 1.0f);
				pointA += (polytope[1].a - polytope[0].a) * s;
				pointB += (polytope[1].b - polytope[0].b) * s;
			}
			return;
		}

		int count = 3;
		if (height < 0.0f) // wind counter-clockwise
		{
			Vertex swap = polytope[1];
			polytope[1] = polytope[2];
			polytope[2] = swap;
		}

		int bestEdge = 0;
		while (true)
		{
			depth = float.MaxValue;
			normal = side;
			for (int i = 0; i < count; i++)
			{
				Vector2D edge = polytope[(i + 1) % count].w - polytope[i].w;
				Vector2D outward = Vector2D(edge.y, -edge.x).Normalized;
				if (outward.LengthSquared == 0.0f)
					continue;
				float distance = Vector2D.Dot(outward, polytope[i].w);
				if (distance < depth)
				{
					depth = distance;
					normal = outward;
					bestEdge = i;
				}
			}

			if (count == MaxPolytope)
				break;
			Vertex next = Support(proxyA, offsetA, proxyB, normal);
			if (Vector2D.Dot(next.w, normal) - depth <= CoreEpsilon)
				break;

			for (int i = count; i > bestEdge + 1; i--)
				polytope[i] = polytope[i - 1];
			polytope[bestEdge + 1] = next;
			count++;
		}

		Vertex from = polytope[bestEdge];
		Vertex to = polytope[(bestEdge + 1) % count];
		Vector2D span = to.w - from.w;
		float t = Math.Clamp(-Vector2D.Dot(from.w, span) / span.LengthSquared, 0.0f, 1.0f);
		pointA = from.a + (to.a - from.a) * t;
		pointB = from.b + (to.b - from.b) * t;
		depth = Math.Max(depth, 0.0f);
	}
}
