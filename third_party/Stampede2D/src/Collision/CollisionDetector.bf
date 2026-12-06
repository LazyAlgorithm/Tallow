using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D.Collision;

// Narrowphase for every solid collider primitive. Every pair is dispatched in a
// canonical order (typeA <= typeB, then body index) and the result is mirrored
// back to the caller's order afterwards, so Detect(A, B) and Detect(B, A) run
// exactly the same arithmetic and differ only by swapped body handles and a
// negated normal. The manifold normal always points from bodyB toward bodyA.
//
// Chain bodies are decomposed into AABB-filtered segment sub-manifolds, each
// stamped with a deterministic (shapeIndex, segmentIndex) subKey and using the
// adjacent chain vertices as ghost neighbours so contact normals never snag on
// an internal seam.
public static class CollisionDetector
{
	private const float Epsilon = 0.00001f;
	private const float ParallelTolerance = 0.0001f;

	// Capsules need a wider parallelism margin than exact geometry. Two capsule
	// sides that are within a couple of degrees are a line contact in practice,
	// and emitting both endpoints stops them rocking forever between the 2-point
	// parallel branch and the 1-point closest-feature branch (which otherwise
	// keeps settled capsule piles permanently above the sleep tolerance).
	private const float CapsuleSideTolerance = 0.05f;
	private const float CapsuleFaceTolerance = 0.05f;
	private const float NormalTieTolerance = 0.00001f;
	private const float GhostTolerance = 0.0001f;

	// Feature slots used to build stable contact feature ids.
	private const uint32 FeaturePoint = 0;

	// Canonical pair after the type/body-index ordering swap. The dispatch
	// routines always work on (indexA, typeA) <= (indexB, typeB) and the saved
	// caller order is restored on the finished manifold.
	// One collider of one body.
	private struct Part
	{
		public int body;
		public int shape;
	}

	private struct CanonicalPair
	{
		public BodyId canonicalA;
		public BodyId canonicalB;
		public Part a;
		public Part b;
		public ColliderType typeA;
		public ColliderType typeB;
		public bool swapped;
		public uint64 pairKey;
	}

	// Convex polygon in world space, used by the polygon SAT and by the segment
	// routines (a box is converted to the same representation).
	private struct WorldPolygon
	{
		public int count;
		public float radius;
		public Vector2D center;
		public Vector2D[PolygonShape.MaxVertices] vertices;
		public Vector2D[PolygonShape.MaxVertices] normals;

		public static WorldPolygon FromPolygon(PolygonShape shape, Vector2D bodyPosition, float rotation)
		{
			WorldPolygon result = .();
			if (!shape.IsValid())
				return result;

			result.count = shape.count;
			result.radius = shape.radius;
			Vector2D sum = .Zero;
			for (int i = 0; i < shape.count; i++)
			{
				Vector2D world = bodyPosition + shape.vertices[i].Rotate(rotation);
				result.vertices[i] = world;
				result.normals[i] = shape.normals[i].Rotate(rotation);
				sum += world;
			}
			result.center = sum / (float)shape.count;
			return result;
		}

		public static WorldPolygon FromOrientedBox(Vector2D center, float rotation, Vector2D halfExtents)
		{
			WorldPolygon result = .();
			result.count = 4;

			float cos = PhysicsMath.Cos(rotation);
			float sin = PhysicsMath.Sin(rotation);
			Vector2D axisX = .(cos, sin);
			Vector2D axisY = .(-sin, cos);
			Vector2D extentX = axisX * halfExtents.x;
			Vector2D extentY = axisY * halfExtents.y;

			result.vertices[0] = center - extentX - extentY;
			result.vertices[1] = center + extentX - extentY;
			result.vertices[2] = center + extentX + extentY;
			result.vertices[3] = center - extentX + extentY;
			result.center = center;

			for (int i = 0; i < 4; i++)
			{
				Vector2D edge = result.vertices[(i + 1) % 4] - result.vertices[i];
				result.normals[i] = .(edge.y, -edge.x).Normalized;
			}
			return result;
		}

		public float ProjectRadius(Vector2D axis)
		{
			float result = -float.MaxValue;
			for (int i = 0; i < count; i++)
			{
				float projection = Vector2D.Dot(vertices[i] - center, axis);
				if (projection > result)
					result = projection;
			}
			return result;
		}
	}

	private struct AxisTest
	{
		public bool overlaps;
		public float penetration;
		public Vector2D normal;
	}

	// Orthonormal box frame used by the box-box and box-capsule routines.
	private struct OBB
	{
		public Vector2D center;
		public Vector2D axisX;
		public Vector2D axisY;
		public Vector2D halfExtents;

		public static OBB Create(Vector2D center, float rotation, Vector2D halfExtents)
		{
			float cos = PhysicsMath.Cos(rotation);
			float sin = PhysicsMath.Sin(rotation);

			OBB result;
			result.center = center;
			result.axisX = .(cos, sin);
			result.axisY = .(-sin, cos);
			result.halfExtents = halfExtents;
			return result;
		}

		public float ProjectRadius(Vector2D direction)
		{
			return Math.Abs(Vector2D.Dot(direction, axisX)) * halfExtents.x
				+ Math.Abs(Vector2D.Dot(direction, axisY)) * halfExtents.y;
		}

		public Vector2D ToLocal(Vector2D world)
		{
			Vector2D delta = world - center;
			return .(Vector2D.Dot(delta, axisX), Vector2D.Dot(delta, axisY));
		}

		public Vector2D ToWorld(Vector2D local)
		{
			return center + axisX * local.x + axisY * local.y;
		}
	}

	// The deepest manifold over every collider pair of the two bodies.
	public static bool Detect(BodyStorage storage, BodyId bodyA, BodyId bodyB, out ContactManifold manifold)
	{
		manifold = .();
		bool found = false;
		DetectColliders(storage, bodyA, bodyB, null, ref manifold, ref found);
		return found;
	}

	private static int DetectColliders(BodyStorage storage, BodyId bodyA, BodyId bodyB, List<ContactManifold> manifolds,
		ref ContactManifold best, ref bool found)
	{
		int indexA;
		int indexB;
		if (!storage.TryGetIndex(bodyA, out indexA))
			return 0;
		if (!storage.TryGetIndex(bodyB, out indexB))
			return 0;

		ShapeStorage shapes = storage.shapes;
		int count = 0;
		for (int shapeA = shapes.GetFirstShapeIndex(indexA); shapeA >= 0; shapeA = shapes.GetNextShapeIndex(shapeA))
		{
			for (int shapeB = shapes.GetFirstShapeIndex(indexB); shapeB >= 0; shapeB = shapes.GetNextShapeIndex(shapeB))
			{
				if (!shapes.metas[shapeA].filter.Normalized.ShouldCollide(shapes.metas[shapeB].filter.Normalized))
					continue;

				Part partA = .();
				partA.body = indexA;
				partA.shape = shapeA;
				Part partB = .();
				partB.body = indexB;
				partB.shape = shapeB;
				CanonicalPair pair = Canonicalize(storage, bodyA, bodyB, partA, partB);

				// Canonical ordering makes Chain (the largest type) body B, so a
				// chain pair always decomposes on the B side.
				if (pair.typeB == .Chain)
				{
					count += DetectChain(storage, pair, manifolds, ref best, ref found);
					continue;
				}

				ContactManifold manifold = .();
				if (pair.typeA == .Chain || !DispatchSingle(storage, pair, out manifold))
					continue;

				FinalizeManifold(storage, pair, ref manifold, -1);
				Emit(manifold, manifolds, ref best, ref found);
				count++;
			}
		}
		return count;
	}

	// `best` keeps the deepest manifold (ties keep the first).
	private static void Emit(ContactManifold manifold, List<ContactManifold> manifolds, ref ContactManifold best, ref bool found)
	{
		if (manifolds != null)
			manifolds.Add(manifold);
		if (!found || manifold.MaxPenetration > best.MaxPenetration)
		{
			best = manifold;
			found = true;
		}
	}

	// Appends one manifold per colliding sub-shape: chains can emit several (one
	// per AABB-overlapping segment), every other pair emits at most one. The
	// caller owns the list and may reuse it across calls; this routine only
	// appends and never allocates it.
	public static int DetectAll(BodyStorage storage, BodyId bodyA, BodyId bodyB, List<ContactManifold> manifolds)
	{
		ContactManifold best = .();
		bool found = false;
		return DetectColliders(storage, bodyA, bodyB, manifolds, ref best, ref found);
	}

	// Refresh one convex part pair at its shared impact pose.
	private static bool DetectImpact(BodyStorage storage, int shapeA, int partA, int shapeB, int partB,
		out ContactManifold manifold)
	{
		Part a = .();
		a.body = storage.shapes.metas[shapeA].bodyIndex;
		a.shape = shapeA;
		Part b = .();
		b.body = storage.shapes.metas[shapeB].bodyIndex;
		b.shape = shapeB;
		CanonicalPair pair = Canonicalize(storage, storage.GetId(a.body), storage.GetId(b.body), a, b);
		manifold = .();
		int segmentIndex = -1;
		if (pair.typeB == .Chain)
		{
			ChainShape chain = .();
			if (pair.typeA == .Chain || !storage.shapes.TryGetChainAt(pair.b.shape, out chain))
				return false;
			segmentIndex = pair.swapped ? partA : partB;
			SegmentShape segment = BuildChainSegment(chain, segmentIndex, storage.positions[pair.b.body], storage.rotations[pair.b.body]);
			if (!DispatchSegmentPair(storage, pair.a, pair.typeA, segment, out manifold))
				return false;
		}
		else if (!DispatchSingle(storage, pair, out manifold))
			return false;

		FinalizeManifold(storage, pair, ref manifold, segmentIndex);
		return true;
	}

