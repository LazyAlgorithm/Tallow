using System;

namespace Stampede2D.Colliders;

// Shape description for PhysicsWorld.AddCollider. Dimensions are in the
// collider's own frame; AddCollider places it at a centre and local angle.
public struct ColliderDesc
{
	public ColliderType type;
	public float radius;
	public float halfLength;
	public Vector2D halfExtents;
	public int vertexCount;
	public Vector2D[PolygonShape.MaxVertices] vertices;

	public static ColliderDesc Circle(float radius)
	{
		ColliderDesc d = default;
		d.type = .Circle;
		d.radius = radius;
		return d;
	}

	public static ColliderDesc Box(float width, float height)
	{
		ColliderDesc d = default;
		d.type = .Box;
		d.halfExtents = .(width * 0.5f, height * 0.5f);
		return d;
	}

	// Capsule along the collider-local X axis.
	public static ColliderDesc Capsule(float halfLength, float radius)
	{
		ColliderDesc d = default;
		d.type = .Capsule;
		d.halfLength = halfLength;
		d.radius = radius;
		return d;
	}

	public static ColliderDesc Polygon(Span<Vector2D> points)
	{
		ColliderDesc d = default;
		d.type = .Polygon;
		d.vertexCount = Math.Min(points.Length, PolygonShape.MaxVertices);
		for (int i = 0; i < d.vertexCount; i++)
			d.vertices[i] = points[i];
		return d;
	}
}

public struct ColliderSettings
{
	public float restitution = 0.5f;
	public float friction = 0.4f;
	public float density = 1.0f;
	public CollisionFilter filter = CollisionFilter.Default;
}
