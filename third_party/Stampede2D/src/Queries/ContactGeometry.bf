using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

// Speculative contacts and internal-edge removal (see SolverSettings). Both
// build contacts by clipping one convex core against a face of another.
// RefreshContacts and probes still see raw geometry.
extension PhysicsWorld
{
	// (mover slot << 32 | static slot) of this tick's candidate pairs, ascending.
	private List<uint64> staticNeighbors = new .() ~ delete _;

	private static Vector2D FaceNormal(ref ConvexProxy proxy, int face)
	{
		Vector2D start = proxy.points[face];
		Vector2D normal = (proxy.points[(face + 1) % proxy.count] - start).Perp.Normalized;
		Vector2D centre = .Zero;
		for (int i = 0; i < proxy.count; i++)
			centre += proxy.points[i];
		centre *= 1.0f / proxy.count;
		return Vector2D.Dot(normal, start - centre) < 0.0f ? -normal : normal;
	}

	// Writes the points of mover that lie within maxSeparation of the face.
	private static void ClipToFace(ref ConvexProxy reference, int face, Vector2D normal, ref ConvexProxy mover,
		float maxSeparation, Vector2D origin, ref ContactManifold manifold)
	{
		manifold.pointCount = 0;
		Vector2D start = reference.points[face];
		Vector2D edge = reference.points[(face + 1) % reference.count] - start;
		float length = edge.Length;
		if (!(length > 0.0f))
			return;
		Vector2D tangent = edge * (1.0f / length);

		// Incident edge: the deepest point and its deeper neighbour.
		int deepest = mover.Support(-normal);
		Vector2D p0 = mover.points[deepest];
		Vector2D p1 = p0;
		if (mover.count == 2)
			p1 = mover.points[1 - deepest];
		else if (mover.count > 2)
		{
			Vector2D previous = mover.points[(deepest + mover.count - 1) % mover.count];
			Vector2D next = mover.points[(deepest + 1) % mover.count];
			p1 = Vector2D.Dot(previous, normal) < Vector2D.Dot(next, normal) ? previous : next;
		}
		p0 -= normal * mover.radius;
		p1 -= normal * mover.radius;
		if (Vector2D.Dot(p0, tangent) > Vector2D.Dot(p1, tangent))
			Swap!(p0, p1);

		float low = Vector2D.Dot(start, tangent);
		float high = low + length;
		float t0 = Vector2D.Dot(p0, tangent);
		float t1 = Vector2D.Dot(p1, tangent);
		if (t1 < low || t0 > high)
			return;
		Vector2D delta = p1 - p0;
		Vector2D first = t0 < low ? p0 + delta * ((low - t0) / (t1 - t0)) : p0;
		Vector2D second = t1 > high ? p0 + delta * ((high - t0) / (t1 - t0)) : p1;

		int count = (second - first).LengthSquared > 0.000001f ? 2 : 1;
		for (int i = 0; i < count; i++)
		{
			Vector2D point = i == 0 ? first : second;
			float separation = Vector2D.Dot(point - start, normal) - reference.radius;
			if (separation <= maxSeparation)
				manifold.AddPoint(point + origin, -separation, 0x7E000000 | (uint32)(face << 4) | (uint32)i);
		}
	}

	// Keeps the face of reference that separates it furthest from mover.
	private static void BestFace(ref ConvexProxy reference, ref ConvexProxy mover, ref int best, ref float bestSeparation, uint64 skip = 0)
	{
		if (reference.count < 3)
			return;
		for (int face = 0; face < reference.count; face++)
		{
			if ((skip & (1UL << face)) != 0)
				continue;
			Vector2D normal = FaceNormal(ref reference, face);
			float separation = Vector2D.Dot(mover.points[mover.Support(-normal)] - reference.points[face], normal) - mover.radius - reference.radius;
			if (separation > bestSeparation)
			{
				best = face;
				bestSeparation = separation;
			}
		}
	}