	// World-support query used by the world-bounds resolver. Fills `points` with
	// one collider's world-space extreme points along `direction` (a unit vector): the
	// single deepest corner of a tilted body, or the two corners of a face lying
	// flat against a surface. Returns the number written (0, 1 or 2), so the screen
	// edges can resolve at the real shape surface instead of an AABB midpoint.
	public static int CollectSupportPoints(BodyStorage storage, int index, int shapeIndex, Vector2D direction, Span<Vector2D> points)
	{
		if (points.Length < 2)
			return 0;

		const float tolerance = 0.02f;

		Vector2D position = storage.positions[index];
		float rotation = storage.rotations[index];

		switch (storage.shapes.GetShapeType(shapeIndex))
		{
		case .Circle:
			CircleShape circle;
			if (!storage.shapes.TryGetCircleAt(shapeIndex, out circle))
				return 0;
			points[0] = circle.GetCenter(position, rotation) + direction * circle.radius;
			return 1;

		case .Box:
			BoxShape boxShape;
			if (!storage.shapes.TryGetBoxAt(shapeIndex, out boxShape))
				return 0;
			WorldPolygon boxPolygon = WorldPolygon.FromOrientedBox(boxShape.GetCenter(position, rotation), rotation, boxShape.halfExtents);
			return CollectExtremeVertices(boxPolygon, direction, points, tolerance);

		case .Polygon:
			PolygonShape polygonShape;
			if (!storage.shapes.TryGetPolygonAt(shapeIndex, out polygonShape))
				return 0;
			WorldPolygon worldPolygon = WorldPolygon.FromPolygon(polygonShape, position, rotation);
			return CollectExtremeVertices(worldPolygon, direction, points, tolerance);

		case .Capsule:
			CapsuleShape capsule;
			if (!storage.shapes.TryGetCapsuleAt(shapeIndex, out capsule))
				return 0;
			Vector2D p1 = position + capsule.p1.Rotate(rotation);
			Vector2D p2 = position + capsule.p2.Rotate(rotation);
			Vector2D surface1 = p1 + direction * capsule.radius;
			Vector2D surface2 = p2 + direction * capsule.radius;
			float projection1 = Vector2D.Dot(p1, direction);
			float projection2 = Vector2D.Dot(p2, direction);
			float maxProjection = Math.Max(projection1, projection2);
			if (Math.Abs(maxProjection - projection1) <= tolerance && Math.Abs(maxProjection - projection2) <= tolerance)
			{
				points[0] = surface1;
				points[1] = surface2;
				return 2;
			}
			points[0] = projection1 >= projection2 ? surface1 : surface2;
			return 1;

		default:
			return 0;
		}
	}

	private static int CollectExtremeVertices(WorldPolygon polygon, Vector2D direction, Span<Vector2D> points, float tolerance)
	{
		if (polygon.count <= 0)
			return 0;

		float maxProjection = -float.MaxValue;
		for (int i = 0; i < polygon.count; i++)
			maxProjection = Math.Max(maxProjection, Vector2D.Dot(polygon.vertices[i], direction));

		int count = 0;
		for (int i = 0; i < polygon.count && count < 2; i++)
		{
			if (Vector2D.Dot(polygon.vertices[i], direction) >= maxProjection - tolerance)
				points[count++] = polygon.vertices[i];
		}
		return count;
	}

	// Orders the pair by type first, then by body index so equal types are not
	// sensitive to the caller's argument order. The caller order is kept so the
	// finished manifold can be mirrored back.
	private static CanonicalPair Canonicalize(BodyStorage storage, BodyId bodyA, BodyId bodyB, Part partA, Part partB)
	{
		CanonicalPair pair = .();
		pair.a = partA;
		pair.b = partB;
		pair.typeA = storage.shapes.GetShapeType(partA.shape);
		pair.typeB = storage.shapes.GetShapeType(partB.shape);
		pair.canonicalA = bodyA;
		pair.canonicalB = bodyB;
		pair.pairKey = ContactManifold.ComputePairKey(bodyA, bodyB);

		if (pair.typeA > pair.typeB || (pair.typeA == pair.typeB && partA.body > partB.body))
		{
			pair.a = partB;
			pair.b = partA;

			ColliderType previousType = pair.typeA;
			pair.typeA = pair.typeB;
			pair.typeB = previousType;

			pair.canonicalA = bodyB;
			pair.canonicalB = bodyA;
			pair.swapped = true;
		}

		return pair;
	}

	private static bool DispatchSingle(BodyStorage storage, CanonicalPair pair, out ContactManifold manifold)
	{
		manifold = .();

		switch (pair.typeA)
		{
		case .Circle:
			switch (pair.typeB)
			{
			case .Circle:
				return CircleVsCircle(storage, pair.a, pair.b, out manifold);
			case .Box:
				return CircleVsBox(storage, pair.a, pair.b, out manifold);
			case .Capsule:
				return CircleVsCapsule(storage, pair.a, pair.b, out manifold);
			case .Polygon:
				return CircleVsPolygon(storage, pair.a, pair.b, out manifold);
			case .Segment:
				return CircleVsSegment(storage, pair.a, GetWorldSegment(storage, pair.b), out manifold);
			default:
				return false;
			}
		case .Box:
			switch (pair.typeB)
			{
			case .Box:
				return BoxVsBox(storage, pair.a, pair.b, out manifold);
			case .Capsule:
				return BoxVsCapsule(storage, pair.a, pair.b, out manifold);
			case .Polygon:
				return BoxVsPolygon(storage, pair.a, pair.b, out manifold);
			case .Segment:
				return BoxVsSegment(storage, pair.a, GetWorldSegment(storage, pair.b), out manifold);
			default:
				return false;
			}
		case .Capsule:
			switch (pair.typeB)
			{
			case .Capsule:
				return CapsuleVsCapsule(storage, pair.a, pair.b, out manifold);
			case .Polygon:
				return CapsuleVsPolygon(storage, pair.a, pair.b, out manifold);
			case .Segment:
				return CapsuleVsSegment(storage, pair.a, GetWorldSegment(storage, pair.b), out manifold);
			default:
				return false;
			}
		case .Polygon:
			switch (pair.typeB)
			{
			case .Polygon:
				return PolygonVsPolygon(storage, pair.a, pair.b, out manifold);
			case .Segment:
				return PolygonVsSegment(storage, pair.a, GetWorldSegment(storage, pair.b), out manifold);
			default:
				return false;
			}
		default:
			// Segment vs Segment is massless static terrain and emits no contacts.
			return false;
		}
	}

	// Walks the chain's segments in ascending index order and dispatches each
	// AABB-overlapping one against the other body. When `manifolds` is non-null
	// every hit is appended; `best` always receives the deepest sub-manifold
	// (ties keep the lowest segment index) for the single-manifold query.
	private static int DetectChain(BodyStorage storage, CanonicalPair pair, List<ContactManifold> manifolds,
		ref ContactManifold best, ref bool found)
	{
		int chainIndex = pair.b.body;
		int chainShapeIndex = pair.b.shape;

		ChainShape chain;
		if (!storage.shapes.TryGetChainAt(chainShapeIndex, out chain))
			return 0;

		Vector2D bodyPosition = storage.positions[chainIndex];
		float bodyRotation = storage.rotations[chainIndex];
		AABB otherAABB = storage.ComputeAABB(pair.a.body).Expanded(PhysicsSettings.LinearSlop);

		int count = 0;
		int segmentCount = chain.SegmentCount;

		// The other body's bounds in chain space, so far segments cost no rotations.
		Vector2D localMin = (otherAABB.min - bodyPosition).InvRotate(bodyRotation);
		Vector2D localMax = localMin;
		Vector2D[3] corners = .(.(otherAABB.max.x, otherAABB.min.y), otherAABB.max, .(otherAABB.min.x, otherAABB.max.y));
		for (let corner in corners)
		{
			Vector2D local = (corner - bodyPosition).InvRotate(bodyRotation);
			localMin = Vector2D.Min(localMin, local);
			localMax = Vector2D.Max(localMax, local);
		}
		AABB localBounds = AABB(localMin, localMax).Expanded(PhysicsSettings.LinearSlop); // rounding margin

		// shortcut: still visits every segment, add a per-chain tree if chains reach many thousands.
		for (int segmentIndex = 0; segmentIndex < segmentCount; segmentIndex++)
		{
			Vector2D start = chain.GetSegmentStart(segmentIndex);
			Vector2D end = chain.GetSegmentEnd(segmentIndex);
			if (!AABB(Vector2D.Min(start, end), Vector2D.Max(start, end)).Overlaps(localBounds))
				continue;

			SegmentShape segment = BuildChainSegment(chain, segmentIndex, bodyPosition, bodyRotation);

			AABB segmentAABB = .(Vector2D.Min(segment.p1, segment.p2), Vector2D.Max(segment.p1, segment.p2));
			if (!segmentAABB.Overlaps(otherAABB))
				continue;

			ContactManifold manifold;
			if (!DispatchSegmentPair(storage, pair.a, pair.typeA, segment, out manifold))
				continue;

			FinalizeManifold(storage, pair, ref manifold, segmentIndex);
			Emit(manifold, manifolds, ref best, ref found);
			count++;
		}

		return count;
	}

	private static bool DispatchSegmentPair(BodyStorage storage, Part other, ColliderType otherType, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();
		switch (otherType)
		{
		case .Circle:
			return CircleVsSegment(storage, other, segment, out manifold);
		case .Box:
			return BoxVsSegment(storage, other, segment, out manifold);
		case .Capsule:
			return CapsuleVsSegment(storage, other, segment, out manifold);
		case .Polygon:
			return PolygonVsSegment(storage, other, segment, out manifold);
		default:
			return false;
		}
	}

	private static void FinalizeManifold(BodyStorage storage, CanonicalPair pair, ref ContactManifold manifold, int segmentIndex)
	{
		manifold.bodyA = pair.canonicalA;
		manifold.bodyB = pair.canonicalB;
		manifold.shapeA = (int32)pair.a.shape;
		manifold.shapeB = (int32)pair.b.shape;
		manifold.typeA = pair.typeA;
		manifold.typeB = pair.typeB;
		manifold.pairKey = pair.pairKey;
		manifold.subKey = ComputeColliderSubKey(storage.shapes, pair, segmentIndex);
		// The solver and wake-on-touch skip sensor pairs; only events see them.
		manifold.isSensor = storage.shapes.metas[pair.a.shape].isSensor || storage.shapes.metas[pair.b.shape].isSensor;
		manifold.color = (uint32)(PhysicsMath.MixBits(pair.pairKey) >> 32);

		if (pair.swapped)
			manifold.SwapBodies();
	}

	// First-collider pairs keep the single-collider keys (0, or chain shape +
	// segment). Other pairs set the top bit and pack both shapes and the segment.
	private static uint64 ComputeColliderSubKey(ShapeStorage shapes, CanonicalPair pair, int segmentIndex)
	{
		if (pair.a.shape == shapes.GetFirstShapeIndex(pair.a.body) && pair.b.shape == shapes.GetFirstShapeIndex(pair.b.body))
			return segmentIndex < 0 ? 0 : ContactManifold.ComputeSubKey(pair.b.shape, segmentIndex);

		uint64 low = (uint64)Math.Min(pair.a.shape, pair.b.shape);
		uint64 high = (uint64)Math.Max(pair.a.shape, pair.b.shape);
		return (1UL << 63) | (low << 42) | (high << 21) | (uint64)(segmentIndex + 1);
	}

