using System;

namespace Stampede2D.Colliders;

public struct AABB
{
	public Vector2D min;
	public Vector2D max;

	public this(Vector2D min, Vector2D max)
	{
		this.min = min;
		this.max = max;
	}

	public static AABB FromCenterExtents(Vector2D center, Vector2D halfExtents)
	{
		return .(center - halfExtents, center + halfExtents);
	}

	public Vector2D Center => (min + max) * 0.5f;

	// Half-size of the box (max - min) / 2.
	public Vector2D Extents => (max - min) * 0.5f;

	public float Width => max.x - min.x;
	public float Height => max.y - min.y;
	public float Area => Width * Height;
	public float Perimeter => 2.0f * (Width + Height);

	public bool IsValid => min.x <= max.x && min.y <= max.y;

	[Inline]
	public bool Overlaps(AABB other)
	{
		return min.x <= other.max.x && max.x >= other.min.x
			&& min.y <= other.max.y && max.y >= other.min.y;
	}

	public bool Contains(Vector2D point)
	{
		return point.x >= min.x && point.x <= max.x
			&& point.y >= min.y && point.y <= max.y;
	}

	[Inline]
	public bool Contains(AABB other)
	{
		return other.min.x >= min.x && other.max.x <= max.x
			&& other.min.y >= min.y && other.max.y <= max.y;
	}

	public AABB Expanded(float margin)
	{
		return .(.(min.x - margin, min.y - margin), .(max.x + margin, max.y + margin));
	}

	public AABB Expanded(Vector2D margin)
	{
		return .(.(min.x - margin.x, min.y - margin.y), .(max.x + margin.x, max.y + margin.y));
	}

	public AABB Combined(AABB other)
	{
		return .(Vector2D.Min(min, other.min), Vector2D.Max(max, other.max));
	}
}
