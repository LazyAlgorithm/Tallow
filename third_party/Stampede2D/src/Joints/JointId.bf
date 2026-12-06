namespace Stampede2D.Joints;

// Generational handle into JointStorage. The slot index addresses the JointMeta
// arrays while the generation invalidates handles whose joint has been destroyed
// and whose slot has since been reused by an unrelated joint.
public struct JointId
{
	public uint32 index;
	public uint32 generation;

	public this(uint32 index, uint32 generation)
	{
		this.index = index;
		this.generation = generation;
	}

	public bool IsValid => generation != 0 && index != uint32.MaxValue;

	public static JointId Invalid => .(uint32.MaxValue, 0);

	public bool Equals(JointId other)
	{
		return index == other.index && generation == other.generation;
	}

	public int GetHashCode()
	{
		uint64 hash = ((uint64)generation << 32) | (uint64)index;
		return (int)(hash ^ (hash >> 32));
	}

	public static bool operator==(JointId lhs, JointId rhs)
	{
		return lhs.index == rhs.index && lhs.generation == rhs.generation;
	}

	public static bool operator!=(JointId lhs, JointId rhs)
	{
		return !(lhs == rhs);
	}
}