	// Keys a manifold built outside the detector (normal from shapeB toward shapeA).
	public static void StampPair(BodyStorage storage, BodyId bodyA, BodyId bodyB, int shapeA, int shapeB, ref ContactManifold manifold)
	{
		Part partA = .();
		partA.body = storage.shapes.metas[shapeA].bodyIndex;
		partA.shape = shapeA;
		Part partB = .();
		partB.body = storage.shapes.metas[shapeB].bodyIndex;
		partB.shape = shapeB;
		CanonicalPair pair = Canonicalize(storage, bodyA, bodyB, partA, partB);
		manifold.bodyA = bodyA;
		manifold.bodyB = bodyB;
		// FinalizeManifold swaps a swapped pair back to the caller's order.
		if (pair.swapped)
			manifold.SwapBodies();
		FinalizeManifold(storage, pair, ref manifold, -1);
	}

	// Builds a world-space segment for one chain edge with its adjacent chain
	// vertices as ghost neighbours (wrapping for loop chains, absent at the open
	// ends).
	private static SegmentShape BuildChainSegment(ChainShape chain, int segmentIndex, Vector2D bodyPosition, float bodyRotation)
	{
		int vertexCount = chain.count;
		int startIndex = segmentIndex;
		int endIndex = (segmentIndex + 1) % vertexCount;

		SegmentShape segment = .();
		segment.p1 = bodyPosition + chain.GetVertex(startIndex).Rotate(bodyRotation);
		segment.p2 = bodyPosition + chain.GetVertex(endIndex).Rotate(bodyRotation);
		segment.isOneSided = !chain.isTwoSided;
		segment.restitution = chain.restitution;
		segment.friction = chain.friction;

		bool hasPrev = chain.loop || segmentIndex > 0;
		bool hasNext = chain.loop || segmentIndex + 1 < chain.SegmentCount;
		segment.hasGhostVertices = hasPrev || hasNext;

		if (hasPrev)
		{
			int previousIndex = segmentIndex > 0 ? segmentIndex - 1 : vertexCount - 1;
			segment.ghostPrev = bodyPosition + chain.GetVertex(previousIndex).Rotate(bodyRotation);
		}
		else
		{
			segment.ghostPrev = segment.p1;
		}

		if (hasNext)
		{
			int nextIndex = (segmentIndex + 2) % vertexCount;
			segment.ghostNext = bodyPosition + chain.GetVertex(nextIndex).Rotate(bodyRotation);
		}
		else
		{
			segment.ghostNext = segment.p2;
		}

		return segment;
	}

	private static SegmentShape GetWorldSegment(BodyStorage storage, Part part)
	{
		SegmentShape local;
		if (!storage.shapes.TryGetSegmentAt(part.shape, out local))
			return .();

		Vector2D position = storage.positions[part.body];
		float rotation = storage.rotations[part.body];

		SegmentShape world = local;
		world.p1 = position + local.p1.Rotate(rotation);
		world.p2 = position + local.p2.Rotate(rotation);
		if (local.hasGhostVertices)
		{
			world.ghostPrev = position + local.ghostPrev.Rotate(rotation);
			world.ghostNext = position + local.ghostNext.Rotate(rotation);
		}
		return world;
	}

	private static bool CircleVsCircle(BodyStorage storage, Part indexA, Part indexB, out ContactManifold manifold)
	{
		manifold = .();

		CircleShape circleA;
		if (!storage.shapes.TryGetCircleAt(indexA.shape, out circleA))
			return false;

		CircleShape circleB;
		if (!storage.shapes.TryGetCircleAt(indexB.shape, out circleB))
			return false;

		Vector2D centerA = circleA.GetCenter(storage.positions[indexA.body], storage.rotations[indexA.body]);
		Vector2D centerB = circleB.GetCenter(storage.positions[indexB.body], storage.rotations[indexB.body]);
		Vector2D delta = centerA - centerB;

		float radiusSum = circleA.radius + circleB.radius;
		float distSq = delta.LengthSquared;
		if (distSq >= radiusSum * radiusSum)
			return false;

		float dist = Math.Sqrt(distSq);
		Vector2D normal;
		float penetration;

		if (dist > Epsilon)
		{
			normal = delta / dist;
			penetration = radiusSum - dist;
		}
		else
		{
			// Identical centers: pick a stable fallback direction.
			normal = .(0.0f, 1.0f);
			penetration = radiusSum;
		}

		// Midpoint of the two overlapping surfaces.
		Vector2D contact = centerB + normal * (circleB.radius - penetration * 0.5f);

		manifold.normal = normal;
		manifold.AddPoint(contact, penetration, FeaturePoint);
		return true;
	}

	private static bool CircleVsBox(BodyStorage storage, Part circleIndex, Part boxIndex, out ContactManifold manifold)
	{
		manifold = .();

		CircleShape circle;
		if (!storage.shapes.TryGetCircleAt(circleIndex.shape, out circle))
			return false;

		BoxShape boxShape;
		if (!storage.shapes.TryGetBoxAt(boxIndex.shape, out boxShape))
			return false;

		float boxRotation = storage.rotations[boxIndex.body];

		float cos = PhysicsMath.Cos(boxRotation);
		float sin = PhysicsMath.Sin(boxRotation);

		Vector2D circleCenter = circle.GetCenter(storage.positions[circleIndex.body], storage.rotations[circleIndex.body]);
		Vector2D boxCenter = boxShape.GetCenter(storage.positions[boxIndex.body], boxRotation);

		Vector2D worldDelta = circleCenter - boxCenter;
		Vector2D localDelta = .(
			worldDelta.x * cos + worldDelta.y * sin,
			-worldDelta.x * sin + worldDelta.y * cos
		);

		Vector2D localClosest = .(
			Math.Clamp(localDelta.x, -boxShape.halfExtents.x, boxShape.halfExtents.x),
			Math.Clamp(localDelta.y, -boxShape.halfExtents.y, boxShape.halfExtents.y)
		);

		Vector2D localDiff = localDelta - localClosest;
		float distSq = localDiff.LengthSquared;
		if (distSq >= circle.radius * circle.radius)
			return false;

		float dist = Math.Sqrt(distSq);
		Vector2D localNormal;
		float penetration;

		if (dist > Epsilon)
		{
			localNormal = localDiff / dist;
			penetration = circle.radius - dist;
		}
		else
		{
			// Circle center is inside the shape: push out through the nearest face.
			float overlapX = boxShape.halfExtents.x - Math.Abs(localDelta.x);
			float overlapY = boxShape.halfExtents.y - Math.Abs(localDelta.y);

			if (overlapX < overlapY)
			{
				localNormal = .(localDelta.x >= 0.0f ? 1.0f : -1.0f, 0.0f);
				penetration = overlapX + circle.radius;
			}
			else
			{
				localNormal = .(0.0f, localDelta.y >= 0.0f ? 1.0f : -1.0f);
				penetration = overlapY + circle.radius;
			}
		}

		Vector2D worldNormal = .(
			localNormal.x * cos - localNormal.y * sin,
			localNormal.x * sin + localNormal.y * cos
		);

		Vector2D contact = circleCenter - worldNormal * circle.radius;

		manifold.normal = worldNormal; // shape -> circle, which is bodyB -> bodyA
		manifold.AddPoint(contact, penetration, FeaturePoint);
		return true;
	}

	private static bool CircleVsCapsule(BodyStorage storage, Part circleIndex, Part capsuleIndex, out ContactManifold manifold)
	{
		manifold = .();

		CircleShape circle;
		if (!storage.shapes.TryGetCircleAt(circleIndex.shape, out circle))
			return false;

		CapsuleShape capsule;
		if (!storage.shapes.TryGetCapsuleAt(capsuleIndex.shape, out capsule))
			return false;

		Vector2D circleCenter = circle.GetCenter(storage.positions[circleIndex.body], storage.rotations[circleIndex.body]);
		Vector2D p1, p2;
		GetCapsuleEndpoints(storage, capsuleIndex.body, capsule, out p1, out p2);

		Vector2D closest = ClosestPointOnSegment(circleCenter, p1, p2);
		Vector2D delta = circleCenter - closest;

		float radiusSum = circle.radius + capsule.radius;
		float distSq = delta.LengthSquared;
		if (distSq >= radiusSum * radiusSum)
			return false;

		float dist = Math.Sqrt(distSq);
		Vector2D normal;
		float penetration;

		if (dist > Epsilon)
		{
			normal = delta / dist;
			penetration = radiusSum - dist;
		}
		else
		{
			Vector2D capsuleCenter = (p1 + p2) * 0.5f;
			Vector2D fallback = circleCenter - capsuleCenter;
			if (fallback.LengthSquared > Epsilon * Epsilon)
				normal = fallback.Normalized;
			else
			{
				Vector2D direction = p2 - p1;
				if (direction.LengthSquared > Epsilon * Epsilon)
					normal = direction.Normalized.Perp;
				else
					normal = .(0.0f, 1.0f);
			}
			penetration = radiusSum - dist;
		}

		// Midpoint of the two overlapping surfaces.
		Vector2D contact = closest + normal * (capsule.radius - penetration * 0.5f);

		manifold.normal = normal;
		manifold.AddPoint(contact, penetration, FeaturePoint);
		return true;
	}