	// Appends contacts for the shape pairs of two bodies that are separated by at
	// most margin. manifolds[first..] are the pair's overlapping manifolds.
	// shortcut: segment and chain colliders get no speculative contacts.
	private void AddSpeculative(int indexA, int indexB, float margin, List<ContactManifold> manifolds, int first)
	{
		int end = manifolds.Count;
		for (int shapeA = shapes.GetFirstShapeIndex(indexA); shapeA >= 0; shapeA = shapes.GetNextShapeIndex(shapeA))
		{
			shapeLoop: for (int shapeB = shapes.GetFirstShapeIndex(indexB); shapeB >= 0; shapeB = shapes.GetNextShapeIndex(shapeB))
			{
				var metaA = ref shapes.metas[shapeA];
				var metaB = ref shapes.metas[shapeB];
				if (metaA.isSensor || metaB.isSensor || metaA.type == .Chain || metaB.type == .Chain
					|| metaA.type == .Segment || metaB.type == .Segment
					|| !metaA.filter.Normalized.ShouldCollide(metaB.filter.Normalized))
					continue;
				for (int i = first; i < end; i++)
				{
					ContactManifold existing = manifolds[i];
					if ((existing.shapeA == shapeA && existing.shapeB == shapeB) || (existing.shapeA == shapeB && existing.shapeB == shapeA))
						continue shapeLoop;
				}

				Vector2D origin = storage.positions[indexA];
				ConvexProxy proxyA = default;
				ConvexProxy proxyB = default;
				Vector2D front;
				BuildShapeProxy(shapeA, 0, origin, ref proxyA, out front);
				BuildShapeProxy(shapeB, 0, origin, ref proxyB, out front);
				ProxyDistance gap = ConvexDistance.Compute(&proxyA, .Zero, &proxyB);
				if (!(gap.distance > 0.0f && gap.distance <= margin))
					continue;

				// Face contacts keep two points; the GJK normal is noise at tiny gaps.
				ContactManifold manifold = .();
				int faceA = -1;
				int faceB = -1;
				float separationA = -float.MaxValue;
				float separationB = -float.MaxValue;
				BestFace(ref proxyA, ref proxyB, ref faceA, ref separationA);
				BestFace(ref proxyB, ref proxyA, ref faceB, ref separationB);
				if (faceB >= 0 && separationB >= separationA)
				{
					manifold.normal = FaceNormal(ref proxyB, faceB);
					ClipToFace(ref proxyB, faceB, manifold.normal, ref proxyA, margin, origin, ref manifold);
				}
				else if (faceA >= 0)
				{
					Vector2D outward = FaceNormal(ref proxyA, faceA);
					manifold.normal = -outward;
					ClipToFace(ref proxyA, faceA, outward, ref proxyB, margin, origin, ref manifold);
				}
				if (manifold.pointCount == 0)
				{
					manifold.normal = gap.normal;
					manifold.AddPoint((gap.pointA + gap.pointB) * 0.5f + origin, -gap.distance, 0x7F000000);
				}
				CollisionDetector.StampPair(storage, storage.GetId(indexA), storage.GetId(indexB), shapeA, shapeB, ref manifold);
				manifolds.Add(manifold);
			}
		}
	}

	private void CollectStaticNeighbors()
	{
		staticNeighbors.Clear();
		for (uint64 pairKey in treeBroadphase.pairs)
		{
			int low = BroadphaseTree.PairLowIndex(pairKey);
			int high = BroadphaseTree.PairHighIndex(pairKey);
			bool lowStatic = storage.flags[low].HasFlag(.IsStatic);
			if (lowStatic == storage.flags[high].HasFlag(.IsStatic))
				continue;
			staticNeighbors.Add(((uint64)(lowStatic ? high : low) << 32) | (uint64)(lowStatic ? low : high));
		}
		BroadphaseTree.HeapSort<uint64>(staticNeighbors);
	}

	// Is point inside another solid static box / polygon near the mover?
	// shortcut: a face counts as covered when its midpoint is, so half-offset tiles keep their seams.
	private bool IsCovered(int mover, int tileShape, Vector2D point)
	{
		uint64 key = (uint64)mover << 32;
		int low = 0;
		int high = staticNeighbors.Count;
		while (low < high)
		{
			int middle = (low + high) / 2;
			if (staticNeighbors[middle] < key)
				low = middle + 1;
			else
				high = middle;
		}

		for (int i = low; i < staticNeighbors.Count && (staticNeighbors[i] >> 32) == (uint64)mover; i++)
		{
			int body = (int)(staticNeighbors[i] & 0xFFFFFFFF);
			if (StaticTileCovers(body, tileShape, point))
				return true;
		}
		return false;
	}

