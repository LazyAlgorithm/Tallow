using System;
using Stampede2D.Globals;

namespace Stampede2D.Colliders;

public struct BoxShape
{
	public Vector2D halfExtents;
	public Vector2D offset;
	public float restitution;
	public float friction;

	public float Width => halfExtents.x * 2.0f;
	public float Height => halfExtents.y * 2.0f;

	public this(float width, float height, float restitution = 0.5f, float friction = 0.4f, Vector2D offset = .Zero)
	{
		this.halfExtents = .(width * 0.5f, height * 0.5f);
		this.offset = offset;
		this.restitution = restitution;
		this.friction = friction;
	}

	public Vector2D GetCenter(Vector2D bodyPosition, float rotation)
	{
		float cos = PhysicsMath.Cos(rotation);
		float sin = PhysicsMath.Sin(rotation);
		return bodyPosition + .(
			offset.x * cos - offset.y * sin,
			offset.x * sin + offset.y * cos
		);
	}

	public AABB ComputeAABB(Vector2D bodyPosition, float rotation)
	{
		Vector2D center = GetCenter(bodyPosition, rotation);

		if (Math.Abs(rotation) < 0.0001f)
			return .(center - halfExtents, center + halfExtents);

		float cos = Math.Abs(PhysicsMath.Cos(rotation));
		float sin = Math.Abs(PhysicsMath.Sin(rotation));

		float worldHalfX = halfExtents.x * cos + halfExtents.y * sin;
		float worldHalfY = halfExtents.x * sin + halfExtents.y * cos;
		Vector2D rotatedExtent = .(worldHalfX, worldHalfY);

		return .(center - rotatedExtent, center + rotatedExtent);
	}

	// Solid rectangle inertia: I = (1/12) * m * (w^2 + h^2)
	public float ComputeInertia(float mass)
	{
		float w = Width;
		float h = Height;
		return (1.0f / 12.0f) * mass * (w * w + h * h);
	}
}