	private static bool BoxVsBox(BodyStorage storage, Part indexA, Part indexB, out ContactManifold manifold)
	{
		manifold = .();

		BoxShape shapeA;
		if (!storage.shapes.TryGetBoxAt(indexA.shape, out shapeA))
			return false;

		BoxShape shapeB;
		if (!storage.shapes.TryGetBoxAt(indexB.shape, out shapeB))
			return false;

		float rotationA = storage.rotations[indexA.body];
		float rotationB = storage.rotations[indexB.body];

		OBB obbA = OBB.Create(shapeA.GetCenter(storage.positions[indexA.body], rotationA), rotationA, shapeA.halfExtents);
		OBB obbB = OBB.Create(shapeB.GetCenter(storage.positions[indexB.body], rotationB), rotationB, shapeB.halfExtents);

		Vector2D centerDelta = obbA.center - obbB.center; // shapeB -> shapeA

		float bestPenetration = float.MaxValue;
		Vector2D bestNormal = .Zero;
		int bestSource = 0;

		AxisTest test = TestBoxAxis(obbA, obbB, obbA.axisX, centerDelta);
		if (!test.overlaps)
			return false;
		bestPenetration = test.penetration;
		bestNormal = test.normal;
		bestSource = 0;

		test = TestBoxAxis(obbA, obbB, obbA.axisY, centerDelta);
		if (!test.overlaps)
			return false;
		if (test.penetration < bestPenetration)
		{
			bestPenetration = test.penetration;
			bestNormal = test.normal;
			bestSource = 1;
		}

		test = TestBoxAxis(obbA, obbB, obbB.axisX, centerDelta);
		if (!test.overlaps)
			return false;
		if (test.penetration < bestPenetration)
		{
			bestPenetration = test.penetration;
			bestNormal = test.normal;
			bestSource = 2;
		}

		test = TestBoxAxis(obbA, obbB, obbB.axisY, centerDelta);
		if (!test.overlaps)
			return false;
		if (test.penetration < bestPenetration)
		{
			bestPenetration = test.penetration;
			bestNormal = test.normal;
			bestSource = 3;
		}

		// Coincident centers cannot orient the separating axis. Keep existing
		// separation along that axis instead of arbitrarily opposing the motion.
		if (centerDelta.x == 0 && centerDelta.y == 0)
		{
			let relativeVelocity = storage.velocities[indexA.body] - storage.velocities[indexB.body];
			if (Vector2D.Dot(relativeVelocity, bestNormal) < 0)
				bestNormal = -bestNormal;
		}

		// Reference face belongs to the shape that won the minimum-penetration
		// axis. Its outward normal points from the reference shape toward the
		// incident shape.
		OBB reference;
		OBB incident;
		Vector2D referenceOutward;
		if (bestSource < 2)
		{
			reference = obbA;
			incident = obbB;
			referenceOutward = -bestNormal; // shapeA face toward shapeB
		}
		else
		{
			reference = obbB;
			incident = obbA;
			referenceOutward = bestNormal; // shapeB face toward shapeA
		}

		Vector2D referenceFaceCenter = reference.center + referenceOutward * reference.ProjectRadius(referenceOutward);
		Vector2D referenceTangent = referenceOutward.Perp;
		float referenceHalfWidth = reference.ProjectRadius(referenceTangent);
		float referenceCoordinate = Vector2D.Dot(referenceFaceCenter, referenceTangent);

		// Incident face: the face of the incident shape whose outward normal is
		// most opposed to the reference face normal.
		Vector2D incidentDirection = -referenceOutward;
		float dotX = Vector2D.Dot(incident.axisX, incidentDirection);
		float dotY = Vector2D.Dot(incident.axisY, incidentDirection);

		Vector2D incidentOutward;
		Vector2D incidentTangent;
		float incidentHalfWidth;
		int incidentSource;
		if (Math.Abs(dotX) >= Math.Abs(dotY))
		{
			incidentOutward = dotX >= 0.0f ? incident.axisX : -incident.axisX;
			incidentTangent = incident.axisY;
			incidentHalfWidth = incident.halfExtents.y;
			incidentSource = dotX >= 0.0f ? 0 : 1;
		}
		else
		{
			incidentOutward = dotY >= 0.0f ? incident.axisY : -incident.axisY;
			incidentTangent = incident.axisX;
			incidentHalfWidth = incident.halfExtents.x;
			incidentSource = dotY >= 0.0f ? 2 : 3;
		}

		Vector2D incidentFaceCenter = incident.center + incidentOutward * incident.ProjectRadius(incidentOutward);
		Vector2D incidentStart = incidentFaceCenter - incidentTangent * incidentHalfWidth;
		Vector2D incidentEnd = incidentFaceCenter + incidentTangent * incidentHalfWidth;

		// Sutherland-Hodgman clipping of the incident edge against the two side
		// planes of the reference face keeps both endpoints for a face contact.
		Vector2D clippedStart, clippedEnd;
		int clippedCount = ClipSegmentToSlab(
			incidentStart, incidentEnd, referenceTangent,
			referenceCoordinate - referenceHalfWidth, referenceCoordinate + referenceHalfWidth,
			out clippedStart, out clippedEnd);

		for (int i = 0; i < clippedCount; i++)
		{
			Vector2D point = i == 0 ? clippedStart : clippedEnd;
			float separation = Vector2D.Dot(point - referenceFaceCenter, referenceOutward);
			if (separation > 0.0f)
				continue;

			uint32 featureId = MakeFeatureId(bestSource, incidentSource, i);
			manifold.AddPoint(point, -separation, featureId);
		}

		if (manifold.pointCount == 0)
			return false;

		OrderPointsAlongTangent(ref manifold, referenceTangent);

		manifold.normal = bestNormal;
		return true;
	}

	private static bool BoxVsCapsule(BodyStorage storage, Part boxIndex, Part capsuleIndex, out ContactManifold manifold)
	{
		manifold = .();

		BoxShape boxShape;
		if (!storage.shapes.TryGetBoxAt(boxIndex.shape, out boxShape))
			return false;

		CapsuleShape capsule;
		if (!storage.shapes.TryGetCapsuleAt(capsuleIndex.shape, out capsule))
			return false;

		float boxRotation = storage.rotations[boxIndex.body];
		OBB obb = OBB.Create(boxShape.GetCenter(storage.positions[boxIndex.body], boxRotation), boxRotation, boxShape.halfExtents);

		Vector2D p1, p2;
		GetCapsuleEndpoints(storage, capsuleIndex.body, capsule, out p1, out p2);

		Vector2D segmentDelta = p2 - p1;
		float segmentLength = segmentDelta.Length;
		Vector2D segmentAxis = segmentLength > Epsilon ? segmentDelta / segmentLength : .Zero;
		Vector2D capsuleCenter = (p1 + p2) * 0.5f;

		// SAT against the two face normals of the shape plus the capsule side
		// normal. The axis is oriented from the shape toward the capsule.
		float bestPenetration = float.MaxValue;
		Vector2D bestOutward = .Zero;
		int bestSource = -1;

		if (!TestCapsuleAxis(obb, capsuleCenter, segmentDelta, capsule.radius, obb.axisX, 0,
			ref bestPenetration, ref bestOutward, ref bestSource))
			return false;

		if (!TestCapsuleAxis(obb, capsuleCenter, segmentDelta, capsule.radius, obb.axisY, 1,
			ref bestPenetration, ref bestOutward, ref bestSource))
			return false;

		if (segmentLength > Epsilon)
		{
			if (!TestCapsuleAxis(obb, capsuleCenter, segmentDelta, capsule.radius, segmentAxis.Perp, 2,
				ref bestPenetration, ref bestOutward, ref bestSource))
				return false;
		}

		// Face contact with the capsule side lying parallel to the nearest face:
		// clip the capsule's side line to the face and emit both endpoints.
		if (bestSource < 2 && segmentLength > Epsilon)
		{
			Vector2D faceTangent = bestOutward.Perp;
			float alignment = Math.Abs(Vector2D.Dot(segmentAxis, faceTangent));
			if (alignment > 0.99875f) // cos(2.87 deg), the CapsuleFaceTolerance angle
			{
				Vector2D faceCenter = obb.center + bestOutward * obb.ProjectRadius(bestOutward);
				float faceHalfWidth = obb.ProjectRadius(faceTangent);
				float faceCoordinate = Vector2D.Dot(faceCenter, faceTangent);

				// Shift the core segment to the capsule's surface facing the shape.
				Vector2D sideStart = p1 - bestOutward * capsule.radius;
				Vector2D sideEnd = p2 - bestOutward * capsule.radius;

				Vector2D clippedStart, clippedEnd;
				int clippedCount = ClipSegmentToSlab(
					sideStart, sideEnd, faceTangent,
					faceCoordinate - faceHalfWidth, faceCoordinate + faceHalfWidth,
					out clippedStart, out clippedEnd);

				for (int i = 0; i < clippedCount; i++)
				{
					Vector2D point = i == 0 ? clippedStart : clippedEnd;
					float separation = Vector2D.Dot(point - faceCenter, bestOutward);
					if (separation > 0.0f)
						continue;

					uint32 featureId = MakeFeatureId(bestSource, 0, i);
					manifold.AddPoint(point, -separation, featureId);
				}

				if (manifold.pointCount > 0)
				{
					OrderPointsAlongTangent(ref manifold, faceTangent);
					manifold.normal = -bestOutward; // capsule -> shape (bodyB -> bodyA)
					return true;
				}
			}
		}

		// Rounded cap or corner contact: use the closest point pair, which is the
		// authoritative distance for the capsule's circular ends.
		Vector2D capsulePoint, boxPoint;
		float distanceSq = ClosestSegmentToOBB(obb, p1, p2, out capsulePoint, out boxPoint);
		float distance = Math.Sqrt(distanceSq);
		if (distance > capsule.radius)
			return false;

		Vector2D direction; // shape -> capsule
		float penetration;
		if (distance > Epsilon)
		{
			direction = (capsulePoint - boxPoint) / distance;
			penetration = capsule.radius - distance;
		}
		else
		{
			direction = bestOutward;
			if (direction.LengthSquared <= Epsilon * Epsilon)
				direction = .(0.0f, 1.0f);
			penetration = bestPenetration;
		}

		Vector2D contact = capsulePoint - direction * capsule.radius;
		manifold.normal = -direction; // capsule -> shape (bodyB -> bodyA)
		manifold.AddPoint(contact, penetration, FeaturePoint);
		return true;
	}

