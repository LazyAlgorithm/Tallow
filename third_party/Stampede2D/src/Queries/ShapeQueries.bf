using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

public struct ShapeDistance
{
	// Surface separation; negative is penetration depth.
	public float distance;
	public Vector2D pointA;
	public Vector2D pointB;
	// Unit, from B toward A.
	public Vector2D normal;
}

// Shape casts and overlap tests. Hits reuse RayHit: distance is the travel along
// the unit direction at impact, point lies on the hit collider and normal points
// from it toward the query shape. All queries share RaycastAll's rules: one hit
// per collider, sorted by distance, body token, collider index; the first
// hits.Length are written and the total returned (an empty span only counts);
// -1 for invalid input with hits untouched.
extension PhysicsWorld
{
	// Shapes within this separation count as touching.
	private const float TouchTolerance = 0.0001f;
	// shortcut: a near-tangent cast that has not converged by then is a miss.
	private const int MaxCastIterations = 64;

	// Sweeps desc, placed at centre and angle, by distance along direction.
	// distance 0 is a pure overlap test and ignores direction. A shape already
	// overlapping at the start hits at distance 0, with the minimum-translation
	// normal. One-sided segments and chains stop only casts hitting their front.
	public int QueryShape(ColliderDesc desc, Vector2D centre, float angle, Vector2D direction, float distance,
		Span<RayHit> hits, uint32 mask = 0xFFFFFFFF, uint32 exclude = 0, bool sensors = false)
	{
		if (!IsFinite(centre) || !(Math.Abs(angle) <= float.MaxValue) || !(distance >= 0.0f && distance <= float.MaxValue))
			return InvalidQuery();

		Vector2D unit = .Zero;
		if (distance > 0.0f)
		{
			float scale = Math.Max(Math.Abs(direction.x), Math.Abs(direction.y));
			if (!IsFinite(direction) || scale == 0.0f)
				return InvalidQuery();
			unit = Vector2D(direction.x / scale, direction.y / scale).Normalized;
		}

		ConvexProxy query = default;
		if (!BuildQueryProxy(desc, angle, ref query))
			return InvalidQuery();

		return QueryProxy(&query, centre, unit, distance, hits, mask, exclude, sensors);
	}

	// Colliders containing point (boundary included).
	public int OverlapPoint(Vector2D point, Span<RayHit> hits, uint32 mask = 0xFFFFFFFF, uint32 exclude = 0, bool sensors = false)
	{
		if (!IsFinite(point))
			return InvalidQuery();

		ConvexProxy query = default;
		query.Add(.Zero);
		return QueryProxy(&query, point, .Zero, 0.0f, hits, mask, exclude, sensors);
	}

	// Colliders whose geometry (not just bounds) overlaps region.
	public int OverlapAABB(AABB region, Span<RayHit> hits, uint32 mask = 0xFFFFFFFF, uint32 exclude = 0, bool sensors = false)
	{
		if (!IsFinite(region.min) || !IsFinite(region.max) || !region.IsValid)
			return InvalidQuery();

		Vector2D centre = region.Center;
		Vector2D half = region.Extents;
		ConvexProxy query = default;
		query.Add(.(-half.x, -half.y));
		query.Add(.(half.x, -half.y));
		query.Add(.(half.x, half.y));
		query.Add(.(-half.x, half.y));
		return QueryProxy(&query, centre, .Zero, 0.0f, hits, mask, exclude, sensors);
	}

	// Closest point of a solid shape to point (point itself when inside). False
	// for a stale shape or non-finite point.
	public bool ClosestPoint(ShapeId shape, Vector2D point, out Vector2D closest)
	{
		closest = .Zero;
		if (!IsFinite(point))
		{
			InvalidQuery();
			return false;
		}

		using (syncMonitor.Enter())
		{
			int index;
			if (!shapes.TryGetMeta(shape, out index))
			{
				Report(.InvalidShape, "query rejected: stale or invalid collider");
				return false;
			}
			queryCount++;

			ConvexProxy query = default;
			query.Add(.Zero);
			ConvexProxy part = default;
			ProxyDistance best = default;
			best.distance = float.MaxValue;
			for (int i = 0; i < PartCount(index); i++)
			{
				Vector2D front;
				BuildShapeProxy(index, i, point, ref part, out front);
				ProxyDistance current = ConvexDistance.Compute(&query, .Zero, &part);
				if (current.distance < best.distance)
					best = current;
			}
			closest = best.distance <= 0.0f ? point : point + best.pointB;
			return true;
		}
	}

