using System;
using Stampede2D.Globals;

namespace Stampede2D.Colliders;

// A one-sided line segment between two body-local points. Segments carry no
// thickness and no mass, so they behave as massless terrain edges; a body made
// only of segments stays at zero inertia and is normally static.
//
// The one-sided surface faces the left of p1 -> p2 (the counter-clockwise
// perpendicular), so a floor authored left-to-right at y = 0 faces up. The
// optional ghost vertices are the neighbouring polyline vertices; the
// narrowphase uses them to clamp contact normals at seams so a capsule or shape
// sliding along tiled chain terrain never snags on an internal edge.
public struct SegmentShape
{
	public Vector2D p1;
	public Vector2D p2;
	public Vector2D ghostPrev;
	public Vector2D ghostNext;
	public bool hasGhostVertices;
	public bool isOneSided;
	public float restitution;
	public float friction;

	public this()
	{
		p1 = .Zero;
		p2 = .Zero;
		ghostPrev = .Zero;
		ghostNext = .Zero;
		hasGhostVertices = false;
		isOneSided = true;
		restitution = 0.0f;
		friction = 0.0f;
	}

	public this(
		Vector2D p1, Vector2D p2, float restitution = 0.5f, float friction = 0.4f,
		bool isOneSided = true, bool hasGhostVertices = false,
		Vector2D ghostPrev = .Zero, Vector2D ghostNext = .Zero)
	{
		this.p1 = p1;
		this.p2 = p2;
		this.ghostPrev = ghostPrev;
		this.ghostNext = ghostNext;
		this.hasGhostVertices = hasGhostVertices;
		this.isOneSided = isOneSided;
		this.restitution = restitution;
		this.friction = friction;
	}

	public float Length => (p2 - p1).Length;

	public Vector2D GetCenter()
	{
		return (p1 + p2) * 0.5f;
	}

	public float ComputeArea()
	{
		return 0.0f;
	}

	public Vector2D ComputeCentroid()
	{
		return GetCenter();
	}

	public float ComputeInertia(float mass)
	{
		return 0.0f;
	}

	public AABB ComputeAABB(Vector2D bodyPosition, float rotation)
	{
		float cos = PhysicsMath.Cos(rotation);
		float sin = PhysicsMath.Sin(rotation);

		Vector2D a = bodyPosition + .(p1.x * cos - p1.y * sin, p1.x * sin + p1.y * cos);
		Vector2D b = bodyPosition + .(p2.x * cos - p2.y * sin, p2.x * sin + p2.y * cos);

		return .(Vector2D.Min(a, b), Vector2D.Max(a, b));
	}
}