	private bool StaticTileCovers(int body, int tileShape, Vector2D point, int moverShape = -1)
	{
		ConvexProxy proxy = default;
		for (int shape = shapes.GetFirstShapeIndex(body); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
		{
			var meta = ref shapes.metas[shape];
			if (shape == tileShape || meta.isSensor || (meta.type != .Box && meta.type != .Polygon))
				continue;
			if (moverShape >= 0 && !meta.filter.Normalized.ShouldCollide(shapes.metas[moverShape].filter.Normalized))
				continue;
			BuildShapeProxy(shape, 0, point, ref proxy, let front);
			bool inside = true;
			for (int face = 0; face < proxy.count && inside; face++)
				inside = Vector2D.Dot(FaceNormal(ref proxy, face), -proxy.points[face]) <= proxy.radius;
			if (inside)
				return true;
		}
		return false;
	}

	private bool CcdTileFaceCovered(int mover, int moverShape, int tile, Vector2D point)
	{
		treeBroadphase.QueryAABB(.(point, point), ccdTileCandidates);
		for (int body in ccdTileCandidates)
		{
			if (storage.flags[body].HasFlag(.IsStatic) && !joints.SuppressesContact(mover, body)
				&& StaticTileCovers(body, tile, point, moverShape))
				return true;
		}
		return false;
	}

	// A contact against a static tile whose normal leans into a covered face is
	// rebuilt against the best exposed face. False when nothing is left of it.
	private bool RemoveInternalEdge(ref ContactManifold manifold, bool continuous = false)
	{
		int indexA;
		int indexB;
		if (!storage.TryGetIndex(manifold.bodyA, out indexA))
			return true;
		if (!storage.TryGetIndex(manifold.bodyB, out indexB))
			return true;
		bool tileIsB = storage.flags[indexB].HasFlag(.IsStatic);
		if (!tileIsB && !storage.flags[indexA].HasFlag(.IsStatic))
			return true;
		int tile = tileIsB ? manifold.shapeB : manifold.shapeA;
		int other = tileIsB ? manifold.shapeA : manifold.shapeB;
		int mover = tileIsB ? indexA : indexB;
		ShapeMeta tileMeta = shapes.metas[tile];
		ShapeMeta otherMeta = shapes.metas[other];
		if ((tileMeta.type != .Box && tileMeta.type != .Polygon) || otherMeta.type == .Chain)
			return true;

		Vector2D normal = tileIsB ? manifold.normal : -manifold.normal;
		Vector2D origin = storage.positions[mover];
		ConvexProxy face = default;
		Vector2D front;
		BuildShapeProxy(tile, 0, origin, ref face, out front);

		uint64 covered = 0;
		bool leansIn = false;
		for (int i = 0; i < face.count; i++)
		{
			Vector2D outward = FaceNormal(ref face, i);
			Vector2D middle = (face.points[i] + face.points[(i + 1) % face.count]) * 0.5f;
			Vector2D probe = origin + middle + outward * (face.radius + PhysicsSettings.LinearSlop * 2.0f);
			if (continuous ? !CcdTileFaceCovered(mover, other, tile, probe) : !IsCovered(mover, tile, probe))
				continue;
			covered |= 1UL << i;
			leansIn |= Vector2D.Dot(outward, normal) > 0.01f;
		}
		if (!leansIn)
			return true;

		ConvexProxy proxy = default;
		BuildShapeProxy(other, 0, origin, ref proxy, out front);
		int best = -1;
		float bestSeparation = -float.MaxValue;
		BestFace(ref face, ref proxy, ref best, ref bestSeparation, covered);
		if (best < 0)
			return false;

		Vector2D exposed = FaceNormal(ref face, best);
		ClipToFace(ref face, best, exposed, ref proxy, solverTunables.speculativeDistance, origin, ref manifold);
		manifold.normal = tileIsB ? exposed : -exposed;
		return manifold.pointCount > 0;
	}
}