	private static bool CapsuleVsCapsule(BodyStorage storage, Part indexA, Part indexB, out ContactManifold manifold)
	{
		manifold = .();

		CapsuleShape capsuleA;
		if (!storage.shapes.TryGetCapsuleAt(indexA.shape, out capsuleA))
			return false;

		CapsuleShape capsuleB;
		if (!storage.shapes.TryGetCapsuleAt(indexB.shape, out capsuleB))
			return false;

		Vector2D p1A, p2A, p1B, p2B;
		GetCapsuleEndpoints(storage, indexA.body, capsuleA, out p1A, out p2A);
		GetCapsuleEndpoints(storage, indexB.body, capsuleB, out p1B, out p2B);

		Vector2D closestA, closestB;
		float distanceSq = ClosestPointsBetweenSegments(p1A, p2A, p1B, p2B, out closestA, out closestB);
		float distance = Math.Sqrt(distanceSq);

		float radiusSum = capsuleA.radius + capsuleB.radius;
		if (distance >= radiusSum)
			return false;

		Vector2D segmentA = p2A - p1A;
		Vector2D segmentB = p2B - p1B;
		float lengthA = segmentA.Length;
		float lengthB = segmentB.Length;

		// Parallel overlap: the two straight sides face each other, so both ends
		// of the shared projection interval become contact points.
		if (lengthA > Epsilon && lengthB > Epsilon)
		{
			Vector2D directionA = segmentA / lengthA;
			Vector2D directionB = segmentB / lengthB;
			if (Math.Abs(Vector2D.Cross(directionA, directionB)) < CapsuleSideTolerance)
			{
				Vector2D normal = directionA.Perp;
				Vector2D centerDelta = (p1A + p2A) * 0.5f - (p1B + p2B) * 0.5f;
				if (Vector2D.Dot(centerDelta, normal) < 0.0f)
					normal = -normal;

				float perpendicularDistance = Vector2D.Dot(centerDelta, normal);
				float penetration = radiusSum - perpendicularDistance;

				float minA = Math.Min(Vector2D.Dot(p1A, directionA), Vector2D.Dot(p2A, directionA));
				float maxA = Math.Max(Vector2D.Dot(p1A, directionA), Vector2D.Dot(p2A, directionA));
				float minB = Math.Min(Vector2D.Dot(p1B, directionA), Vector2D.Dot(p2B, directionA));
				float maxB = Math.Max(Vector2D.Dot(p1B, directionA), Vector2D.Dot(p2B, directionA));

				float overlapStart = Math.Max(minA, minB);
				float overlapEnd = Math.Min(maxA, maxB);

				if (penetration > 0.0f && overlapEnd > overlapStart + Epsilon)
				{
					Vector2D surfaceOffset = normal * (capsuleB.radius - penetration * 0.5f);
					Vector2D pointStart = ProjectOntoLine(p1B, directionA, overlapStart) + surfaceOffset;
					Vector2D pointEnd = ProjectOntoLine(p1B, directionA, overlapEnd) + surfaceOffset;

					manifold.normal = normal;
					manifold.AddPoint(pointStart, penetration, MakeFeatureId(0, 0, 0));
					manifold.AddPoint(pointEnd, penetration, MakeFeatureId(0, 0, 1));
					return true;
				}
			}
		}

		Vector2D contactNormal;
		float contactPenetration = radiusSum - distance;
		if (distance > Epsilon)
			contactNormal = (closestA - closestB) / distance;
		else
		{
			Vector2D centerDelta = (p1A + p2A) * 0.5f - (p1B + p2B) * 0.5f;
			if (centerDelta.LengthSquared > Epsilon * Epsilon)
				contactNormal = centerDelta.Normalized;
			else if (lengthA > Epsilon)
				contactNormal = segmentA.Perp.Normalized;
			else
				contactNormal = .(0.0f, 1.0f);
		}

		// Midpoint of the two overlapping surfaces.
		Vector2D contact = closestB + contactNormal * (capsuleB.radius - contactPenetration * 0.5f);

		manifold.normal = contactNormal;
		manifold.AddPoint(contact, contactPenetration, FeaturePoint);
		return true;
	}

	// ------------------------------------------------------------------
	// Polygon narrowphase
	// ------------------------------------------------------------------

	// Circle vs Polygon. The polygon is B, so the normal points from the polygon
	// toward the circle. The circle center is transformed into polygon local
	// space, the edge with the largest signed distance is found, and an outside
	// center falls back to the closest boundary point.
	private static bool CircleVsPolygon(BodyStorage storage, Part circleIndex, Part polygonIndex, out ContactManifold manifold)
	{
		manifold = .();

		CircleShape circle;
		if (!storage.shapes.TryGetCircleAt(circleIndex.shape, out circle))
			return false;

		PolygonShape polygon;
		if (!storage.shapes.TryGetPolygonAt(polygonIndex.shape, out polygon))
			return false;

		if (!polygon.IsValid())
			return false;

		float rotation = storage.rotations[polygonIndex.body];
		Vector2D center = circle.GetCenter(storage.positions[circleIndex.body], storage.rotations[circleIndex.body]);
		Vector2D localCenter = (center - storage.positions[polygonIndex.body]).InvRotate(rotation);

		float maxSeparation = -float.MaxValue;
		int bestEdge = 0;
		for (int i = 0; i < polygon.count; i++)
		{
			float separation = Vector2D.Dot(polygon.normals[i], localCenter - polygon.vertices[i]);
			if (separation > maxSeparation)
			{
				maxSeparation = separation;
				bestEdge = i;
			}
		}

		Vector2D localNormal;
		float penetration;

		if (maxSeparation > 0.0f)
		{
			float bestDistanceSq = float.MaxValue;
			Vector2D bestClosest = .Zero;

			for (int i = 0; i < polygon.count; i++)
			{
				int next = (i + 1) % polygon.count;
				Vector2D closest = ClosestPointOnSegment(localCenter, polygon.vertices[i], polygon.vertices[next]);
				float distanceSq = (localCenter - closest).LengthSquared;
				if (distanceSq < bestDistanceSq)
				{
					bestDistanceSq = distanceSq;
					bestClosest = closest;
				}
			}

			float reach = circle.radius + polygon.radius;
			if (bestDistanceSq >= reach * reach)
				return false;

			float distance = Math.Sqrt(bestDistanceSq);
			localNormal = distance > Epsilon
				? (localCenter - bestClosest) / distance
				: polygon.normals[bestEdge];
			penetration = reach - distance;
		}
		else
		{
			// Center inside: push out through the face with the least overlap.
			localNormal = polygon.normals[bestEdge];
			penetration = circle.radius + polygon.radius - maxSeparation;
		}

		Vector2D worldNormal = localNormal.Rotate(rotation);
		manifold.normal = worldNormal; // polygon -> circle (bodyB -> bodyA)
		manifold.AddPoint(center - worldNormal * circle.radius, penetration, MakeFeatureId(bestEdge, 0, 0));
		return true;
	}

	// Box vs Polygon. The box is A and the polygon is B, so the normal points
	// from the polygon toward the box.
	private static bool BoxVsPolygon(BodyStorage storage, Part boxIndex, Part polygonIndex, out ContactManifold manifold)
	{
		manifold = .();

		BoxShape boxShape;
		if (!storage.shapes.TryGetBoxAt(boxIndex.shape, out boxShape))
			return false;

		PolygonShape polygon;
		if (!storage.shapes.TryGetPolygonAt(polygonIndex.shape, out polygon))
			return false;

		float boxRotation = storage.rotations[boxIndex.body];
		Vector2D boxCenter = boxShape.GetCenter(storage.positions[boxIndex.body], boxRotation);

		WorldPolygon boxPolygon = WorldPolygon.FromOrientedBox(boxCenter, boxRotation, boxShape.halfExtents);
		WorldPolygon otherPolygon = WorldPolygon.FromPolygon(polygon, storage.positions[polygonIndex.body], storage.rotations[polygonIndex.body]);
		return SATConvexPolygons(boxPolygon, otherPolygon, out manifold);
	}

	// Polygon vs Polygon (body A is indexA, body B is indexB).
	private static bool PolygonVsPolygon(BodyStorage storage, Part indexA, Part indexB, out ContactManifold manifold)
	{
		manifold = .();

		PolygonShape shapeA;
		if (!storage.shapes.TryGetPolygonAt(indexA.shape, out shapeA))
			return false;

		PolygonShape shapeB;
		if (!storage.shapes.TryGetPolygonAt(indexB.shape, out shapeB))
			return false;

		WorldPolygon polygonA = WorldPolygon.FromPolygon(shapeA, storage.positions[indexA.body], storage.rotations[indexA.body]);
		WorldPolygon polygonB = WorldPolygon.FromPolygon(shapeB, storage.positions[indexB.body], storage.rotations[indexB.body]);
		return SATConvexPolygons(polygonA, polygonB, out manifold);
	}

	// Full SAT over both convex polygons' face normals, minimum-penetration axis
	// selection, reference/incident face search and a Sutherland-Hodgman clip of
	// the incident edge against the reference side planes. The normal points from
	// shapeB toward shapeA.
	private static bool SATConvexPolygons(WorldPolygon shapeA, WorldPolygon shapeB, out ContactManifold manifold)
	{
		manifold = .();
		if (shapeA.count < 3 || shapeB.count < 3)
			return false;

		Vector2D centerDelta = shapeA.center - shapeB.center; // bodyB -> bodyA
		// Rounded corners inflate both cores; exact for face contacts.
		// shortcut: vertex-vertex corner contacts still use the face axes, upgrade with a GJK distance pass.
		float radiusSum = shapeA.radius + shapeB.radius;

		float bestPenetration = float.MaxValue;
		Vector2D bestNormal = .Zero;
		bool bestOnA = false;

		for (int i = 0; i < shapeA.count; i++)
		{
			Vector2D axis = shapeA.normals[i];
			if (Vector2D.Dot(axis, centerDelta) < 0.0f)
				axis = -axis;

			float penetration = shapeA.ProjectRadius(axis) + shapeB.ProjectRadius(axis) + radiusSum
				- Math.Abs(Vector2D.Dot(centerDelta, axis));
			if (penetration <= 0.0f)
				return false;

			if (penetration < bestPenetration - NormalTieTolerance)
			{
				bestPenetration = penetration;
				bestNormal = axis;
				bestOnA = true;
			}
		}

		for (int i = 0; i < shapeB.count; i++)
		{
			Vector2D axis = shapeB.normals[i];
			if (Vector2D.Dot(axis, centerDelta) < 0.0f)
				axis = -axis;

			float penetration = shapeA.ProjectRadius(axis) + shapeB.ProjectRadius(axis) + radiusSum
				- Math.Abs(Vector2D.Dot(centerDelta, axis));
			if (penetration <= 0.0f)
				return false;

			if (penetration < bestPenetration - NormalTieTolerance)
			{
				bestPenetration = penetration;
				bestNormal = axis;
				bestOnA = false;
			}
		}

		// The reference face belongs to the shape that owns the winning axis; its
		// outward direction points from the reference shape toward the incident
		// shape.
		WorldPolygon reference;
		WorldPolygon incident;
		Vector2D referenceOutward;
		int referenceSource;
		if (bestOnA)
		{
			reference = shapeA;
			incident = shapeB;
			referenceOutward = -bestNormal;
			referenceSource = 0;
		}
		else
		{
			reference = shapeB;
			incident = shapeA;
			referenceOutward = bestNormal;
			referenceSource = 1;
		}

		int referenceFace = 0;
		float bestAlignment = -float.MaxValue;
		for (int i = 0; i < reference.count; i++)
		{
			float alignment = Vector2D.Dot(reference.normals[i], referenceOutward);
			if (alignment > bestAlignment)
			{
				bestAlignment = alignment;
				referenceFace = i;
			}
		}

		Vector2D referenceStart = reference.vertices[referenceFace];
		Vector2D referenceEnd = reference.vertices[(referenceFace + 1) % reference.count];
		Vector2D referenceTangent = (referenceEnd - referenceStart).Normalized;
		float referenceMin = Vector2D.Dot(referenceStart, referenceTangent);
		float referenceMax = Vector2D.Dot(referenceEnd, referenceTangent);

		int incidentFace = 0;
		float bestOpposition = float.MaxValue;
		for (int i = 0; i < incident.count; i++)
		{
			float opposition = Vector2D.Dot(incident.normals[i], referenceOutward);
			if (opposition < bestOpposition)
			{
				bestOpposition = opposition;
				incidentFace = i;
			}
		}

		Vector2D incidentStart = incident.vertices[incidentFace];
		Vector2D incidentEnd = incident.vertices[(incidentFace + 1) % incident.count];

		Vector2D clippedStart, clippedEnd;
		int clippedCount = ClipSegmentToSlab(
			incidentStart, incidentEnd, referenceTangent,
			referenceMin, referenceMax,
			out clippedStart, out clippedEnd);

		for (int i = 0; i < clippedCount; i++)
		{
			Vector2D point = i == 0 ? clippedStart : clippedEnd;
			float separation = Vector2D.Dot(point - referenceStart, referenceOutward) - radiusSum;
			if (separation > 0.0f)
				continue;

			uint32 featureId = MakePolygonFeatureId(referenceSource, referenceFace, incidentFace, i);
			manifold.AddPoint(point, -separation, featureId);
		}

		if (manifold.pointCount == 0)
			return false;

		OrderPointsAlongTangent(ref manifold, referenceTangent);
		manifold.normal = bestNormal;
		return true;
	}

