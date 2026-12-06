using System;

namespace Stampede2D.Colliders;

// Box2D-style filtering: a pair collides when each side's category is present in
// the other side's mask. A non-zero groupIndex overrides the mask test and only
// lets shapes of the same group collide when the group is positive.
public struct CollisionFilter
{
	public uint32 categoryBits;
	public uint32 maskBits;
	public int32 groupIndex;

	public this(uint32 categoryBits = 0x00000001, uint32 maskBits = 0xFFFFFFFF, int32 groupIndex = 0)
	{
		this.categoryBits = categoryBits;
		this.maskBits = maskBits;
		this.groupIndex = groupIndex;
	}

	public static CollisionFilter Default => .(0x00000001, 0xFFFFFFFF, 0);

	// A zero-initialized filter would otherwise reject every pair; treat it as
	// Default so shapes created without an explicit filter still collide.
	public bool IsUnset => categoryBits == 0 && maskBits == 0 && groupIndex == 0;

	[Inline]
	public CollisionFilter Normalized => IsUnset ? Default : this;

	[Inline]
	public bool ShouldCollide(CollisionFilter other)
	{
		if (groupIndex != 0 && groupIndex == other.groupIndex)
			return groupIndex > 0;

		return (categoryBits & other.maskBits) != 0
			&& (other.categoryBits & maskBits) != 0;
	}
}
