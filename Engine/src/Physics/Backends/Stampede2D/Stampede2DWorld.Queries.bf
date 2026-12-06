using System;
using System.Collections;
using Stampede2D;
using Stampede2D.Colliders;

namespace Tallow;

/// Queries read live state between steps: no integration, waking or event consumption.
/// Stampede already sorts hits by distance, body token, collider index. The reserved disc of an
/// empty body has no membership bits, so no query mask selects it.
extension Stampede2DPhysicsWorld
{
	/// Closest nonsensor hit; zero means no hit.
	public override uint32 Raycast(Vector2 origin, Vector2 direction, float distance, out float hitDistance)
	{
		hitDistance = 0;
		if (!RaycastHit(origin, direction, distance, uint32.MaxValue, 0, false, let hit)) return 0;
		hitDistance = hit.distance;
		return hit.body;
	}

	public override bool RaycastHit(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, out PhysicsQueryHit2D hit)
	{
		hit = default;
		PhysicsQueryHit2D[1] closest = default;
		if (RaycastAll(origin, direction, distance, mask, exclude, sensors, .(&closest[0], 1)) <= 0) return false;
		hit = closest[0];
		return true;
	}

	public override int32 RaycastAll(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits)
	{
		if (!Finite(origin) || !Unit(direction) || !Positive(distance) || !ValidExclude(exclude) ||
			!Finite(origin.x + direction.x * distance) || !Finite(origin.y + direction.y * distance)) return -1;
		let found = new Stampede2D.RayHit[hits.Length];
		defer delete found;
		let total = mWorld.RaycastAll(ToStampede(origin), ToStampede(direction), distance, found, mask, exclude, sensors);
		Convert(found, total, hits);
		return (.)total;
	}

	/// Box, circle or capsule. Distance 0 lists every overlap (point = query position, zero
	/// normal); a positive distance reports at most the closest hit of the sweep.
	public override int32 QueryShape(PhysicsBodyDesc2D shape, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits)
	{
		if (!Finite(shape.pose.position) || !Finite(shape.pose.angle) || !Finite(direction) || !NonNegative(distance) ||
			(distance > 0 && (!Unit(direction) ||
				!Finite(shape.pose.position.x + direction.x * distance) ||
				!Finite(shape.pose.position.y + direction.y * distance))) || !ValidExclude(exclude)) return -1;
		ColliderDesc desc;
		float angle = shape.pose.angle;
		switch (shape.shape)
		{
		case .Box:
			if (!Positive(shape.halfExtents.x) || !Positive(shape.halfExtents.y)) return -1;
			desc = .Box(shape.halfExtents.x * 2, shape.halfExtents.y * 2);
		case .Circle:
			if (!Positive(shape.radius)) return -1;
			desc = .Circle(shape.radius);
		case .Capsule:
			if (!Positive(shape.radius) || !NonNegative(shape.halfExtents.y)) return -1;
			desc = .Capsule(shape.halfExtents.y, shape.radius);
			// Stampede's capsule lies along +X, Tallow's along +Y.
			angle += Math.PI_f * 0.5f;
		default:
			return -1;
		}
		let found = new Stampede2D.RayHit[distance > 0 ? 1 : hits.Length];
		defer delete found;
		var total = mWorld.QueryShape(desc, ToStampede(shape.pose.position), angle, ToStampede(direction), distance,
			found, mask, exclude, sensors);
		if (distance > 0) total = Math.Min(total, 1);
		Convert(found, total, hits);
		if (distance == 0)
		{
			for (int i < Math.Min(total, hits.Length))
			{
				hits[i].point = shape.pose.position;
				hits[i].normal = .(0, 0);
			}
		}
		return (.)total;
	}

	/// Mode bits: colliders 1, body axes 2, joints 8, contacts 16. Returns the total line count
	/// and writes the prefix that fits.
	public override int32 DebugLines(uint32 mode, Span<PhysicsDebugLine2D> lines)
	{
		if (mode > 127) return -1;
		let output = new Stampede2D.DebugLine2D[lines.Length];
		defer delete output;
		Stampede2D.DebugLineWriter writer = .() { lines = output };
		if ((mode & (uint32)PhysicsDebugCategory2D.Colliders) != 0)
		{
			// Upstream draws every shape; reaching in per shape leaves out the reserved discs.
			for (let body in mBodies.Values)
			{
				if (!mWorld.TryGetPosition(body.id, let position)) continue;
				if (!mWorld.TryGetRotation(body.id, let angle)) continue;
				for (let collider in body.colliders)
					if (!collider.reserved && mWorld.[Friend]shapes.TryGetMeta(collider.shape, var index))
						mWorld.[Friend]DebugShape(ref writer, index, position, angle);
			}
		}
		Stampede2D.DebugLineMode rest = .None;
		if ((mode & (uint32)PhysicsDebugCategory2D.BodyAxes) != 0) rest |= .Axes;
		if ((mode & (uint32)PhysicsDebugCategory2D.Joints) != 0) rest |= .Joints;
		// Tallow's contact bit is drawn as crosses at the solver's points.
		if ((mode & (uint32)PhysicsDebugCategory2D.Contacts) != 0) rest |= .Solver;
		let total = writer.count + mWorld.DebugLines(rest, Span<Stampede2D.DebugLine2D>(output).Slice(Math.Min(writer.count, output.Count)));
		for (int i < Math.Min(total, lines.Length))
			lines[i] = .() { a = .(output[i].a.x, output[i].a.y), b = .(output[i].b.x, output[i].b.y) };
		return (.)total;
	}

	static bool Unit(Vector2 v) => Finite(v) && Math.Abs(v.x * v.x + v.y * v.y - 1) <= 0.001f;
	bool ValidExclude(uint32 exclude) => exclude == 0 || Find(exclude) != null;

	/// Field by field: the two hit structs share neither layout nor order. Nothing is written for -1.
	static void Convert(Stampede2D.RayHit[] found, int total, Span<PhysicsQueryHit2D> hits)
	{
		for (int i < Math.Min(total, found.Count))
		{
			if (i >= hits.Length) break;
			let hit = found[i];
			hits[i] = .() { body = hit.bodyToken, distance = hit.distance, point = .(hit.point.x, hit.point.y),
				normal = .(hit.normal.x, hit.normal.y), collider = (.)hit.colliderIndex };
		}
	}
}
