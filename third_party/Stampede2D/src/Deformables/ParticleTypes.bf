namespace Stampede2D.Deformables;

public enum ParticleResult
{
	Success,
	InvalidInput,
	InvalidHandle,
	CapacityExceeded,
	IdentityExhausted
}

public struct ParticleHandle
{
	private readonly uint64 owner;
	public readonly int index;
	public readonly uint32 generation;
	public readonly uint64 token;

	private this(uint64 owner, int index, uint32 generation, uint64 token)
	{
		this.owner = owner;
		this.index = index;
		this.generation = generation;
		this.token = token;
	}

	private static ParticleHandle Create(uint64 owner, int index, uint32 generation, uint64 token)
		=> .(owner, index, generation, token);
}

public struct ParticleDef
{
	public Vector2D position;
	public Vector2D velocity;
	public float radius;
	// Zero pins the particle. Positive values represent dynamic particles.
	public float inverseMass;
}

public struct ParticleState
{
	public ParticleDef definition;
	public Vector2D previousPosition;
	public Vector2D force;
}

public struct ParticleStorageStats
{
	public int count;
	public int capacity;
	public int reservedCapacity;
	public int reservedBytes;
	public uint64 capacityRejections;
}
