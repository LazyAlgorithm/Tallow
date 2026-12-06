using System;
using System.Collections;
using Stampede2D.Globals;

namespace Stampede2D.Colliders;

// A polyline of connected segments. The vertex buffer belongs to ShapeStorage
// (shared by every chain in the world, so a chain costs no per-shape vertex
// memory) and this shape only keeps the range [start, start + count). A loop
// chain closes the last segment back onto the first vertex.
//
// Chains carry no thickness and no mass, so they are massless terrain; the
// narrowphase treats each consecutive pair as a SegmentShape and uses the
// neighbouring vertices as ghost points to keep contacts from snagging seams.
public struct ChainShape
{
	public List<Vector2D> vertices;
	public int start;
	public int count;
	public bool loop;
	// Two-sided chains collide from both faces (edge chains); default is one-sided terrain.
	public bool isTwoSided;
	public float restitution;
	public float friction;

	public this()
	{
		vertices = null;
		start = 0;
		count = 0;
		loop = false;
		isTwoSided = false;
		restitution = 0.0f;
		friction = 0.0f;
	}

	public this(List<Vector2D> vertices, int start, int count, bool loop, float restitution = 0.5f, float friction = 0.4f, bool isTwoSided = false)
	{
		this.isTwoSided = isTwoSided;
		this.vertices = vertices;
		this.start = start;
		this.count = count;
		this.loop = loop;
		this.restitution = restitution;
		this.friction = friction;
	}

	public int SegmentCount
	{
		get
		{
			if (count < 2)
				return 0;
			return loop ? count : count - 1;
		}
	}

	public Vector2D GetVertex(int index)
	{
		return vertices[start + index];
	}

	public Vector2D GetSegmentStart(int segmentIndex)
	{
		return GetVertex(segmentIndex);
	}

	public Vector2D GetSegmentEnd(int segmentIndex)
	{
		return GetVertex((segmentIndex + 1) % count);
	}

	public float ComputeArea()
	{
		return 0.0f;
	}

	public Vector2D ComputeCentroid()
	{
		if (vertices == null || count <= 0 || start < 0 || start + count > vertices.Count)
			return .Zero;

		Vector2D sum = .Zero;
		for (int i = 0; i < count; i++)
			sum += GetVertex(i);
		return sum / (float)count;
	}

	public float ComputeInertia(float mass)
	{
		return 0.0f;
	}

	public AABB ComputeAABB(Vector2D bodyPosition, float rotation)
	{
		if (vertices == null || count <= 0 || start < 0 || start + count > vertices.Count)
			return .(bodyPosition, bodyPosition);

		float cos = PhysicsMath.Cos(rotation);
		float sin = PhysicsMath.Sin(rotation);

		Vector2D local = GetVertex(0);
		Vector2D first = bodyPosition + .(local.x * cos - local.y * sin, local.x * sin + local.y * cos);
		Vector2D min = first;
		Vector2D max = first;

		for (int i = 1; i < count; i++)
		{
			local = GetVertex(i);
			Vector2D world = bodyPosition + .(local.x * cos - local.y * sin, local.x * sin + local.y * cos);
			min = Vector2D.Min(min, world);
			max = Vector2D.Max(max, world);
		}

		return .(min, max);
	}
}
