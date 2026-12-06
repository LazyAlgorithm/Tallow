using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

public struct RayHit
{
	public uint32 bodyToken;
	public int colliderIndex;
	public Vector2D point;
	// Outward surface normal; for an origin inside a solid shape, -direction.
	public Vector2D normal;
	public float distance;
	public bool isSensor;

	// Result order: distance, then body token, then collider index.
	public bool IsBefore(RayHit other)
	{
		if (distance != other.distance)
			return distance < other.distance;
		if (bodyToken != other.bodyToken)
			return bodyToken < other.bodyToken;
		return colliderIndex < other.colliderIndex;
	}
}

// Analytic ray tests in body-local space. direction is unit length; distance
// and normal are the nearest hit so far and only ever get closer.
static class RayGeometry
{
	public static void Circle(Vector2D origin, Vector2D direction, Vector2D center, float radius, ref float distance, ref Vector2D normal)
	{
		Vector2D offset = origin - center;
		float c = offset.LengthSquared - radius * radius;
		if (c <= 0.0f)
		{
			distance = 0.0f;
			normal = -direction;
			return;
		}

		float b = Vector2D.Dot(offset, direction);
		if (b > 0.0f)
			return;

		// Perpendicular form of b*b - c: stays accurate for far origins.
		Vector2D perpendicular = offset - direction * b;
		float discriminant = radius * radius - perpendicular.LengthSquared;
		if (discriminant < 0.0f)
			return;

		float t = Math.Max(-b - PhysicsMath.Sqrt(discriminant), 0.0f);
		if (t < distance)
		{
			distance = t;
			normal = (offset + direction * t).Normalized;
		}
	}

	// The front face is the left of a -> b; one-sided segments ignore the back.
	public static void Segment(Vector2D origin, Vector2D direction, Vector2D a, Vector2D b, bool twoSided, ref float distance, ref Vector2D normal)
	{
		Vector2D edge = b - a;
		float denominator = Vector2D.Cross(direction, edge);
		// Positive when the ray travels against the front normal.
		if (denominator == 0.0f || (!twoSided && denominator < 0.0f))
			return;

		Vector2D toStart = a - origin;
		float t = Vector2D.Cross(toStart, edge) / denominator;
		float s = Vector2D.Cross(toStart, direction) / denominator;
		if (t < 0.0f || t >= distance || s < 0.0f || s > 1.0f)
			return;

		distance = t;
		Vector2D front = edge.Perp.Normalized;
		normal = denominator > 0.0f ? front : -front;
	}

	// A solid convex core (CCW; two vertices for a capsule) inflated by radius.
	public static void Convex(Vector2D origin, Vector2D direction, Span<Vector2D> vertices, float radius, ref float distance, ref Vector2D normal)
	{
		int count = vertices.Length;
		bool inside = count >= 3;
		for (int i = 0; i < count; i++)
		{
			Vector2D a = vertices[i];
			Vector2D b = vertices[(i + 1) % count];
			Vector2D edge = b - a;
			if (Vector2D.Cross(edge, origin - a) < 0.0f)
				inside = false;

			if (radius > 0.0f)
			{
				float lengthSquared = edge.LengthSquared;
				float s = lengthSquared > 0.0f ? Math.Clamp(Vector2D.Dot(origin - a, edge) / lengthSquared, 0.0f, 1.0f) : 0.0f;
				if ((origin - (a + edge * s)).LengthSquared <= radius * radius)
				{
					distance = 0.0f;
					normal = -direction;
					return;
				}
				Circle(origin, direction, a, radius, ref distance, ref normal);
			}

			// Reversed endpoints put the segment's front on the outward side.
			Vector2D shift = Vector2D(edge.y, -edge.x).Normalized * radius;
			Segment(origin, direction, b + shift, a + shift, false, ref distance, ref normal);
		}

		if (inside)
		{
			distance = 0.0f;
			normal = -direction;
		}
	}
}

extension PhysicsWorld
{
	private List<int> queryCandidates = new .() ~ delete _;
	private bool queryTreeStale = true;

	// Closest hit within distance. Returns 1 (hit written), 0 (miss) or -1
	// (invalid input); hit is only written when the result is 1.
	// Queries read the state between steps and see no still-queued commands.
	public int Raycast(Vector2D origin, Vector2D direction, float distance, ref RayHit hit,
		uint32 mask = 0xFFFFFFFF, uint32 exclude = 0, bool sensors = false)
	{
		RayHit[1] closest = default;
		int total = RaycastAll(origin, direction, distance, .(&closest[0], 1), mask, exclude, sensors);
		if (total <= 0)
			return total;
		hit = closest[0];
		return 1;
	}

