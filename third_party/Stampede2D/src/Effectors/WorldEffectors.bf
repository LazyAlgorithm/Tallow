using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// Effector regions, applied serially before velocity integration on every
// substep: bodies in slot order, regions in collider slot order. Only awake,
// untargeted dynamic bodies with a solid collider are affected. Force, radial and
// gravity regions test the body position; fluids clip each solid collider.
// shortcut: every region tests every body; use the broadphase if regions number
// in the hundreds.
// shortcut: sleepers are not woken by a region that moves or is removed.
extension PhysicsWorld
{
	private const int OutlineSegments = 24;
	// Clipping a convex outline against another adds at most one vertex per edge.
	private const int ClipCapacity = PolygonShape.MaxVertices * 2 + 4;

	private List<int> effectorShapes = new .() ~ delete _;
	// What effectors added to each body's velocity this substep (not state).
	private List<Vector2D> effectorDeltas = new .() ~ delete _;

	// Attaches an effector to a Circle, Box, Capsule or Polygon collider, which
	// must also be a sensor to act. A default Effector2D removes it.
	// Fluid surfaces are horizontal: buoyancy assumes gravity along y.
	public bool SetShapeEffector(ShapeId shapeId, Effector2D effector)
	{
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex))
				return CheckShapeSetting(false, shapeId);
			var meta = ref shapes.metas[metaIndex];
			if (effector.type != .None)
			{
				if (meta.type != .Circle && meta.type != .Box && meta.type != .Capsule && meta.type != .Polygon)
					return CheckShapeSetting(false, shapeId);
				// Written so that NaN fails.
				if (!(effector.vector.LengthSquared < float.MaxValue && Math.Abs(effector.strength) < float.MaxValue
					&& effector.linearDrag >= 0.0f && effector.linearDrag < float.MaxValue
					&& effector.angularDrag >= 0.0f && effector.angularDrag < float.MaxValue
					&& effector.distance >= 0.0f && effector.distance < float.MaxValue
					&& effector.surfaceLevel <= float.MaxValue && effector.surfaceLevel >= float.MinValue))
					return CheckShapeSetting(false, shapeId);
				if (effector.type == .Fluid && !(effector.strength >= 0.0f))
					return CheckShapeSetting(false, shapeId);
				if (effector.type == .Radial && effector.falloff != .Constant && !(effector.distance > 0.0f))
					return CheckShapeSetting(false, shapeId);
			}
			shapes.effectorCount += (effector.type != .None ? 1 : 0) - (meta.effector.type != .None ? 1 : 0);
			meta.effector = effector;
			WakeAround(meta.bodyIndex);
			return true;
		}
	}

	public bool TryGetShapeEffector(ShapeId shapeId, out Effector2D effector)
	{
		effector = .();
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex) || shapes.metas[metaIndex].effector.type == .None)
				return false;
			effector = shapes.metas[metaIndex].effector;
			return true;
		}
	}

	// Which effector layers act on the body (all by default). Wakes it.
	public bool SetBodyEffectorMask(BodyId id, uint32 mask)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!storage.TryGetIndex(id, out index))
				return CheckBodySetting(false, id);
			storage.extras[index].ignoredEffectors = ~mask;
			storage.WakeBody(index);
			return true;
		}
	}

	public bool TryGetBodyEffectorMask(BodyId id, out uint32 mask)
	{
		mask = 0;
		using (syncMonitor.Enter())
		{
			int index;
			if (!storage.TryGetIndex(id, out index))
				return false;
			mask = ~storage.extras[index].ignoredEffectors;
			return true;
		}
	}

	private void ApplyEffectors(float h)
	{
		effectorShapes.Clear();
		effectorDeltas.Clear();
		if (shapes.effectorCount == 0)
			return;
		for (int i = 0; i < shapes.metas.Count; i++)
		{
			var meta = ref shapes.metas[i];
			if (meta.active && meta.isSensor && meta.effector.type != .None)
				effectorShapes.Add(i);
		}
		if (effectorShapes.IsEmpty)
			return;

		int count = storage.generations.Count;
		effectorDeltas.Resize(count);
		for (int index = 0; index < count; index++)
		{
			effectorDeltas[index] = .Zero;
			if (!storage.active[index] || storage.motions[index] != .Dynamic || storage.hasTargets[index]
				|| (storage.flags[index] & (.IsStatic | .IsSleeping | .OutOfWorld)) != 0)
				continue;

			Vector2D before = storage.velocities[index];
			ApplyEffectorsTo(index, h);
			effectorDeltas[index] = storage.velocities[index] - before;
		}
	}

	private void ApplyEffectorsTo(int index, float h)
	{
		uint32 accepted = ~storage.extras[index].ignoredEffectors;
		AABB bounds = storage.ComputeAABB(index);
		Vector2D position = storage.Com(index);
		Vector2D gravityOverride = worldGravity;
		// Velocity added by forces so far. Drag ignores it, as it does this
		// substep's gravity, so resting and terminal states come out exact.
		Vector2D pushed = .Zero;
		float spun = 0.0f;

		for (int regionIndex in effectorShapes)
		{
			var meta = ref shapes.metas[regionIndex];
			Effector2D effector = meta.effector;
			if (meta.bodyIndex == index || (effector.layers & accepted) == 0)
				continue;

			ConvexProxy region = default;
			Vector2D front;
			BuildShapeProxy(regionIndex, 0, .Zero, ref region, out front);
			Vector2D low = region.points[0];
			Vector2D high = low;
			for (int i = 1; i < region.count; i++)
			{
				low = Vector2D.Min(low, region.points[i]);
				high = .(Math.Max(high.x, region.points[i].x), Math.Max(high.y, region.points[i].y));
			}
			if (bounds.max.x < low.x - region.radius || bounds.min.x > high.x + region.radius
				|| bounds.max.y < low.y - region.radius || bounds.min.y > high.y + region.radius)
				continue;

			bool fluid = effector.type == .Fluid;
			// Eligible particle-fluid boundaries receive their reaction from particles.
			if (fluid && fluids != null && fluids.ReplacesBuoyancy(index))
				continue;
			bool touched = false;
			for (int shapeIndex = shapes.GetFirstShapeIndex(index); shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
			{
				var other = ref shapes.metas[shapeIndex];
				if (other.isSensor || !meta.filter.ShouldCollide(other.filter))
					continue;
				touched = true;
				if (!fluid)
					break;
				if (other.type != .Segment && other.type != .Chain)
					ApplyFluid(index, shapeIndex, effector, &region, h, ref pushed, ref spun);
			}
			if (!touched || fluid)
				continue;

			ConvexProxy point = default;
			point.Add(position);
			if (ConvexDistance.Compute(&point, .Zero, &region).distance > 0.0f)
				continue;

			switch (effector.type)
			{
			case .Force:
				Vector2D wind = effector.vector * (storage.invMasses[index] * h);
				storage.velocities[index] += wind;
				pushed += wind;
			case .Radial:
				Vector2D centre = storage.positions[meta.bodyIndex]
					+ shapes.GetShapeCentroid(regionIndex).Rotate(storage.rotations[meta.bodyIndex]);
				Vector2D toCentre = centre - position;
				float d = toCentre.Length;
				if (d <= PhysicsSettings.LinearSlop)
					break;
				float scale = 1.0f;
				if (effector.falloff == .Linear)
					scale = Math.Max(0.0f, 1.0f - d / effector.distance);
				else if (effector.falloff != .Constant)
				{
					scale = effector.distance / Math.Max(d, effector.distance);
					if (effector.falloff == .InverseSquare)
						scale *= scale;
				}
				float inverseMass = effector.massIndependent ? 1.0f : storage.invMasses[index];
				Vector2D pull = toCentre * (effector.strength * scale * inverseMass * h / d);
				storage.velocities[index] += pull;
				pushed += pull;
			case .Gravity:
				// The last region in order wins.
				gravityOverride = effector.vector;
			default:
			}
		}

		storage.velocities[index] += (gravityOverride - worldGravity) * (storage.gravityScales[index] * h);
	}

	// Buoyancy and drag on the part of one collider inside the region and below
	// the surface. Rounded polygon corners are ignored, and
	// overlapping colliders of one body each count their shared area.
	private void ApplyFluid(int index, int shapeIndex, Effector2D effector, ConvexProxy* region, float h,
		ref Vector2D pushed, ref float spun)
	{
		Vector2D origin = storage.positions[index];
		ConvexProxy proxy = default;
		Vector2D front;
		BuildShapeProxy(shapeIndex, 0, origin, ref proxy, out front);

		Vector2D[ClipCapacity] clipped = default;
		Vector2D[ClipCapacity] scratch = default;
		Vector2D[PolygonShape.MaxVertices] edges = default;
		int count = Outline(&proxy, &clipped[0]);

		// The region outline, made relative to the body like the subject.
		int edgeCount = Outline(region, &edges[0]);
		for (int i = 0; i < edgeCount; i++)
			edges[i] -= origin;

		for (int i = 0; i < edgeCount && count > 0; i++)
		{
			Vector2D a = edges[i];
			Vector2D edge = edges[(i + 1) % edgeCount] - a;
			Vector2D outward = .(edge.y, -edge.x);
			count = ClipPlane(&clipped[0], count, outward, Vector2D.Dot(outward, a), &scratch[0]);
			Internal.MemCpy(&clipped[0], &scratch[0], count * sizeof(Vector2D));
		}
		float up = worldGravity.y > 0.0f ? -1.0f : 1.0f;
		if (effector.surfaceLevel < float.MaxValue && count > 0)
		{
			count = ClipPlane(&clipped[0], count, .(0.0f, up), (effector.surfaceLevel - origin.y) * up, &scratch[0]);
			Internal.MemCpy(&clipped[0], &scratch[0], count * sizeof(Vector2D));
		}
		if (count < 3)
			return;

		float twiceArea = 0.0f;
		Vector2D weighted = .Zero;
		Vector2D first = clipped[0];
		for (int i = 1; i + 1 < count; i++)
		{
			Vector2D b = clipped[i] - first;
			Vector2D c = clipped[i + 1] - first;
			float cross = Vector2D.Cross(b, c);
			twiceArea += cross;
			weighted += (b + c) * cross;
		}
		float area = twiceArea * 0.5f;
		if (area <= PhysicsMath.Epsilon)
			return;
		// Submerged centroid, relative to the centre of mass.
		Vector2D lever = first + weighted * (1.0f / (3.0f * twiceArea)) - storage.ComOffset(index);

		float invMass = storage.invMasses[index];
		float invInertia = storage.invInertias[index];

		Vector2D buoyancy = worldGravity * (-effector.strength * area * h);
		float torque = Vector2D.Cross(lever, buoyancy);
		storage.velocities[index] += buoyancy * invMass;
		storage.angularVelocities[index] += torque * invInertia;
		pushed += buoyancy * invMass;
		spun += torque * invInertia;

		// Explicit drag, capped so one substep never reverses the relative motion.
		if (effector.linearDrag > 0.0f)
		{
			Vector2D relative = storage.velocities[index] - pushed
				+ Vector2D.Cross(storage.angularVelocities[index] - spun, lever) - effector.vector;
			float response = invMass + lever.LengthSquared * invInertia;
			Vector2D impulse = relative * -Math.Min(effector.linearDrag * area * h, 1.0f / response);
			storage.velocities[index] += impulse * invMass;
			storage.angularVelocities[index] += Vector2D.Cross(lever, impulse) * invInertia;
		}
		if (effector.angularDrag > 0.0f)
			storage.angularVelocities[index] -= (storage.angularVelocities[index] - spun) * Math.Min(effector.angularDrag * area * h * invInertia, 1.0f);
	}

	// Counter-clockwise outline of a proxy; circles and capsule caps become
	// equal-area polygons. points holds at least MaxVertices.
	private static int Outline(ConvexProxy* proxy, Vector2D* points)
	{
		if (proxy.count > 2 || proxy.radius <= 0.0f)
		{
			for (int i = 0; i < proxy.count; i++)
				points[i] = proxy.points[i];
			return proxy.count;
		}

		float step = PhysicsMath.Pi * 2.0f / OutlineSegments;
		float radius = proxy.radius * PhysicsMath.Sqrt(PhysicsMath.Pi * 2.0f / (OutlineSegments * PhysicsMath.Sin(step)));
		Vector2D a = proxy.points[0];
		Vector2D b = proxy.count == 2 ? proxy.points[1] : a;
		Vector2D axis = (b - a).LengthSquared > PhysicsMath.Epsilon ? (b - a).Normalized : .(1.0f, 0.0f);
		Vector2D side = .(-axis.y, axis.x);
		int half = OutlineSegments / 2;
		int count = 0;
		// Cap around b, then around a.
		for (int cap = 0; cap < 2; cap++)
		{
			Vector2D centre = cap == 0 ? b : a;
			for (int i = 0; i <= half; i++)
			{
				float angle = step * (i + cap * half) - PhysicsMath.Pi * 0.5f;
				points[count++] = centre + axis * (PhysicsMath.Cos(angle) * radius) + side * (PhysicsMath.Sin(angle) * radius);
			}
		}
		return count;
	}

	// Keeps the part of a convex outline with Dot(p, normal) <= offset.
	private static int ClipPlane(Vector2D* input, int count, Vector2D normal, float offset, Vector2D* output)
	{
		int result = 0;
		for (int i = 0; i < count; i++)
		{
			Vector2D a = input[i];
			Vector2D b = input[(i + 1) % count];
			float distanceA = Vector2D.Dot(a, normal) - offset;
			float distanceB = Vector2D.Dot(b, normal) - offset;
			if (distanceA <= 0.0f)
				output[result++] = a;
			if ((distanceA < 0.0f && distanceB > 0.0f) || (distanceA > 0.0f && distanceB < 0.0f))
				output[result++] = a + (b - a) * (distanceA / (distanceA - distanceB));
		}
		return result;
	}
}
