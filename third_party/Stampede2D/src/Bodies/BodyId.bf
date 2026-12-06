namespace Stampede2D.Bodies;

public enum BodyStatus2D : uint32
{
	Sleeping = 1,
	Continuous = 2,
	Dynamic = 4,
	Kinematic = 8,
	Static = 16,
	OutOfWorld = 32
}

// Lightweight handle into the SoA body storage. The generation invalidates
// handles to slots that have since been destroyed and reused.
public struct BodyId
{
	public uint32 index;
	public uint32 generation;

	public this(uint32 index, uint32 generation)
	{
		this.index = index;
		this.generation = generation;
	}

	public bool IsValid => generation != 0 && index != uint32.MaxValue;

	public static BodyId Invalid => .(uint32.MaxValue, 0);

	public bool Equals(BodyId other)
	{
		return index == other.index && generation == other.generation;
	}

	public int GetHashCode()
	{
		uint64 hash = ((uint64)generation << 32) | (uint64)index;
		return (int)(hash ^ (hash >> 32));
	}

	public static bool operator==(BodyId lhs, BodyId rhs)
	{
		return lhs.index == rhs.index && lhs.generation == rhs.generation;
	}

	public static bool operator!=(BodyId lhs, BodyId rhs)
	{
		return !(lhs == rhs);
	}
}

// Lightweight handle into ShapeStorage. The index addresses the shared ShapeMeta
// slot, while the generation invalidates handles whose shape has been removed,
// including when that slot is later reused by an unrelated shape.
public struct ShapeId
{
	public uint32 index;
	public uint32 generation;

	public this(uint32 index, uint32 generation)
	{
		this.index = index;
		this.generation = generation;
	}

	public bool IsValid => generation != 0 && index != uint32.MaxValue;

	public static ShapeId Invalid => .(uint32.MaxValue, 0);

	public bool Equals(ShapeId other)
	{
		return index == other.index && generation == other.generation;
	}

	public int GetHashCode()
	{
		uint64 hash = ((uint64)generation << 32) | (uint64)index;
		return (int)(hash ^ (hash >> 32));
	}

	public static bool operator==(ShapeId lhs, ShapeId rhs)
	{
		return lhs.index == rhs.index && lhs.generation == rhs.generation;
	}

	public static bool operator!=(ShapeId lhs, ShapeId rhs)
	{
		return !(lhs == rhs);
	}
}