	// Capsule vs Polygon. The capsule is A and the polygon is B, so the normal
	// points from the polygon toward the capsule.
	private static bool CapsuleVsPolygon(BodyStorage storage, Part capsuleIndex, Part polygonIndex, out ContactManifold manifold)
	{
		manifold = .();

		CapsuleShape capsule;
		if (!storage.shapes.TryGetCapsuleAt(capsuleIndex.shape, out capsule))
			return false;

		PolygonShape polygon;
		if (!storage.shapes.TryGetPolygonAt(polygonIndex.shape, out polygon))
			return false;

		if (!polygon.IsValid())
			return false;

		Vector2D p1, p2;
		GetCapsuleEndpoints(storage, capsuleIndex.body, capsule, out p1, out p2);

		float rotation = storage.rotations[polygonIndex.body];
		Vector2D position = storage.positions[polygonIndex.body];
		WorldPolygon worldPolygon = WorldPolygon.FromPolygon(polygon, position, rotation);

		float bestDistanceSq = float.MaxValue;
		int bestEdge = 0;
		Vector2D bestCapsulePoint = p1;
		Vector2D bestPolygonPoint = worldPolygon.vertices[0];

		for (int i = 0; i < worldPolygon.count; i++)
		{
			int next = (i + 1) % worldPolygon.count;
			Vector2D capsulePoint, polygonPoint;
			float distanceSq = ClosestPointsBetweenSegments(
				p1, p2, worldPolygon.vertices[i], worldPolygon.vertices[next],
				out capsulePoint, out polygonPoint);
			if (distanceSq < bestDistanceSq)
			{
				bestDistanceSq = distanceSq;
				bestEdge = i;
				bestCapsulePoint = capsulePoint;
				bestPolygonPoint = polygonPoint;
			}
		}

		// The core touches the polygon when it crosses an edge or lies inside it;
		// closest points then give no direction.
		if (bestDistanceSq <= Epsilon * Epsilon
			|| MaxPolygonSeparation(polygon, (p1 - position).InvRotate(rotation)) <= 0.0f)
			return CapsuleCrossingPolygon(worldPolygon, p1, p2, capsule.radius, out manifold);

		if (bestDistanceSq >= capsule.radius * capsule.radius)
			return false;

		float distance = Math.Sqrt(bestDistanceSq);
		Vector2D normal = (bestCapsulePoint - bestPolygonPoint) / distance;

		// Parallel face contact: clip the capsule surface line to the edge.
		Vector2D coreAxis = p2 - p1;
		float coreLength = coreAxis.Length;
		Vector2D edgeStart = worldPolygon.vertices[bestEdge];
		Vector2D edgeEnd = worldPolygon.vertices[(bestEdge + 1) % worldPolygon.count];
		Vector2D edgeAxis = edgeEnd - edgeStart;
		float edgeLength = edgeAxis.Length;

		if (coreLength > Epsilon && edgeLength > Epsilon)
		{
			Vector2D coreDirection = coreAxis / coreLength;
			Vector2D edgeDirection = edgeAxis / edgeLength;
			if (Math.Abs(Vector2D.Cross(coreDirection, edgeDirection)) < CapsuleFaceTolerance)
			{
				Vector2D tangent = normal.Perp;
				float minCoordinate = Math.Min(Vector2D.Dot(edgeStart, tangent), Vector2D.Dot(edgeEnd, tangent));
				float maxCoordinate = Math.Max(Vector2D.Dot(edgeStart, tangent), Vector2D.Dot(edgeEnd, tangent));

				Vector2D sideStart = p1 - normal * capsule.radius;
				Vector2D sideEnd = p2 - normal * capsule.radius;

				Vector2D clippedStart, clippedEnd;
				int clippedCount = ClipSegmentToSlab(
					sideStart, sideEnd, tangent, minCoordinate, maxCoordinate,
					out clippedStart, out clippedEnd);

				for (int i = 0; i < clippedCount; i++)
				{
					Vector2D point = i == 0 ? clippedStart : clippedEnd;
					float separation = Vector2D.Dot(point - edgeStart, normal);
					if (separation > 0.0f)
						continue;
					manifold.AddPoint(point, -separation, MakeFeatureId(bestEdge, 0, i));
				}

				if (manifold.pointCount > 0)
				{
					OrderPointsAlongTangent(ref manifold, tangent);
					manifold.normal = normal;
					return true;
				}
			}
		}

		float penetration = capsule.radius - distance;
		if (penetration <= 0.0f)
			return false;

		manifold.normal = normal;
		manifold.AddPoint(bestCapsulePoint - normal * capsule.radius, penetration, FeaturePoint);
		return true;
	}

	// SAT over the polygon faces and the capsule side: the smallest push that
	// separates them, however far the core reaches through.
	private static bool CapsuleCrossingPolygon(WorldPolygon polygon, Vector2D p1, Vector2D p2, float radius,
		out ContactManifold manifold)
	{
		manifold = .();
		float bestPenetration = float.MaxValue;
		Vector2D bestNormal = .(0.0f, 1.0f); // polygon -> capsule
		int bestFace = -1;
		for (int i = 0; i < polygon.count; i++)
		{
			Vector2D axis = polygon.normals[i];
			float penetration = radius + Vector2D.Dot(polygon.vertices[i], axis)
				- Math.Min(Vector2D.Dot(p1, axis), Vector2D.Dot(p2, axis));
			if (penetration < bestPenetration - NormalTieTolerance)
			{
				bestPenetration = penetration;
				bestNormal = axis;
				bestFace = i;
			}
		}

		Vector2D core = p2 - p1;
		if (core.Length > Epsilon)
		{
			Vector2D side = core.Normalized.Perp;
			for (int sign = 0; sign < 2; sign++)
			{
				Vector2D axis = sign == 0 ? side : -side;
				float reach = -float.MaxValue;
				for (int i = 0; i < polygon.count; i++)
					reach = Math.Max(reach, Vector2D.Dot(polygon.vertices[i], axis));
				float penetration = radius + reach - Vector2D.Dot(p1, axis);
				if (penetration < bestPenetration - NormalTieTolerance)
				{
					bestPenetration = penetration;
					bestNormal = axis;
					bestFace = -1;
				}
			}
		}

		if (bestPenetration <= 0.0f)
			return false;
		manifold.normal = bestNormal;

		// A face axis clips the capsule surface to that face, for up to two points.
		if (bestFace >= 0)
		{
			Vector2D start = polygon.vertices[bestFace];
			Vector2D end = polygon.vertices[(bestFace + 1) % polygon.count];
			Vector2D tangent = bestNormal.Perp;
			Vector2D clippedStart, clippedEnd;
			int clippedCount = ClipSegmentToSlab(p1 - bestNormal * radius, p2 - bestNormal * radius, tangent,
				Math.Min(Vector2D.Dot(start, tangent), Vector2D.Dot(end, tangent)),
				Math.Max(Vector2D.Dot(start, tangent), Vector2D.Dot(end, tangent)),
				out clippedStart, out clippedEnd);
			for (int i = 0; i < clippedCount; i++)
			{
				Vector2D point = i == 0 ? clippedStart : clippedEnd;
				float separation = Vector2D.Dot(point - start, bestNormal);
				if (separation <= 0.0f)
					manifold.AddPoint(point, -separation, MakeFeatureId(bestFace, 0, i));
			}
			if (manifold.pointCount > 0)
			{
				OrderPointsAlongTangent(ref manifold, tangent);
				return true;
			}
		}

		// Otherwise the polygon corner reaching furthest into the capsule.
		int deepest = 0;
		for (int i = 1; i < polygon.count; i++)
		{
			if (Vector2D.Dot(polygon.vertices[i], bestNormal) > Vector2D.Dot(polygon.vertices[deepest], bestNormal))
				deepest = i;
		}
		manifold.AddPoint(polygon.vertices[deepest], bestPenetration, FeaturePoint);
		return true;
	}

	// ------------------------------------------------------------------
	// Segment narrowphase
	// ------------------------------------------------------------------

	private static bool CircleVsSegment(BodyStorage storage, Part circleIndex, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();

		CircleShape circle;
		if (!storage.shapes.TryGetCircleAt(circleIndex.shape, out circle))
			return false;

		Vector2D center = circle.GetCenter(storage.positions[circleIndex.body], storage.rotations[circleIndex.body]);
		return CircleVsWorldSegment(circle.radius, center, segment, out manifold);
	}