	// Separation between two colliders (chains: the closest or deepest link).
	// False for a stale shape.
	public bool Distance(ShapeId shapeA, ShapeId shapeB, out ShapeDistance result)
	{
		result = default;
		using (syncMonitor.Enter())
		{
			int indexA, indexB;
			bool validA = shapes.TryGetMeta(shapeA, out indexA);
			bool validB = shapes.TryGetMeta(shapeB, out indexB);
			if (!validA || !validB)
			{
				Report(.InvalidShape, "query rejected: stale or invalid collider");
				return false;
			}
			queryCount++;

			Vector2D origin = storage.positions[shapes.metas[indexA].bodyIndex];
			ConvexProxy a = default;
			ConvexProxy b = default;
			ProxyDistance best = default;
			best.distance = float.MaxValue;
			Vector2D front;
			for (int i = 0; i < PartCount(indexA); i++)
			{
				BuildShapeProxy(indexA, i, origin, ref a, out front);
				for (int j = 0; j < PartCount(indexB); j++)
				{
					BuildShapeProxy(indexB, j, origin, ref b, out front);
					ProxyDistance current = ConvexDistance.Compute(&a, .Zero, &b);
					if (current.distance < best.distance)
						best = current;
				}
			}

			result.distance = best.distance;
			result.pointA = origin + best.pointA;
			result.pointB = origin + best.pointB;
			result.normal = best.normal;
			return true;
		}
	}

	private static bool IsFinite(Vector2D v) => Math.Abs(v.x) <= float.MaxValue && Math.Abs(v.y) <= float.MaxValue;

	// Rotated core points of desc relative to its centre; false for bad dimensions.
	private static bool BuildQueryProxy(ColliderDesc desc, float angle, ref ConvexProxy proxy)
	{
		// Written so that NaN fails every test.
		switch (desc.type)
		{
		case .Circle:
			if (!(desc.radius > 0.0f && desc.radius <= float.MaxValue))
				return false;
			proxy.radius = desc.radius;
			proxy.Add(.Zero);
		case .Box:
			Vector2D half = desc.halfExtents;
			if (!(half.x > 0.0f && half.y > 0.0f) || !IsFinite(half))
				return false;
			proxy.Add(Vector2D(-half.x, -half.y).Rotate(angle));
			proxy.Add(Vector2D(half.x, -half.y).Rotate(angle));
			proxy.Add(Vector2D(half.x, half.y).Rotate(angle));
			proxy.Add(Vector2D(-half.x, half.y).Rotate(angle));
		case .Capsule:
			if (!(desc.radius > 0.0f && desc.radius <= float.MaxValue && desc.halfLength >= 0.0f && desc.halfLength <= float.MaxValue))
				return false;
			proxy.radius = desc.radius;
			proxy.Add(Vector2D(-desc.halfLength, 0.0f).Rotate(angle));
			proxy.Add(Vector2D(desc.halfLength, 0.0f).Rotate(angle));
		case .Polygon:
			if (desc.vertexCount < PolygonShape.MinVertices || desc.vertexCount > PolygonShape.MaxVertices
				|| !(desc.radius >= 0.0f && desc.radius <= float.MaxValue))
				return false;
			var vertices = desc.vertices;
			for (int i = 0; i < desc.vertexCount; i++)
			{
				if (!IsFinite(vertices[i]))
					return false;
			}
			PolygonShape polygon;
			if (!PolygonShape.TryCreate(.(&vertices[0], desc.vertexCount), out polygon))
				return false;
			proxy.radius = desc.radius;
			for (int i = 0; i < polygon.count; i++)
				proxy.Add(polygon.vertices[i].Rotate(angle));
		default:
			return false;
		}
		return true;
	}

	// A chain is queried link by link; every other shape is one convex part.
	// shortcut: a query core crossing a chain seam may get that link's along-chain
	// normal; use ghost vertices as the narrowphase does if that matters.
	private int PartCount(int shapeIndex)
	{
		var meta = ref shapes.metas[shapeIndex];
		return meta.type == .Chain ? shapes.chains[meta.poolIndex].SegmentCount : 1;
	}

	// World-space core of one part relative to origin. front is the blocking side
	// of a one-sided segment or chain link, zero for every other shape.
	private void BuildShapeProxy(int shapeIndex, int part, Vector2D origin, ref ConvexProxy proxy, out Vector2D front)
	{
		int body = shapes.metas[shapeIndex].bodyIndex;
		BuildShapeProxyAt(shapeIndex, part, storage.positions[body] - origin, storage.rotations[body], ref proxy, out front);
	}

