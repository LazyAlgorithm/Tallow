using System;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D;

public enum DebugLineMode : uint32
{
	None = 0,
	Shapes = 1,
	Axes = 2,
	Joints = 8,
	Solver = 16,    // Crosses at the points the solver used last step
	Contacts = 32,  // Contact normals of the last step
	AABBs = 64,
	Tree = 128,     // Nodes of the static then the dynamic query tree
	Islands = 256,  // Awake island root to each other member
	SoftBodies = 512,
	Fluids = 1024
}

[CRepr]
public struct DebugLine2D
{
	public Vector2D a;
	public Vector2D b;
}

// Counts every line but only stores those that fit.
struct DebugLineWriter
{
	public Span<DebugLine2D> lines;
	public int count;

	public void Add(Vector2D a, Vector2D b) mut
	{
		if (count < lines.Length)
		{
			lines[count].a = a;
			lines[count].b = b;
		}
		count++;
	}

	public void Rect(AABB bounds) mut
	{
		Vector2D lowerRight = .(bounds.max.x, bounds.min.y);
		Vector2D upperLeft = .(bounds.min.x, bounds.max.y);
		Add(bounds.min, lowerRight);
		Add(lowerRight, bounds.max);
		Add(bounds.max, upperLeft);
		Add(upperLeft, bounds.min);
	}

	public void Arc(Vector2D center, float radius, float startAngle, float sweep, int segments) mut
	{
		Vector2D previous = center + Direction(startAngle) * radius;
		for (int i = 1; i <= segments; i++)
		{
			Vector2D next = center + Direction(startAngle + sweep * i / segments) * radius;
			Add(previous, next);
			previous = next;
		}
	}

	// A cross-bar of a limit stop, centred on point and perpendicular to axis.
	public void Tick(Vector2D point, Vector2D axis) mut
	{
		Vector2D half = Vector2D(-axis.y, axis.x) * 0.1f;
		Add(point - half, point + half);
	}

	public static Vector2D Direction(float angle) => .(PhysicsMath.Cos(angle), PhysicsMath.Sin(angle));
}

// Debug geometry in world space. Derived output only: nothing here is hashed or
// snapshotted, and no call allocates once the world's buffers have warmed up.
extension PhysicsWorld
{
	private const int DebugCircleSegments = 16;
	private const int DebugCapSegments = 8;
	private const int DebugCornerSegments = 4;
	private const float DebugAxisLength = 0.5f;
	private const float DebugNormalLength = 0.25f;
	private const float DebugCrossSize = 0.05f;

	// Writes the first output.Length lines and returns the total. Lines are grouped
	// by mode bit (ascending), then follow body slot, collider or joint slot order.
	// Contacts and Solver show the last Step() (stale after RestoreSnapshot until
	// the next one). Tree node order depends on the tree's insertion history.
	public int DebugLines(DebugLineMode mode, Span<DebugLine2D> output)
	{
		using (syncMonitor.Enter())
		{
			DebugLineWriter writer = .() { lines = output };
			int slotCount = storage.generations.Count;

			if (mode.HasFlag(.Shapes))
			{
				for (int i = 0; i < slotCount; i++)
				{
					if (!storage.active[i])
						continue;
					for (int s = shapes.GetFirstShapeIndex(i); s >= 0; s = shapes.GetNextShapeIndex(s))
						DebugShape(ref writer, s, storage.positions[i], storage.rotations[i]);
				}
			}

			if (mode.HasFlag(.Axes))
			{
				for (int i = 0; i < slotCount; i++)
				{
					if (!storage.active[i])
						continue;
					Vector2D position = storage.positions[i];
					Vector2D x = DebugLineWriter.Direction(storage.rotations[i]) * DebugAxisLength;
					writer.Add(position, position + x);
					writer.Add(position, position + .(-x.y, x.x));
				}
			}

			if (mode.HasFlag(.Joints))
			{
				for (int i = 0; i < joints.metas.Count; i++)
				{
					if (joints.metas[i].active)
						DebugJoint(ref writer, i);
				}
			}

			if (mode.HasFlag(.Solver))
			{
				for (let manifold in stepManifolds)
				{
					if (manifold.IsUntouched)
						continue;
					for (int p = 0; p < manifold.pointCount; p++)
					{
						Vector2D point = manifold.points[p].position;
						writer.Add(point - .(DebugCrossSize, 0), point + .(DebugCrossSize, 0));
						writer.Add(point - .(0, DebugCrossSize), point + .(0, DebugCrossSize));
					}
				}
			}

			if (mode.HasFlag(.Contacts))
			{
				for (let manifold in stepManifolds)
				{
					for (int p = 0; p < manifold.pointCount; p++)
					{
						Vector2D point = manifold.points[p].position;
						writer.Add(point, point + manifold.normal * DebugNormalLength);
					}
				}
			}

			if (mode.HasFlag(.AABBs))
			{
				for (int i = 0; i < slotCount; i++)
				{
					if (storage.active[i] && shapes.GetFirstShapeIndex(i) >= 0)
						writer.Rect(storage.ComputeAABB(i));
				}
			}

			if (mode.HasFlag(.Tree))
			{
				SyncQueryTree();
				DebugTree(ref writer, treeBroadphase.staticTree);
				DebugTree(ref writer, treeBroadphase.dynamicTree);
			}

			if (mode.HasFlag(.Islands) && slotCount > 0)
			{
				// The union-find is per-tick scratch, so rebuilding it changes no state.
				BuildSleepUnions(slotCount);
				for (int i = 0; i < slotCount; i++)
				{
					int root = FindSleepRoot(i);
					if (root != i)
						writer.Add(storage.positions[root], storage.positions[i]);
				}
			}

			if (mode.HasFlag(.SoftBodies))
				softBodies?.WriteDebug(ref writer);
			if (mode.HasFlag(.Fluids))
				fluids?.WriteDebug(ref writer);

			return writer.count;
		}
	}

