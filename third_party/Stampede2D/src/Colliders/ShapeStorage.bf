using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Globals;

namespace Stampede2D.Colliders;

// Per-shape metadata shared by every typed pool. Shapes of one body form an
// intrusive singly linked list (firstShapeIndices[bodyIndex] -> nextShapeIndex)
// so a body with several collider pieces costs no per-body allocation.
[System.Reflect(.NonStaticFields)]
public struct ShapeMeta
{
	public ColliderType type;
	public CollisionFilter filter;
	public float restitution;
	public float friction;
	public int bodyIndex;
	public int nextShapeIndex;
	public int poolIndex;
	public uint32 generation;
	public bool active;
	public bool isSensor;
	public CombineRule frictionCombine;
	public CombineRule restitutionCombine;

	// Mass per unit area. A body in Density mass mode derives its total mass from
	// the sum of area * density; an explicit-mass body uses density only to weigh
	// each shape's share of that mass. Zero makes a shape massless.
	public float density;

	// Stable 0-based per-body collider index (never reused until the body dies)
	// and the collider-local angle the geometry was authored with. The rotation
	// is already baked into the stored shape (box becomes a polygon), so it is
	// metadata for queries and snapshots, not applied again at runtime.
	public int colliderIndex;
	public float localRotation;

	// Contact force events: opt-in, and the total force (N) that must be exceeded.
	public bool reportContacts;
	public float forceThreshold;

	// One-way: solid face direction in the collider frame (zero = off) and the
	// cosine of the accepted arc. Conveyor: surface speed along the tangent.
	public Vector2D oneWayDirection;
	public float oneWayCos;
	public float surfaceSpeed;
	// Region effect; acts only while the shape is a sensor.
	public Effector2D effector;
}

// Structure of Arrays storage for every collider shape in the world. Each shape
// type owns a packed typed pool, while ShapeMeta indexes stay stable for ShapeId
// handles and carry the generation used to invalidate removed shapes.
public class ShapeStorage
{
	public List<CircleShape> circles = new .() ~ delete _;
	public List<BoxShape> boxes = new .() ~ delete _;
	public List<CapsuleShape> capsules = new .() ~ delete _;
	public List<PolygonShape> polygons = new .() ~ delete _;
	public List<SegmentShape> segments = new .() ~ delete _;
	public List<ChainShape> chains = new .() ~ delete _;
	public List<ShapeMeta> metas = new .() ~ delete _;
	// Metas whose effector type is not None, so the step skips its effector scan when zero.
	public int effectorCount;

	public void RecountEffectors()
	{
		effectorCount = 0;
		for (let meta in metas)
			if (meta.effector.type != .None)
				effectorCount++;
	}

	// Set whenever a shape is added or removed; the query tree clears it on sync.
	public bool geometryChanged = true;

	// Head of each body's shape list, indexed by body slot.
	public List<int> firstShapeIndices = new .() ~ delete _;

	// Next collider index to hand out per body; reset when the body's shapes are
	// all removed (body destruction or legacy Set*Shape replacement).
	public List<int> nextColliderIndices = new .() ~ delete _;

	// Shared vertex pool used by chain shapes (segments are addressed as a range
	// inside this list). Free ranges are coalesced lazily by first-fit reuse.
	public List<Vector2D> chainVertices = new .() ~ delete _;

	public List<int> freeMetas = new .() ~ delete _;
	// World-scoped never-reused collider token per meta slot (valid while active).
	public List<uint32> tokens = new .() ~ delete _;
	public List<int> freeCircles = new .() ~ delete _;
	public List<int> freeBoxes = new .() ~ delete _;
	public List<int> freeCapsules = new .() ~ delete _;
	public List<int> freePolygons = new .() ~ delete _;
	public List<int> freeSegments = new .() ~ delete _;
	public List<int> freeChains = new .() ~ delete _;
	public List<int> freeChainStarts = new .() ~ delete _;
	public List<int> freeChainCounts = new .() ~ delete _;

	public void EnsureBodyCapacity(int bodyCount)
	{
		while (firstShapeIndices.Count < bodyCount)
			firstShapeIndices.Add(-1);
		while (nextColliderIndices.Count < bodyCount)
			nextColliderIndices.Add(0);
	}

