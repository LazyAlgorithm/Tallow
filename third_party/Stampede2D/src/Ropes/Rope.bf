using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D.Ropes;

// Builds a rope as a chain of capsule links pinned end-to-end by revolute joints.
// The first link is pinned to a fixed world point, so the rope hangs and swings
// like a rope while every link still collides with the rest of the world. All
// links share one negative collision group, so the links themselves never collide
// with each other (a rope folding onto itself would otherwise jitter).
public static class Rope
{
	// Creates `linkCount` links spanning `start` to `end`. `links` receives each
	// link body in order; `joints` receives the pin joints (joints[0] pins the
	// first link to the world, joints[i] pins link i-1 to link i). Either list may
	// be null when the caller does not need the handles. `groupIndex` must be
	// negative; pass a distinct value per rope if separate ropes must also not
	// collide with one another. Returns the number of links created.
	public static int Build(PhysicsWorld world, Vector2D start, Vector2D end, int linkCount,
		float radius = 0.08f, float linkMass = 0.2f,
		List<Rigidbody> links = null, List<JointId> joints = null, int32 groupIndex = -1,
		float restitution = 0.1f, float friction = 0.8f)
	{
		if (links != null)
			links.Clear();
		if (joints != null)
			joints.Clear();
		if (world == null || linkCount <= 0)
			return 0;

		Vector2D delta = end - start;
		float totalLength = delta.Length;
		if (totalLength <= 0.0001f)
			return 0;

		Vector2D direction = delta / totalLength;
		float angle = PhysicsMath.Atan2(direction.y, direction.x);
		float linkLength = totalLength / (float)linkCount;
		float halfLength = linkLength * 0.5f;
		CollisionFilter filter = CollisionFilter.Default;
		filter.groupIndex = groupIndex;

		BodyId previous = BodyId.Invalid;
		for (int i = 0; i < linkCount; i++)
		{
			Vector2D center = start + direction * (linkLength * ((float)i + 0.5f));
			Rigidbody link = world.AddBody(center, linkMass);
			// The rotation command applies immediately, so the pin joints below see
			// the oriented capsule and store the correct body-local anchors.
			link.rotation = angle;
			link.AddCapsuleShape(halfLength, radius, restitution, friction, .Zero, filter);
			if (links != null)
				links.Add(link);

			JointId joint;
			if (i == 0)
				joint = world.AddRevoluteJoint(link.id, start);
			else
				joint = world.AddRevoluteJoint(previous, link.id, start + direction * (linkLength * (float)i));
			if (joints != null)
				joints.Add(joint);

			previous = link.id;
		}

		return linkCount;
	}
}