	private static void DebugTree(ref DebugLineWriter writer, AABBTree tree)
	{
		for (int node = 0; node < tree.NodeCapacity; node++)
		{
			AABB bounds;
			if (tree.TryGetNodeBounds(node, out bounds))
				writer.Rect(bounds);
		}
	}

	private void DebugShape(ref DebugLineWriter writer, int shapeIndex, Vector2D position, float angle)
	{
		Rotation2D rotation = .(angle);
		let meta = shapes.metas[shapeIndex];
		switch (meta.type)
		{
		case .Circle:
			CircleShape circle = shapes.circles[meta.poolIndex];
			writer.Arc(position + rotation.Rotate(circle.offset), circle.radius, angle, 2.0f * PhysicsMath.Pi, DebugCircleSegments);
		case .Box:
			BoxShape rect = shapes.boxes[meta.poolIndex];
			Vector2D center = position + rotation.Rotate(rect.offset);
			Vector2D x = rotation.XAxis * rect.halfExtents.x;
			Vector2D y = rotation.YAxis * rect.halfExtents.y;
			writer.Add(center - x - y, center + x - y);
			writer.Add(center + x - y, center + x + y);
			writer.Add(center + x + y, center - x + y);
			writer.Add(center - x + y, center - x - y);
		case .Capsule:
			CapsuleShape capsule = shapes.capsules[meta.poolIndex];
			Vector2D p1 = position + rotation.Rotate(capsule.p1);
			Vector2D p2 = position + rotation.Rotate(capsule.p2);
			float heading = PhysicsMath.Atan2(p2.y - p1.y, p2.x - p1.x);
			Vector2D side = DebugLineWriter.Direction(heading - 0.5f * PhysicsMath.Pi) * capsule.radius;
			writer.Add(p1 + side, p2 + side);
			writer.Arc(p2, capsule.radius, heading - 0.5f * PhysicsMath.Pi, PhysicsMath.Pi, DebugCapSegments);
			writer.Add(p2 - side, p1 - side);
			writer.Arc(p1, capsule.radius, heading + 0.5f * PhysicsMath.Pi, PhysicsMath.Pi, DebugCapSegments);
		case .Polygon:
			let polygon = ref shapes.polygons[meta.poolIndex];
			for (int i = 0; i < polygon.count; i++)
			{
				int next = (i + 1) % polygon.count;
				Vector2D a = position + rotation.Rotate(polygon.vertices[i]);
				Vector2D b = position + rotation.Rotate(polygon.vertices[next]);
				Vector2D normal = rotation.Rotate(polygon.normals[i]);
				writer.Add(a + normal * polygon.radius, b + normal * polygon.radius);
				if (polygon.radius <= 0.0f)
					continue;

				Vector2D nextNormal = rotation.Rotate(polygon.normals[next]);
				float sweep = PhysicsMath.Atan2(Vector2D.Cross(normal, nextNormal), Vector2D.Dot(normal, nextNormal));
				writer.Arc(b, polygon.radius, PhysicsMath.Atan2(normal.y, normal.x), sweep, DebugCornerSegments);
			}
		case .Segment:
			SegmentShape segment = shapes.segments[meta.poolIndex];
			writer.Add(position + rotation.Rotate(segment.p1), position + rotation.Rotate(segment.p2));
		case .Chain:
			ChainShape chain = shapes.chains[meta.poolIndex];
			for (int i = 0; i < chain.SegmentCount; i++)
				writer.Add(position + rotation.Rotate(chain.GetSegmentStart(i)), position + rotation.Rotate(chain.GetSegmentEnd(i)));
		default:
		}
	}