	private static bool CircleVsWorldSegment(float radius, Vector2D center, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();

		Vector2D edge = segment.p2 - segment.p1;
		float length = edge.Length;
		if (length <= Epsilon)
			return false;

		Vector2D direction = edge / length;
		Vector2D edgeNormal = direction.Perp;
		float side = Vector2D.Dot(edgeNormal, center - segment.p1);
		if (segment.isOneSided)
		{
			if (side <= 0.0f)
				return false;
		}
		else if (side < 0.0f)
		{
			edgeNormal = -edgeNormal;
		}

		Vector2D closest = ClosestPointOnSegment(center, segment.p1, segment.p2);
		float distanceSq = (center - closest).LengthSquared;
		if (distanceSq >= radius * radius)
			return false;

		float distance = Math.Sqrt(distanceSq);
		Vector2D normal = distance > Epsilon ? (center - closest) / distance : edgeNormal;

		float parameter = Vector2D.Dot(closest - segment.p1, direction) / length;
		if (parameter <= GhostTolerance)
			normal = ClampGhostNormal(segment, true, edgeNormal, normal);
		else if (parameter >= 1.0f - GhostTolerance)
			normal = ClampGhostNormal(segment, false, edgeNormal, normal);

		float penetration = radius - Vector2D.Dot(center - closest, normal);
		if (penetration <= 0.0f)
			return false;

		manifold.normal = normal; // segment -> circle
		manifold.AddPoint(center - normal * radius, penetration, FeaturePoint);
		return true;
	}

	private static bool CapsuleVsSegment(BodyStorage storage, Part capsuleIndex, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();

		CapsuleShape capsule;
		if (!storage.shapes.TryGetCapsuleAt(capsuleIndex.shape, out capsule))
			return false;

		Vector2D p1, p2;
		GetCapsuleEndpoints(storage, capsuleIndex.body, capsule, out p1, out p2);

		Vector2D edge = segment.p2 - segment.p1;
		float length = edge.Length;
		if (length <= Epsilon)
			return false;

		Vector2D direction = edge / length;
		Vector2D edgeNormal = direction.Perp;
		Vector2D capsuleCenter = (p1 + p2) * 0.5f;
		float side = Vector2D.Dot(edgeNormal, capsuleCenter - segment.p1);
		if (segment.isOneSided)
		{
			if (side <= 0.0f)
				return false;
		}
		else if (side < 0.0f)
		{
			edgeNormal = -edgeNormal;
		}

		Vector2D corePoint, edgePoint;
		float distanceSq = ClosestPointsBetweenSegments(
			p1, p2, segment.p1, segment.p2, out corePoint, out edgePoint);
		if (distanceSq >= capsule.radius * capsule.radius)
			return false;

		float distance = Math.Sqrt(distanceSq);
		Vector2D normal = distance > Epsilon ? (corePoint - edgePoint) / distance : edgeNormal;

		float parameter = Vector2D.Dot(edgePoint - segment.p1, direction) / length;
		if (parameter <= GhostTolerance)
			normal = ClampGhostNormal(segment, true, edgeNormal, normal);
		else if (parameter >= 1.0f - GhostTolerance)
			normal = ClampGhostNormal(segment, false, edgeNormal, normal);

		// Parallel side contact: clip the capsule surface line to the edge span
		// so a capsule sliding along chain terrain gets a stable two-point face.
		Vector2D coreAxis = p2 - p1;
		float coreLength = coreAxis.Length;
		if (coreLength > Epsilon)
		{
			Vector2D coreDirection = coreAxis / coreLength;
			if (Math.Abs(Vector2D.Cross(coreDirection, direction)) < CapsuleFaceTolerance)
			{
				Vector2D tangent = normal.Perp;
				float minCoordinate = Math.Min(Vector2D.Dot(segment.p1, tangent), Vector2D.Dot(segment.p2, tangent));
				float maxCoordinate = Math.Max(Vector2D.Dot(segment.p1, tangent), Vector2D.Dot(segment.p2, tangent));

				Vector2D sideStart = p1 - normal * capsule.radius;
				Vector2D sideEnd = p2 - normal * capsule.radius;

				Vector2D clippedStart, clippedEnd;
				int clippedCount = ClipSegmentToSlab(
					sideStart, sideEnd, tangent, minCoordinate, maxCoordinate,
					out clippedStart, out clippedEnd);

				for (int i = 0; i < clippedCount; i++)
				{
					Vector2D point = i == 0 ? clippedStart : clippedEnd;
					float separation = Vector2D.Dot(point - segment.p1, normal);
					if (separation > 0.0f)
						continue;
					manifold.AddPoint(point, -separation, MakeFeatureId(0, 0, i));
				}

				if (manifold.pointCount > 0)
				{
					OrderPointsAlongTangent(ref manifold, tangent);
					manifold.normal = normal;
					return true;
				}
			}
		}

		float penetration = capsule.radius - Vector2D.Dot(corePoint - edgePoint, normal);
		if (penetration <= 0.0f)
			return false;

		manifold.normal = normal;
		manifold.AddPoint(corePoint - normal * capsule.radius, penetration, FeaturePoint);
		return true;
	}

	// Box vs Segment. The box is A and the segment is B, so the normal points
	// from the segment toward the box.
	private static bool BoxVsSegment(BodyStorage storage, Part boxIndex, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();

		BoxShape boxShape;
		if (!storage.shapes.TryGetBoxAt(boxIndex.shape, out boxShape))
			return false;

		float rotation = storage.rotations[boxIndex.body];
		Vector2D center = boxShape.GetCenter(storage.positions[boxIndex.body], rotation);
		WorldPolygon polygon = WorldPolygon.FromOrientedBox(center, rotation, boxShape.halfExtents);
		return SegmentVsWorldPolygon(segment, polygon, out manifold);
	}

	// Polygon vs Segment. The polygon is A and the segment is B, so the normal
	// points from the segment toward the polygon.
	private static bool PolygonVsSegment(BodyStorage storage, Part polygonIndex, SegmentShape segment, out ContactManifold manifold)
	{
		manifold = .();

		PolygonShape polygon;
		if (!storage.shapes.TryGetPolygonAt(polygonIndex.shape, out polygon))
			return false;

		WorldPolygon worldPolygon = WorldPolygon.FromPolygon(polygon, storage.positions[polygonIndex.body], storage.rotations[polygonIndex.body]);
		return SegmentVsWorldPolygon(segment, worldPolygon, out manifold);
	}

	// One-sided segment against a convex polygon (a box is expressed as one).
	// The segment is the reference face: the incident polygon edge is clipped to
	// the segment span, points in front of the one-sided surface are discarded,
	// and the result is emitted with the segment normal. The normal points from
	// the segment toward the polygon.
	private static bool SegmentVsWorldPolygon(SegmentShape segment, WorldPolygon other, out ContactManifold manifold)
	{
		manifold = .();
		if (other.count < 3)
			return false;

		Vector2D edge = segment.p2 - segment.p1;
		float length = edge.Length;
		if (length <= Epsilon)
			return false;

		Vector2D direction = edge / length;
		Vector2D edgeNormal = direction.Perp;

		float side = Vector2D.Dot(edgeNormal, other.center - segment.p1);
		if (segment.isOneSided)
		{
			if (side <= 0.0f)
				return false;
		}
		else if (side < 0.0f)
		{
			edgeNormal = -edgeNormal;
		}

		Vector2D tangent = edgeNormal.Perp;
		float minCoordinate = Math.Min(Vector2D.Dot(segment.p1, tangent), Vector2D.Dot(segment.p2, tangent));
		float maxCoordinate = Math.Max(Vector2D.Dot(segment.p1, tangent), Vector2D.Dot(segment.p2, tangent));

		int incidentFace = 0;
		float bestOpposition = float.MaxValue;
		for (int i = 0; i < other.count; i++)
		{
			float opposition = Vector2D.Dot(other.normals[i], edgeNormal);
			if (opposition < bestOpposition)
			{
				bestOpposition = opposition;
				incidentFace = i;
			}
		}

		Vector2D incidentStart = other.vertices[incidentFace];
		Vector2D incidentEnd = other.vertices[(incidentFace + 1) % other.count];

		Vector2D clippedStart, clippedEnd;
		int clippedCount = ClipSegmentToSlab(
			incidentStart, incidentEnd, tangent, minCoordinate, maxCoordinate,
			out clippedStart, out clippedEnd);

		for (int i = 0; i < clippedCount; i++)
		{
			Vector2D point = i == 0 ? clippedStart : clippedEnd;
			float separation = Vector2D.Dot(point - segment.p1, edgeNormal) - other.radius;
			if (separation > 0.0f)
				continue;
			manifold.AddPoint(point, -separation, MakeFeatureId(incidentFace, 0, i));
		}

		if (manifold.pointCount == 0)
		{
			// Fallback: deepest polygon vertex behind the one-sided surface that
			// still lies within the segment span.
			float deepestSeparation = 0.0f;
			Vector2D deepestPoint = .Zero;
			for (int i = 0; i < other.count; i++)
			{
				Vector2D vertex = other.vertices[i];
				float coordinate = Vector2D.Dot(vertex, tangent);
				if (coordinate < minCoordinate - Epsilon || coordinate > maxCoordinate + Epsilon)
					continue;

				float separation = Vector2D.Dot(vertex - segment.p1, edgeNormal) - other.radius;
				if (separation < deepestSeparation)
				{
					deepestSeparation = separation;
					deepestPoint = vertex;
				}
			}

			if (deepestSeparation >= 0.0f)
				return false;
			manifold.AddPoint(deepestPoint, -deepestSeparation, MakeFeatureId(incidentFace, 0, 0));
		}

		OrderPointsAlongTangent(ref manifold, tangent);
		manifold.normal = edgeNormal; // segment -> polygon
		return true;
	}

	// Ghost-vertex anti-snagging: at a ghosted endpoint, a candidate contact
	// normal outside the convex Voronoi cone between the neighbouring edge normal
	// and this edge normal is clamped to this edge normal. A flat seam (parallel
	// adjacents) therefore always resolves straight out of the tiled surface.
	private static Vector2D ClampGhostNormal(SegmentShape segment, bool atStart, Vector2D edgeNormal, Vector2D candidate)
	{
		if (!segment.hasGhostVertices)
			return candidate;

		Vector2D adjacentEdge = atStart
			? segment.p1 - segment.ghostPrev
			: segment.ghostNext - segment.p2;
		if (adjacentEdge.LengthSquared <= Epsilon * Epsilon)
			return candidate;

		Vector2D adjacentNormal = adjacentEdge.Normalized.Perp;
		// Two-sided segments may present their back face; mirror the neighbour normal with it.
		if (Vector2D.Dot(edgeNormal, (segment.p2 - segment.p1).Perp) < 0.0f)
			adjacentNormal = -adjacentNormal;
		float corner = Vector2D.Cross(adjacentNormal, edgeNormal);
		if (Math.Abs(corner) <= ParallelTolerance)
			return edgeNormal;

		bool inside;
		if (corner > 0.0f)
		{
			inside = Vector2D.Cross(adjacentNormal, candidate) >= -ParallelTolerance
				&& Vector2D.Cross(candidate, edgeNormal) >= -ParallelTolerance;
		}
		else
		{
			inside = Vector2D.Cross(adjacentNormal, candidate) <= ParallelTolerance
				&& Vector2D.Cross(candidate, edgeNormal) <= ParallelTolerance;
		}

		return inside ? candidate : edgeNormal;
	}