	// The same for an arbitrary body pose.
	private void BuildShapeProxyAt(int shapeIndex, int part, Vector2D position, float rotation, ref ConvexProxy proxy, out Vector2D front)
	{
		var meta = ref shapes.metas[shapeIndex];
		proxy.count = 0;
		proxy.radius = 0.0f;
		front = .Zero;

		switch (meta.type)
		{
		case .Circle:
			CircleShape circle = shapes.circles[meta.poolIndex];
			proxy.radius = circle.radius;
			proxy.Add(position + circle.offset.Rotate(rotation));
		case .Box:
			BoxShape boxShape = shapes.boxes[meta.poolIndex];
			Vector2D half = boxShape.halfExtents;
			Vector2D offset = boxShape.offset;
			proxy.Add(position + (offset + .(-half.x, -half.y)).Rotate(rotation));
			proxy.Add(position + (offset + .(half.x, -half.y)).Rotate(rotation));
			proxy.Add(position + (offset + .(half.x, half.y)).Rotate(rotation));
			proxy.Add(position + (offset + .(-half.x, half.y)).Rotate(rotation));
		case .Capsule:
			CapsuleShape capsule = shapes.capsules[meta.poolIndex];
			proxy.radius = capsule.radius;
			proxy.Add(position + capsule.p1.Rotate(rotation));
			proxy.Add(position + capsule.p2.Rotate(rotation));
		case .Polygon:
			var polygon = ref shapes.polygons[meta.poolIndex];
			proxy.radius = polygon.radius;
			for (int i = 0; i < polygon.count; i++)
				proxy.Add(position + polygon.vertices[i].Rotate(rotation));
		case .Segment:
			SegmentShape segment = shapes.segments[meta.poolIndex];
			proxy.Add(position + segment.p1.Rotate(rotation));
			proxy.Add(position + segment.p2.Rotate(rotation));
			if (segment.isOneSided)
				front = (proxy.points[1] - proxy.points[0]).Perp.Normalized;
		case .Chain:
			ChainShape chain = shapes.chains[meta.poolIndex];
			proxy.Add(position + chain.GetSegmentStart(part).Rotate(rotation));
			proxy.Add(position + chain.GetSegmentEnd(part).Rotate(rotation));
			if (!chain.isTwoSided)
				front = (proxy.points[1] - proxy.points[0]).Perp.Normalized;
		default:
			proxy.Add(position);
		}
	}

	// Conservative advancement: step by the separation over the closing speed,
	// which for convex shapes can never pass the first contact.
	private static bool Sweep(ConvexProxy* query, Vector2D unit, float distance, ConvexProxy* target, Vector2D front,
		out float time, out ProxyDistance contact)
	{
		time = 0.0f;
		for (int iteration = 0; iteration < MaxCastIterations; iteration++)
		{
			contact = ConvexDistance.Compute(query, unit * time, target);
			if (contact.distance <= TouchTolerance)
				return time == 0.0f || front == .Zero || Vector2D.Dot(unit, front) < 0.0f;

			float closing = -Vector2D.Dot(unit, contact.normal);
			if (distance == 0.0f || closing <= 0.0f)
				return false;

			// Aim inside the tolerance so the final normal is still well defined.
			float next = time + (contact.distance - TouchTolerance * 0.5f) / closing;
			if (next > distance + TouchTolerance || time >= distance)
				return false;
			time = Math.Min(next, distance);
		}
		contact = default;
		return false;
	}

	// query points are relative to centre; so is all the math, for far-away worlds.
	private int QueryProxy(ConvexProxy* query, Vector2D centre, Vector2D unit, float distance,
		Span<RayHit> hits, uint32 mask, uint32 exclude, bool sensors)
	{
		using (syncMonitor.Enter())
		{
			queryCount++;
			SyncQueryTree();

			Vector2D min = query.points[0];
			Vector2D max = query.points[0];
			for (int i = 1; i < query.count; i++)
			{
				min = Vector2D.Min(min, query.points[i]);
				max = Vector2D.Max(max, query.points[i]);
			}
			float margin = query.radius + TouchTolerance;
			AABB start = .(centre + min - .(margin, margin), centre + max + .(margin, margin));
			// shortcut: one AABB around the whole sweep (capped like the ray segment);
			// walk the tree along the path if long diagonal casts get expensive.
			Vector2D travel = unit * Math.Min(distance, 1e15f);
			treeBroadphase.QueryAABB(start.Combined(.(start.min + travel, start.max + travel)), queryCandidates);

			ConvexProxy target = default;
			int total = 0;
			for (int slot in queryCandidates)
			{
				uint32 token = storage.tokens[slot];
				if (token == exclude && exclude != 0)
					continue;

				for (int shape = shapes.GetFirstShapeIndex(slot); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
				{
					var meta = ref shapes.metas[shape];
					if ((meta.filter.Normalized.categoryBits & mask) == 0 || (meta.isSensor && !sensors))
						continue;

					// Per collider: earliest link, then the deepest at that time.
					bool found = false;
					float bestTime = 0.0f;
					ProxyDistance best = default;
					for (int part = 0; part < PartCount(shape); part++)
					{
						Vector2D front;
						BuildShapeProxy(shape, part, centre, ref target, out front);
						float time;
						ProxyDistance contact;
						if (!Sweep(query, unit, distance, &target, front, out time, out contact))
							continue;
						if (!found || time < bestTime || (time == bestTime && contact.distance < best.distance))
						{
							found = true;
							bestTime = time;
							best = contact;
						}
					}
					if (!found)
						continue;

					RayHit hit = .();
					hit.bodyToken = token;
					hit.colliderIndex = meta.colliderIndex;
					hit.distance = bestTime;
					hit.point = centre + best.pointB;
					hit.normal = best.normal;
					hit.isSensor = meta.isSensor;
					InsertHit(hits, total, hit);
					total++;
				}
			}
			return total;
		}
	}
}
