using System;

namespace Stampede2D.Colliders;

public struct CircleShape
{
	public float radius;
	public Vector2D offset;
	public float restitution;
	public float friction;

	public this(float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero)
	{
		this.radius = radius;
		this.offset = offset;
		this.restitution = restitution;
		this.friction = friction;
	}

	// The offset is a body-local vector, so it rotates with the body. The
	// rotation-less overload is kept for unrotated bodies and legacy callers.
	public Vector2D GetCenter(Vector2D bodyPosition)
	{
		return bodyPosition + offset;
	}

	public Vector2D GetCenter(Vector2D bodyPosition, float rotation)
	{
		return bodyPosition + offset.Rotate(rotation);
	}

	public AABB ComputeAABB(Vector2D bodyPosition)
	{
		return ComputeAABB(bodyPosition, 0.0f);
	}

	public AABB ComputeAABB(Vector2D bodyPosition, float rotation)
	{
		Vector2D center = GetCenter(bodyPosition, rotation);
		Vector2D extent = .(radius, radius);
		return .(center - extent, center + extent);
	}

	// Solid disk inertia about the shape center: I = 0.5 * m * r^2
	public float ComputeInertia(float mass)
	{
		return 0.5f * mass * radius * radius;
	}
}