	private static float MaxPolygonSeparation(PolygonShape polygon, Vector2D localPoint)
	{
		float result = -float.MaxValue;
		for (int i = 0; i < polygon.count; i++)
		{
			float separation = Vector2D.Dot(polygon.normals[i], localPoint - polygon.vertices[i]);
			if (separation > result)
				result = separation;
		}
		return result;
	}

	private static uint32 MakePolygonFeatureId(int referenceSource, int referenceFace, int incidentFace, int pointIndex)
	{
		return (uint32)0x80000000
			| ((uint32)referenceSource << 16)
			| ((uint32)(referenceFace & 0xF) << 8)
			| ((uint32)(incidentFace & 0xF) << 4)
			| (uint32)(pointIndex & 0xF);
	}

	private static AxisTest TestBoxAxis(OBB obbA, OBB obbB, Vector2D axis, Vector2D centerDelta)
	{
		AxisTest result = .();

		float radiusA = obbA.ProjectRadius(axis);
		float radiusB = obbB.ProjectRadius(axis);
		float distance = Vector2D.Dot(centerDelta, axis);
		float penetration = radiusA + radiusB - Math.Abs(distance);

		if (penetration <= 0.0f)
			return result;

		result.overlaps = true;
		result.penetration = penetration;
		result.normal = distance >= 0.0f ? axis : -axis; // bodyB -> bodyA
		return result;
	}

	private static bool TestCapsuleAxis(
		OBB obb, Vector2D capsuleCenter, Vector2D segmentDelta, float radius,
		Vector2D axis, int source,
		ref float bestPenetration, ref Vector2D bestOutward, ref int bestSource)
	{
		float radiusBox = obb.ProjectRadius(axis);
		float radiusCapsule = Math.Abs(Vector2D.Dot(segmentDelta, axis)) * 0.5f + radius;
		float distance = Vector2D.Dot(capsuleCenter - obb.center, axis);
		float penetration = radiusBox + radiusCapsule - Math.Abs(distance);

		if (penetration <= 0.0f)
			return false;

		if (penetration < bestPenetration || bestSource < 0)
		{
			bestPenetration = penetration;
			bestOutward = distance >= 0.0f ? axis : -axis; // shape -> capsule
			bestSource = source;
		}

		return true;
	}

	private static void GetCapsuleEndpoints(BodyStorage storage, int index, CapsuleShape capsule, out Vector2D p1, out Vector2D p2)
	{
		Vector2D position = storage.positions[index];
		float rotation = storage.rotations[index];
		p1 = position + capsule.p1.Rotate(rotation);
		p2 = position + capsule.p2.Rotate(rotation);
	}

	private static Vector2D ClosestPointOnSegment(Vector2D point, Vector2D p1, Vector2D p2)
	{
		Vector2D segment = p2 - p1;
		float lengthSq = segment.LengthSquared;
		if (lengthSq <= Epsilon * Epsilon)
			return p1;

		float t = Math.Clamp(Vector2D.Dot(point - p1, segment) / lengthSq, 0.0f, 1.0f);
		return p1 + segment * t;
	}

	// Closest point pair between two 2D segments, returning the squared distance.
	// This is the standard parametric solution with all four endpoint clamping
	// cases handled explicitly.
	private static float ClosestPointsBetweenSegments(
		Vector2D p1, Vector2D q1, Vector2D p2, Vector2D q2,
		out Vector2D closest1, out Vector2D closest2)
	{
		Vector2D d1 = q1 - p1;
		Vector2D d2 = q2 - p2;
		Vector2D r = p1 - p2;

		float a = Vector2D.Dot(d1, d1);
		float e = Vector2D.Dot(d2, d2);
		float f = Vector2D.Dot(d2, r);

		float s = 0.0f;
		float t = 0.0f;
		float epsilonSq = Epsilon * Epsilon;

		if (a <= epsilonSq && e <= epsilonSq)
		{
			s = 0.0f;
			t = 0.0f;
		}
		else if (a <= epsilonSq)
		{
			s = 0.0f;
			t = Math.Clamp(f / e, 0.0f, 1.0f);
		}
		else
		{
			float c = Vector2D.Dot(d1, r);
			if (e <= epsilonSq)
			{
				t = 0.0f;
				s = Math.Clamp(-c / a, 0.0f, 1.0f);
			}
			else
			{
				float b = Vector2D.Dot(d1, d2);
				float denominator = a * e - b * b;

				if (denominator > epsilonSq)
					s = Math.Clamp((b * f - c * e) / denominator, 0.0f, 1.0f);
				else
					s = 0.0f;

				t = (b * s + f) / e;

				if (t < 0.0f)
				{
					t = 0.0f;
					s = Math.Clamp(-c / a, 0.0f, 1.0f);
				}
				else if (t > 1.0f)
				{
					t = 1.0f;
					s = Math.Clamp((b - c) / a, 0.0f, 1.0f);
				}
			}
		}

		closest1 = p1 + d1 * s;
		closest2 = p2 + d2 * t;
		return (closest1 - closest2).LengthSquared;
	}

	// Closest point pair between a segment and an orthonormal box in its local
	// space. The closest features between a segment and an axis-aligned rectangle
	// are covered by testing the four rectangle edges plus the inside cases.
	private static float ClosestSegmentToOBB(OBB obb, Vector2D p1, Vector2D p2, out Vector2D segmentPoint, out Vector2D boxPoint)
	{
		Vector2D localP1 = obb.ToLocal(p1);
		Vector2D localP2 = obb.ToLocal(p2);
		Vector2D halfExtents = obb.halfExtents;

		if (Math.Abs(localP1.x) <= halfExtents.x && Math.Abs(localP1.y) <= halfExtents.y)
		{
			segmentPoint = p1;
			boxPoint = p1;
			return 0.0f;
		}

		if (Math.Abs(localP2.x) <= halfExtents.x && Math.Abs(localP2.y) <= halfExtents.y)
		{
			segmentPoint = p2;
			boxPoint = p2;
			return 0.0f;
		}

		float bestDistanceSq = float.MaxValue;
		Vector2D bestSegment = localP1;
		Vector2D bestBox = localP1;

		for (int edge = 0; edge < 4; edge++)
		{
			Vector2D edgeStart;
			Vector2D edgeEnd;
			switch (edge)
			{
			case 0:
				edgeStart = .(-halfExtents.x, -halfExtents.y);
				edgeEnd = .(halfExtents.x, -halfExtents.y);
			case 1:
				edgeStart = .(halfExtents.x, -halfExtents.y);
				edgeEnd = .(halfExtents.x, halfExtents.y);
			case 2:
				edgeStart = .(halfExtents.x, halfExtents.y);
				edgeEnd = .(-halfExtents.x, halfExtents.y);
			default:
				edgeStart = .(-halfExtents.x, halfExtents.y);
				edgeEnd = .(-halfExtents.x, -halfExtents.y);
			}

			Vector2D edgeClosestSegment, edgeClosestBox;
			float distanceSq = ClosestPointsBetweenSegments(localP1, localP2, edgeStart, edgeEnd, out edgeClosestSegment, out edgeClosestBox);
			if (distanceSq < bestDistanceSq)
			{
				bestDistanceSq = distanceSq;
				bestSegment = edgeClosestSegment;
				bestBox = edgeClosestBox;
			}
		}

		segmentPoint = obb.ToWorld(bestSegment);
		boxPoint = obb.ToWorld(bestBox);
		return bestDistanceSq;
	}

	// Clips a segment to the slab [minCoord, maxCoord] along the tangent axis.
	// Returns 0, 1 or 2 points in the out parameters.
	private static int ClipSegmentToSlab(
		Vector2D p0, Vector2D p1, Vector2D tangent, float minCoord, float maxCoord,
		out Vector2D clipped0, out Vector2D clipped1)
	{
		clipped0 = p0;
		clipped1 = p1;

		float t0 = Vector2D.Dot(p0, tangent);
		float t1 = Vector2D.Dot(p1, tangent);
		float delta = t1 - t0;

		float startFraction = 0.0f;
		float endFraction = 1.0f;

		if (Math.Abs(delta) <= Epsilon)
		{
			if (t0 < minCoord || t0 > maxCoord)
				return 0;
		}
		else
		{
			float minFraction = (minCoord - t0) / delta;
			float maxFraction = (maxCoord - t0) / delta;

			float enterFraction = Math.Min(minFraction, maxFraction);
			float exitFraction = Math.Max(minFraction, maxFraction);

			startFraction = Math.Max(0.0f, enterFraction);
			endFraction = Math.Min(1.0f, exitFraction);

			if (startFraction > endFraction)
				return 0;
		}

		Vector2D direction = p1 - p0;
		clipped0 = p0 + direction * startFraction;
		clipped1 = p0 + direction * endFraction;

		if (endFraction - startFraction <= Epsilon)
			return 1;

		return 2;
	}

	private static void OrderPointsAlongTangent(ref ContactManifold manifold, Vector2D tangent)
	{
		if (manifold.pointCount != 2)
			return;

		float coordinate0 = Vector2D.Dot(manifold.points[0].position, tangent);
		float coordinate1 = Vector2D.Dot(manifold.points[1].position, tangent);
		if (coordinate0 <= coordinate1)
			return;

		ContactPoint swap = manifold.points[0];
		manifold.points[0] = manifold.points[1];
		manifold.points[1] = swap;
	}

	private static uint32 MakeFeatureId(int referenceSource, int incidentSource, int pointIndex)
	{
		return ((uint32)referenceSource << 8) | ((uint32)incidentSource << 4) | (uint32)pointIndex;
	}

	private static Vector2D ProjectOntoLine(Vector2D linePoint, Vector2D direction, float coordinate)
	{
		return linePoint + direction * (coordinate - Vector2D.Dot(linePoint, direction));
	}
}