	// One hit per collider, sorted by distance, body token, collider index.
	// Writes the first hits.Length of them and returns the total count (an empty
	// span only counts), or -1 for invalid input with hits untouched. mask
	// selects collider category bits, ignoring the physical pair filter; exclude
	// is a body token (0 = none).
	public int RaycastAll(Vector2D origin, Vector2D direction, float distance, Span<RayHit> hits,
		uint32 mask = 0xFFFFFFFF, uint32 exclude = 0, bool sensors = false)
	{
		// Written so that NaN fails every test.
		if (!(Math.Abs(origin.x) <= float.MaxValue && Math.Abs(origin.y) <= float.MaxValue
			&& Math.Abs(direction.x) <= float.MaxValue && Math.Abs(direction.y) <= float.MaxValue
			&& distance >= 0.0f && distance <= float.MaxValue))
			return InvalidQuery();

		// Pre-scale so squaring a huge or tiny direction cannot overflow.
		float scale = Math.Max(Math.Abs(direction.x), Math.Abs(direction.y));
		if (scale == 0.0f)
			return InvalidQuery();
		Vector2D unit = Vector2D(direction.x / scale, direction.y / scale).Normalized;

		using (syncMonitor.Enter())
		{
			queryCount++;
			SyncQueryTree();

			// shortcut: the tree segment is capped so its separating-axis products
			// stay finite; raise it if a world ever spans more than 1e15 m.
			Vector2D end = origin + unit * Math.Min(distance, 1e15f);
			treeBroadphase.QueryRay(origin, end, queryCandidates);

			int total = 0;
			for (int slot in queryCandidates)
			{
				uint32 token = storage.tokens[slot];
				if (token == exclude && exclude != 0)
					continue;

				Vector2D position = storage.positions[slot];
				float rotation = storage.rotations[slot];
				Vector2D localOrigin = (origin - position).InvRotate(rotation);
				Vector2D localDirection = unit.InvRotate(rotation);

				for (int shape = shapes.GetFirstShapeIndex(slot); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
				{
					var meta = ref shapes.metas[shape];
					if ((meta.filter.Normalized.categoryBits & mask) == 0 || (meta.isSensor && !sensors))
						continue;

					float t = float.MaxValue;
					Vector2D normal = .Zero;
					CastShape(shape, localOrigin, localDirection, ref t, ref normal);
					if (t == float.MaxValue || t > distance)
						continue;

					RayHit hit = .();
					hit.bodyToken = token;
					hit.colliderIndex = meta.colliderIndex;
					hit.distance = t;
					hit.point = origin + unit * t;
					hit.normal = normal.Rotate(rotation);
					hit.isSensor = meta.isSensor;

					InsertHit(hits, total, hit);
					total++;
				}
			}
			return total;
		}
	}

	// Bounded insertion keeps the first hits.Length without scratch memory; total
	// is the number of hits offered before this one.
	private static void InsertHit(Span<RayHit> hits, int total, RayHit hit)
	{
		int place = Math.Min(total, hits.Length);
		while (place > 0 && hit.IsBefore(hits[place - 1]))
		{
			if (place < hits.Length)
				hits[place] = hits[place - 1];
			place--;
		}
		if (place < hits.Length)
			hits[place] = hit;
	}

	private int InvalidQuery()
	{
		Report(.InvalidQuery, "query rejected: non-finite or degenerate input");
		return -1;
	}

	// shortcut: any step, restore or shape change costs one O(bodies) refresh on
	// the next query; track moved bodies if that shows up in profiles.
	private void SyncQueryTree()
	{
		if (!queryTreeStale && !shapes.geometryChanged)
			return;

		storage.UpdateAABBs();
		treeBroadphase.Sync(storage);
		queryTreeStale = false;
		shapes.geometryChanged = false;
	}

	private void CastShape(int shapeIndex, Vector2D origin, Vector2D direction, ref float distance, ref Vector2D normal)
	{
		var meta = ref shapes.metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle:
			CircleShape circle = shapes.circles[meta.poolIndex];
			RayGeometry.Circle(origin, direction, circle.offset, circle.radius, ref distance, ref normal);
		case .Box:
			BoxShape boxShape = shapes.boxes[meta.poolIndex];
			Vector2D half = boxShape.halfExtents;
			Vector2D center = boxShape.offset;
			Vector2D[4] corners = .(center - half, center + .(half.x, -half.y), center + half, center + .(-half.x, half.y));
			RayGeometry.Convex(origin, direction, .(&corners[0], 4), 0.0f, ref distance, ref normal);
		case .Capsule:
			CapsuleShape capsule = shapes.capsules[meta.poolIndex];
			Vector2D[2] ends = .(capsule.p1, capsule.p2);
			RayGeometry.Convex(origin, direction, .(&ends[0], 2), capsule.radius, ref distance, ref normal);
		case .Polygon:
			var polygon = ref shapes.polygons[meta.poolIndex];
			RayGeometry.Convex(origin, direction, .(&polygon.vertices[0], polygon.count), polygon.radius, ref distance, ref normal);
		case .Segment:
			SegmentShape segment = shapes.segments[meta.poolIndex];
			RayGeometry.Segment(origin, direction, segment.p1, segment.p2, !segment.isOneSided, ref distance, ref normal);
		case .Chain:
			ChainShape chain = shapes.chains[meta.poolIndex];
			for (int i = 0; i < chain.SegmentCount; i++)
				RayGeometry.Segment(origin, direction, chain.GetSegmentStart(i), chain.GetSegmentEnd(i), chain.isTwoSided, ref distance, ref normal);
		default:
		}
	}
}