	// Anchor link and arms from the body origins, then the type's axis and limits.
	private void DebugJoint(ref DebugLineWriter writer, int jointIndex)
	{
		JointMeta meta = joints.metas[jointIndex];
		int indexA;
		if (!storage.TryGetIndex(meta.bodyA, out indexA))
			return;
		int indexB = -1;
		if (meta.bodyB.IsValid && !storage.TryGetIndex(meta.bodyB, out indexB))
			return;

		Vector2D positionA = storage.positions[indexA];
		float rotationA = storage.rotations[indexA];
		bool limited = meta.flags.HasFlag(.EnableLimit);
		// Where a relative angle of zero points, and the body whose angle is limited.
		float angleBase = indexB >= 0 ? rotationA : 0.0f;
		Vector2D turning = indexB >= 0 ? storage.positions[indexB] : positionA;

		Vector2D anchorA;
		Vector2D anchorB;
		if (!TryGetJointWorldAnchors(.((uint32)jointIndex, meta.generation), out anchorA, out anchorB))
		{
			// Angular-only and coupling joints have no anchors.
			if (indexB >= 0)
				writer.Add(positionA, turning);
			if (meta.type == .RotaryLimit)
			{
				AuxJoint aux = joints.auxJoints[meta.poolIndex];
				DebugAngleLimits(ref writer, turning, angleBase + aux.referenceAngle, aux.lowerAngle, aux.upperAngle);
			}
			return;
		}

		if (meta.type == .Pulley)
		{
			PulleyJoint pulley = joints.pulleyJoints[meta.poolIndex];
			writer.Add(pulley.groundAnchorA, anchorA);
			writer.Add(pulley.groundAnchorB, anchorB);
			writer.Add(pulley.groundAnchorA, pulley.groundAnchorB);
		}
		else
			writer.Add(anchorA, anchorB);

		writer.Add(positionA, anchorA);
		if (indexB >= 0)
			writer.Add(storage.positions[indexB], anchorB);

		switch (meta.type)
		{
		case .Distance:
			DistanceJoint distance = joints.distanceJoints[meta.poolIndex];
			Vector2D delta = anchorB - anchorA;
			if (distance.minLength < distance.maxLength && delta.LengthSquared > PhysicsMath.Epsilon)
			{
				Vector2D direction = delta.Normalized;
				writer.Tick(anchorA + direction * distance.minLength, direction);
				writer.Tick(anchorA + direction * distance.maxLength, direction);
			}
		case .Revolute:
			RevoluteJoint revolute = joints.revoluteJoints[meta.poolIndex];
			if (limited)
				DebugAngleLimits(ref writer, anchorA, angleBase + revolute.referenceAngle, revolute.lowerAngle, revolute.upperAngle);
		case .Prismatic:
			PrismaticJoint prismatic = joints.prismaticJoints[meta.poolIndex];
			DebugAxis(ref writer, anchorA, prismatic.localAxisA.Rotate(rotationA), limited, prismatic.lowerTranslation, prismatic.upperTranslation);
		case .Wheel:
			DebugAxis(ref writer, anchorA, joints.wheelJoints[meta.poolIndex].localAxisA.Rotate(rotationA), false, 0, 0);
		case .Groove:
			writer.Add(anchorA, positionA + joints.grooveJoints[meta.poolIndex].localGrooveB.Rotate(rotationA));
		case .Generic:
			GenericJoint generic = joints.genericJoints[meta.poolIndex];
			Vector2D x = DebugLineWriter.Direction(rotationA);
			if (generic.linearX.mode == .Limited)
				DebugAxis(ref writer, anchorA, x, true, generic.linearX.lower, generic.linearX.upper);
			if (generic.linearY.mode == .Limited)
				DebugAxis(ref writer, anchorA, .(-x.y, x.x), true, generic.linearY.lower, generic.linearY.upper);
			if (generic.angular.mode == .Limited)
				DebugAngleLimits(ref writer, anchorA, angleBase + generic.referenceAngle, generic.angular.lower, generic.angular.upper);
		default:
		}
	}

	private static void DebugAngleLimits(ref DebugLineWriter writer, Vector2D pivot, float zeroAngle, float lower, float upper)
	{
		writer.Add(pivot, pivot + DebugLineWriter.Direction(zeroAngle + lower) * DebugAxisLength);
		writer.Add(pivot, pivot + DebugLineWriter.Direction(zeroAngle + upper) * DebugAxisLength);
	}

	// The travel range with a stop at each end, or a plain axis stub when unlimited.
	private static void DebugAxis(ref DebugLineWriter writer, Vector2D anchor, Vector2D axis, bool limited, float lower, float upper)
	{
		if (!limited)
		{
			writer.Add(anchor - axis * DebugAxisLength, anchor + axis * DebugAxisLength);
			return;
		}

		writer.Add(anchor + axis * lower, anchor + axis * upper);
		writer.Tick(anchor + axis * lower, axis);
		writer.Tick(anchor + axis * upper, axis);
	}
}