	// ShapeId of the body's collider with the given stable index, or Invalid when
	// the index was never used or its collider has been removed (vacant).
	public ShapeId FindCollider(int bodyIndex, int colliderIndex)
	{
		for (int s = GetFirstShapeIndex(bodyIndex); s >= 0; s = metas[s].nextShapeIndex)
		{
			if (metas[s].colliderIndex == colliderIndex)
				return .((uint32)s, metas[s].generation);
		}
		return ShapeId.Invalid;
	}

	public bool IsShapeValid(ShapeId id)
	{
		int metaIndex;
		return TryGetMeta(id, out metaIndex);
	}

	public bool TryGetMeta(ShapeId id, out int metaIndex)
	{
		metaIndex = (int)id.index;
		if (!id.IsValid || metaIndex < 0 || metaIndex >= metas.Count)
			return false;
		if (!metas[metaIndex].active || metas[metaIndex].generation != id.generation)
			return false;
		return true;
	}

	[Inline]
	public int GetFirstShapeIndex(int bodyIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= firstShapeIndices.Count)
			return -1;
		return firstShapeIndices[bodyIndex];
	}

	public int GetNextShapeIndex(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return -1;
		return metas[shapeIndex].nextShapeIndex;
	}

	public ColliderType GetShapeType(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count || !metas[shapeIndex].active)
			return .None;
		return metas[shapeIndex].type;
	}

	public ColliderType GetFirstShapeType(int bodyIndex)
	{
		return GetShapeType(GetFirstShapeIndex(bodyIndex));
	}

	public ShapeId AddCircle(int bodyIndex, CircleShape shape, CollisionFilter filter, float density = 1.0f)
	{
		int metaIndex = AllocateMeta(.Circle, bodyIndex, filter, shape.restitution, shape.friction, density);

		int poolIndex;
		if (freeCircles.Count > 0)
			poolIndex = freeCircles.PopBack();
		else
			poolIndex = circles.Count;

		while (circles.Count <= poolIndex)
			circles.Add(CircleShape(0.0f));

		circles[poolIndex] = shape;
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	public ShapeId AddBox(int bodyIndex, BoxShape shape, CollisionFilter filter, float density = 1.0f)
	{
		int metaIndex = AllocateMeta(.Box, bodyIndex, filter, shape.restitution, shape.friction, density);

		int poolIndex;
		if (freeBoxes.Count > 0)
			poolIndex = freeBoxes.PopBack();
		else
			poolIndex = boxes.Count;

		while (boxes.Count <= poolIndex)
			boxes.Add(BoxShape(0.0f, 0.0f));

		boxes[poolIndex] = shape;
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	public ShapeId AddCapsule(int bodyIndex, CapsuleShape shape, CollisionFilter filter, float density = 1.0f)
	{
		int metaIndex = AllocateMeta(.Capsule, bodyIndex, filter, shape.restitution, shape.friction, density);

		int poolIndex;
		if (freeCapsules.Count > 0)
			poolIndex = freeCapsules.PopBack();
		else
			poolIndex = capsules.Count;

		while (capsules.Count <= poolIndex)
			capsules.Add(CapsuleShape());

		capsules[poolIndex] = shape;
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	// The caller is expected to pass a shape produced by PolygonShape.TryCreate;
	// the pool never validates or rewinds vertices itself.
	public ShapeId AddPolygon(int bodyIndex, PolygonShape shape, CollisionFilter filter, float density = 1.0f)
		=> AddPolygonWithToken(bodyIndex, shape, filter, density, 0);

	private ShapeId AddPolygonWithToken(int bodyIndex, PolygonShape shape, CollisionFilter filter, float density, uint32 reservedToken)
	{
		int metaIndex = AllocateMeta(.Polygon, bodyIndex, filter, shape.restitution, shape.friction, density, reservedToken);

		int poolIndex;
		if (freePolygons.Count > 0)
			poolIndex = freePolygons.PopBack();
		else
			poolIndex = polygons.Count;

		while (polygons.Count <= poolIndex)
			polygons.Add(PolygonShape());

		polygons[poolIndex] = shape;
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	public ShapeId AddSegment(int bodyIndex, SegmentShape shape, CollisionFilter filter, float density = 1.0f)
	{
		int metaIndex = AllocateMeta(.Segment, bodyIndex, filter, shape.restitution, shape.friction, density);

		int poolIndex;
		if (freeSegments.Count > 0)
			poolIndex = freeSegments.PopBack();
		else
			poolIndex = segments.Count;

		while (segments.Count <= poolIndex)
			segments.Add(SegmentShape());

		segments[poolIndex] = shape;
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	// Copies the polyline into the shared vertex pool. The shape keeps a
	// reference to the pool List plus its [start, start + count) range.
	public ShapeId AddChain(int bodyIndex, Span<Vector2D> vertexValues, bool loop, float restitution, float friction, CollisionFilter filter, float density = 1.0f, bool isTwoSided = false)
	{
		if (vertexValues.Length < 2)
			return ShapeId.Invalid;

		int start = AllocateChainVertices(vertexValues);
		if (start < 0)
			return ShapeId.Invalid;

		int metaIndex = AllocateMeta(.Chain, bodyIndex, filter, restitution, friction, density);

		int poolIndex;
		if (freeChains.Count > 0)
			poolIndex = freeChains.PopBack();
		else
			poolIndex = chains.Count;

		while (chains.Count <= poolIndex)
			chains.Add(ChainShape());

		chains[poolIndex] = .(chainVertices, start, vertexValues.Length, loop, restitution, friction, isTwoSided);
		metas[metaIndex].poolIndex = poolIndex;
		LinkShape(bodyIndex, metaIndex);
		return .((uint32)metaIndex, metas[metaIndex].generation);
	}

	public bool RemoveShape(ShapeId id)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;
		FreeSlot(metaIndex);
		return true;
	}

	public void RemoveShapesOfBody(int bodyIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= firstShapeIndices.Count)
			return;

		int shapeIndex = firstShapeIndices[bodyIndex];
		firstShapeIndices[bodyIndex] = -1;
		nextColliderIndices[bodyIndex] = 0;

		while (shapeIndex >= 0)
		{
			int next = metas[shapeIndex].nextShapeIndex;
			FreeSlot(shapeIndex);
			shapeIndex = next;
		}
	}

	public int GetShapeCount(int bodyIndex)
	{
		int count = 0;
		for (int shapeIndex = GetFirstShapeIndex(bodyIndex); shapeIndex >= 0; shapeIndex = GetNextShapeIndex(shapeIndex))
			count++;
		return count;
	}

	// Sensor shapes produce overlap events but never an impulse response.
	public bool SetSensor(ShapeId id, bool isSensor)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;

		metas[metaIndex].isSensor = isSensor;
		return true;
	}

	// Live material/filter setters. Each validates, returns false for a stale
	// handle or invalid value, and reports through `changed` whether anything
	// actually differed (callers wake the body only on a real change).
	public bool SetFriction(ShapeId id, float value, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex) || !(value >= 0.0f && value < float.MaxValue))
			return false;
		changed = metas[metaIndex].friction != value;
		metas[metaIndex].friction = value;
		return true;
	}

	public bool SetRestitution(ShapeId id, float value, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex) || !(value >= 0.0f && value < float.MaxValue))
			return false;
		changed = metas[metaIndex].restitution != value;
		metas[metaIndex].restitution = value;
		return true;
	}

	public bool SetFilter(ShapeId id, CollisionFilter filter, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;
		CollisionFilter normalized = filter.Normalized;
		var old = ref metas[metaIndex].filter;
		changed = old.categoryBits != normalized.categoryBits || old.maskBits != normalized.maskBits || old.groupIndex != normalized.groupIndex;
		old = normalized;
		return true;
	}

	public bool SetSensor(ShapeId id, bool isSensor, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;
		changed = metas[metaIndex].isSensor != isSensor;
		metas[metaIndex].isSensor = isSensor;
		return true;
	}

	public bool SetFrictionCombine(ShapeId id, CombineRule rule, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex) || (uint8)rule > (uint8)CombineRule.Maximum)
			return false;
		changed = metas[metaIndex].frictionCombine != rule;
		metas[metaIndex].frictionCombine = rule;
		return true;
	}

	public bool SetRestitutionCombine(ShapeId id, CombineRule rule, out bool changed)
	{
		changed = false;
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex) || (uint8)rule > (uint8)CombineRule.Maximum)
			return false;
		changed = metas[metaIndex].restitutionCombine != rule;
		metas[metaIndex].restitutionCombine = rule;
		return true;
	}

	public bool IsSensor(ShapeId id)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;
		return metas[metaIndex].isSensor;
	}

	// Per-shape mass density (mass per square meter). Negative values are clamped
	// to zero, which makes the shape contribute no mass.
	public bool SetDensity(ShapeId id, float density)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
			return false;

		metas[metaIndex].density = density > 0.0f ? density : 0.0f;
		return true;
	}

	public bool TryGetDensity(ShapeId id, out float density)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			density = 1.0f;
			return false;
		}
		density = metas[metaIndex].density;
		return true;
	}

	public float GetShapeDensity(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count || !metas[shapeIndex].active)
			return 1.0f;
		return metas[shapeIndex].density;
	}

	// area * density: the shape's share of the body mass. For an explicit-mass
	// body this is only a distribution weight; for a Density-mode body it is the
	// shape's mass itself.
	public float GetShapeMassWeight(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count || !metas[shapeIndex].active)
			return 0.0f;
		return GetShapeArea(shapeIndex) * metas[shapeIndex].density;
	}

	// Body-level sensor state used by the narrowphase: a pair is a sensor pair
	// when either body's primary shape is a sensor, matching how body-level
	// collision filters are derived.
	public bool IsFirstShapeSensor(int bodyIndex)
	{
		int shapeIndex = GetFirstShapeIndex(bodyIndex);
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		return metas[shapeIndex].active && metas[shapeIndex].isSensor;
	}

	public bool TryGetCircleAt(int shapeIndex, out CircleShape shape)
	{
		shape = CircleShape(0.0f);
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Circle)
			return false;
		shape = circles[meta.poolIndex];
		return true;
	}

	public bool TryGetBoxAt(int shapeIndex, out BoxShape shape)
	{
		shape = BoxShape(0.0f, 0.0f);
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Box)
			return false;
		shape = boxes[meta.poolIndex];
		return true;
	}

	public bool TryGetCapsuleAt(int shapeIndex, out CapsuleShape shape)
	{
		shape = CapsuleShape();
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Capsule)
			return false;
		shape = capsules[meta.poolIndex];
		return true;
	}

	public bool TryGetPolygonAt(int shapeIndex, out PolygonShape shape)
	{
		shape = PolygonShape();
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Polygon)
			return false;
		shape = polygons[meta.poolIndex];
		return true;
	}

	public bool TryGetSegmentAt(int shapeIndex, out SegmentShape shape)
	{
		shape = SegmentShape();
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Segment)
			return false;
		shape = segments[meta.poolIndex];
		return true;
	}

	public bool TryGetChainAt(int shapeIndex, out ChainShape shape)
	{
		shape = ChainShape();
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return false;
		var meta = ref metas[shapeIndex];
		if (!meta.active || meta.type != .Chain)
			return false;
		shape = chains[meta.poolIndex];
		return true;
	}

	public bool TryGetCircle(ShapeId id, out CircleShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = CircleShape(0.0f);
			return false;
		}
		return TryGetCircleAt(metaIndex, out shape);
	}

	public bool TryGetBox(ShapeId id, out BoxShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = BoxShape(0.0f, 0.0f);
			return false;
		}
		return TryGetBoxAt(metaIndex, out shape);
	}

	public bool TryGetCapsule(ShapeId id, out CapsuleShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = CapsuleShape();
			return false;
		}
		return TryGetCapsuleAt(metaIndex, out shape);
	}

	public bool TryGetPolygon(ShapeId id, out PolygonShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = PolygonShape();
			return false;
		}
		return TryGetPolygonAt(metaIndex, out shape);
	}

	public bool TryGetSegment(ShapeId id, out SegmentShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = SegmentShape();
			return false;
		}
		return TryGetSegmentAt(metaIndex, out shape);
	}

	public bool TryGetChain(ShapeId id, out ChainShape shape)
	{
		int metaIndex;
		if (!TryGetMeta(id, out metaIndex))
		{
			shape = ChainShape();
			return false;
		}
		return TryGetChainAt(metaIndex, out shape);
	}

	// Area of the shape in square meters; unknown/not-yet-implemented types
	// contribute no mass.
	public float GetShapeArea(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return 0.0f;

		var meta = ref metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle:
			{
				CircleShape circle = circles[meta.poolIndex];
				return PhysicsMath.Pi * circle.radius * circle.radius;
			}
		case .Box:
			{
				BoxShape boxShape = boxes[meta.poolIndex];
				return boxShape.Width * boxShape.Height;
			}
		case .Capsule:
			return capsules[meta.poolIndex].ComputeArea();
		case .Polygon:
			return polygons[meta.poolIndex].ComputeArea();
		case .Segment:
			return segments[meta.poolIndex].ComputeArea();
		case .Chain:
			return chains[meta.poolIndex].ComputeArea();
		default:
			return 0.0f;
		}
	}

	// Body-local centroid of the shape (offsets are stored unrotated).
	public Vector2D GetShapeCentroid(int shapeIndex)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return .Zero;

		var meta = ref metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle: return circles[meta.poolIndex].offset;
		case .Box: return boxes[meta.poolIndex].offset;
		case .Capsule: return capsules[meta.poolIndex].ComputeCentroid();
		case .Polygon: return polygons[meta.poolIndex].ComputeCentroid();
		case .Segment: return segments[meta.poolIndex].ComputeCentroid();
		case .Chain: return chains[meta.poolIndex].ComputeCentroid();
		default: return .Zero;
		}
	}

	// Inertia about the shape's own centroid for the given shape mass.
	public float GetShapeInertia(int shapeIndex, float shapeMass)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
			return 0.0f;

		var meta = ref metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle: return circles[meta.poolIndex].ComputeInertia(shapeMass);
		case .Box: return boxes[meta.poolIndex].ComputeInertia(shapeMass);
		case .Capsule: return capsules[meta.poolIndex].ComputeInertia(shapeMass);
		case .Polygon: return polygons[meta.poolIndex].ComputeInertia(shapeMass);
		case .Segment: return segments[meta.poolIndex].ComputeInertia(shapeMass);
		case .Chain: return chains[meta.poolIndex].ComputeInertia(shapeMass);
		default: return 0.0f;
		}
	}

	public bool TryComputeShapeAABB(int shapeIndex, Vector2D bodyPosition, float bodyRotation, out AABB aabb)
	{
		if (shapeIndex < 0 || shapeIndex >= metas.Count)
		{
			aabb = .(bodyPosition, bodyPosition);
			return false;
		}

		var meta = ref metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle:
			aabb = circles[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		case .Box:
			aabb = boxes[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		case .Capsule:
			aabb = capsules[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		case .Polygon:
			aabb = polygons[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		case .Segment:
			aabb = segments[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		case .Chain:
			aabb = chains[meta.poolIndex].ComputeAABB(bodyPosition, bodyRotation);
			return true;
		default:
			aabb = .(bodyPosition, bodyPosition);
			return true;
		}
	}

	public int AllocateChainVertices(Span<Vector2D> values)
	{
		int count = values.Length;
		if (count <= 0)
			return -1;

		for (int i = 0; i < freeChainStarts.Count; i++)
		{
			if (freeChainCounts[i] < count)
				continue;

			int start = freeChainStarts[i];
			int remaining = freeChainCounts[i] - count;
			if (remaining > 0)
			{
				freeChainStarts[i] = start + count;
				freeChainCounts[i] = remaining;
			}
			else
			{
				freeChainStarts.RemoveAt(i);
				freeChainCounts.RemoveAt(i);
			}

			for (int v = 0; v < count; v++)
				chainVertices[start + v] = values[v];
			return start;
		}

		int newStart = chainVertices.Count;
		for (int v = 0; v < count; v++)
			chainVertices.Add(values[v]);
		return newStart;
	}

	public void FreeChainVertices(int start, int count)
	{
		if (start < 0 || count <= 0)
			return;
		freeChainStarts.Add(start);
		freeChainCounts.Add(count);
	}

	public Vector2D GetChainVertex(int start, int offset)
	{
		int index = start + offset;
		if (start < 0 || index < 0 || index >= chainVertices.Count)
			return .Zero;
		return chainVertices[index];
	}

	private int AllocateMeta(ColliderType type, int bodyIndex, CollisionFilter filter, float restitution, float friction, float density, uint32 reservedToken = 0)
	{
		int metaIndex;
		if (freeMetas.Count > 0)
			metaIndex = freeMetas.PopBack();
		else
			metaIndex = metas.Count;

		while (metas.Count <= metaIndex)
			metas.Add(ShapeMeta());
		while (tokens.Count < metas.Count)
			tokens.Add(0);
		tokens[metaIndex] = reservedToken != 0 ? reservedToken : TokenSource.Next();

		geometryChanged = true;

		var meta = ref metas[metaIndex];
		meta.type = type;
		meta.filter = filter.IsUnset ? CollisionFilter.Default : filter;
		meta.restitution = restitution;
		meta.friction = friction;
		meta.bodyIndex = bodyIndex;
		meta.nextShapeIndex = -1;
		meta.poolIndex = -1;
		meta.active = true;
		meta.isSensor = false;
		meta.reportContacts = false;
		meta.forceThreshold = 0.0f;
		meta.oneWayDirection = .Zero;
		meta.oneWayCos = 0.0f;
		meta.surfaceSpeed = 0.0f;
		if (meta.effector.type != .None)
			effectorCount--;
		meta.effector = .();
		meta.frictionCombine = .Average;
		meta.restitutionCombine = .Average;
		meta.density = density > 0.0f ? density : 0.0f;
		meta.generation++;
		if (meta.generation == 0)
			meta.generation = 1;
		return metaIndex;
	}

	// Appends to the body's list so the first shape added stays the primary
	// shape used by the legacy single-shape narrowphase.
	private void LinkShape(int bodyIndex, int metaIndex)
	{
		EnsureBodyCapacity(bodyIndex + 1);
		metas[metaIndex].bodyIndex = bodyIndex;
		metas[metaIndex].nextShapeIndex = -1;
		metas[metaIndex].colliderIndex = nextColliderIndices[bodyIndex]++;
		metas[metaIndex].localRotation = 0.0f;

		if (firstShapeIndices[bodyIndex] < 0)
		{
			firstShapeIndices[bodyIndex] = metaIndex;
			return;
		}

		int current = firstShapeIndices[bodyIndex];
		while (metas[current].nextShapeIndex >= 0)
			current = metas[current].nextShapeIndex;
		metas[current].nextShapeIndex = metaIndex;
	}

	private void UnlinkShape(int bodyIndex, int metaIndex)
	{
		if (bodyIndex < 0 || bodyIndex >= firstShapeIndices.Count)
			return;

		if (firstShapeIndices[bodyIndex] == metaIndex)
		{
			firstShapeIndices[bodyIndex] = metas[metaIndex].nextShapeIndex;
			return;
		}

		int current = firstShapeIndices[bodyIndex];
		while (current >= 0)
		{
			int next = metas[current].nextShapeIndex;
			if (next == metaIndex)
			{
				metas[current].nextShapeIndex = metas[metaIndex].nextShapeIndex;
				return;
			}
			current = next;
		}
	}

	private void FreeSlot(int metaIndex)
	{
		var meta = ref metas[metaIndex];
		UnlinkShape(meta.bodyIndex, metaIndex);
		geometryChanged = true;

		switch (meta.type)
		{
		case .Circle: freeCircles.Add(meta.poolIndex);
		case .Box: freeBoxes.Add(meta.poolIndex);
		case .Capsule: freeCapsules.Add(meta.poolIndex);
		case .Polygon: freePolygons.Add(meta.poolIndex);
		case .Segment: freeSegments.Add(meta.poolIndex);
		case .Chain:
			{
				ChainShape chain = chains[meta.poolIndex];
				if (chain.start >= 0)
					FreeChainVertices(chain.start, chain.count);
				freeChains.Add(meta.poolIndex);
			}
		default: break;
		}

		meta.type = .None;
		meta.active = false;
		meta.isSensor = false;
		meta.reportContacts = false;
		meta.forceThreshold = 0.0f;
		meta.oneWayDirection = .Zero;
		meta.oneWayCos = 0.0f;
		meta.surfaceSpeed = 0.0f;
		if (meta.effector.type != .None)
			effectorCount--;
		meta.effector = .();
		meta.density = 1.0f;
		meta.bodyIndex = -1;
		meta.nextShapeIndex = -1;
		meta.poolIndex = -1;
		meta.generation++;
		if (meta.generation == 0)
			meta.generation = 1;

		freeMetas.Add(metaIndex);
	}
}
