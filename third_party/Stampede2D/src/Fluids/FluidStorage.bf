using System;
using System.Threading;
using Stampede2D.Deformables;
using Stampede2D.Globals;

namespace Stampede2D.Fluids;

// Explicitly owned. The pool and grid share one mutation boundary, independent
// of the rigid world and deformable constraint pools.
public class FluidStorage
{
	public const int MaxNeighbors = 48;
	private const int OrdinalBits = 11; // ParticleStorage.MaxCapacity == 2048
	private const int OrdinalMask = (1 << OrdinalBits) - 1;
	private const int CellBits = 26;
	private const int CellBias = 1 << (CellBits - 1);

	public readonly FluidParameters parameters;
	public int PairCapacity => pairs.Count;
	public int ReservedBytes => reservedBytes;

	private Monitor syncMonitor = new .() ~ delete _;
	private ParticleStorage particles ~ delete _;
	private Vector2D[] positions ~ delete _;
	private uint64[] cellEntries ~ delete _;
	private int[] degrees ~ delete _;
	private uint32[] pairs ~ delete _;
	private int reservedBytes;
	private double cellWidth;
	private int publishedPairs;

	private this(FluidParameters parameters, ParticleStorage particles, int capacity, int pairCapacity)
	{
		this.parameters = parameters;
		this.particles = particles;
		cellWidth = 2.0 * parameters.supportRadius;
		positions = new Vector2D[capacity];
		cellEntries = new uint64[capacity];
		degrees = new int[capacity];
		pairs = new uint32[pairCapacity];
		ReserveSolver(capacity, pairCapacity);
		reservedBytes = particles.GetStats().reservedBytes
			+ capacity * (sizeof(Vector2D) + sizeof(uint64) + sizeof(int)) + pairCapacity * sizeof(uint32)
			+ SolverReservedBytes;
	}

	public static int MaxPairCapacity(int particleCapacity)
	{
		if (particleCapacity <= 1 || particleCapacity > ParticleStorage.MaxCapacity)
			return 0;
		return particleCapacity * Math.Min(MaxNeighbors, particleCapacity - 1) / 2;
	}

	public static ParticleResult CreatePool(FluidParameters parameters, int particleCapacity, int pairCapacity, out FluidStorage storage)
	{
		storage = null;
		float inverseMass = 1.0f / parameters.particleMass;
		if (particleCapacity < 0 || pairCapacity < 0
			|| !Positive(parameters.particleRadius) || !Positive(parameters.supportRadius)
			|| parameters.particleRadius > parameters.supportRadius
			|| !Positive(parameters.particleMass) || !Positive(inverseMass) || !Positive(parameters.restDensity)
			|| !(parameters.viscosity >= 0 && parameters.viscosity <= 1)
			|| (parameters.useBounds && (!parameters.bounds.IsValid || !Finite(parameters.bounds.min) || !Finite(parameters.bounds.max))))
			return .InvalidInput;
		if (particleCapacity > ParticleStorage.MaxCapacity || pairCapacity > MaxPairCapacity(particleCapacity))
			return .CapacityExceeded;

		let result = ParticleStorage.CreatePool(particleCapacity, let pool);
		if (result == .Success)
			storage = new .(parameters, pool, particleCapacity, pairCapacity);
		return result;
	}

	public ParticleResult Create(Vector2D position, Vector2D velocity, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
		{
			if (!Supports(position))
				return .InvalidInput;
			let result = particles.Create(Definition(position, velocity), out handle);
			if (result == .Success)
				publishedPairs = 0;
			return result;
		}
	}

	public ParticleResult Set(ParticleHandle handle, Vector2D position, Vector2D velocity)
	{
		using (syncMonitor.Enter())
		{
			if (!Supports(position))
				return .InvalidInput;
			let result = particles.Set(handle, Definition(position, velocity));
			if (result == .Success)
				publishedPairs = 0;
			return result;
		}
	}

	public ParticleResult Remove(ParticleHandle handle)
	{
		using (syncMonitor.Enter())
		{
			let result = particles.Remove(handle);
			if (result == .Success)
				publishedPairs = 0;
			return result;
		}
	}

	public bool TryGet(ParticleHandle handle, out ParticleState state) => particles.TryGet(handle, out state);

	public bool TryGetAt(int ordinal, out ParticleHandle handle, out ParticleState state)
		=> particles.TryGetAt(ordinal, out handle, out state);

	public ParticleStorageStats GetParticleStats() => particles.GetStats();

	public bool TryGetNeighborPair(int ordinal, out FluidNeighborPair pair)
	{
		pair = default;
		using (syncMonitor.Enter())
		{
			if (ordinal < 0 || ordinal >= publishedPairs)
				return false;
			uint32 packed = pairs[ordinal];
			pair.a = (int)(packed >> OrdinalBits);
			pair.b = (int)(packed & OrdinalMask);
			return true;
		}
	}

	// Publish only complete results. Counts on failure still describe the full
	// geometric set so the caller can distinguish a dense scene from a small reserve.
	public FluidNeighborResult RebuildNeighbors(out FluidNeighborStats stats)
	{
		using (syncMonitor.Enter())
		{
			int count = particles.[Friend]activeSlots.Count;
			for (int i = 0; i < count; i++)
				positions[i] = particles.[Friend]positions[particles.[Friend]activeSlots[i]];
			let result = BuildNeighbors(count, pairs, out stats);
			publishedPairs = stats.publishedPairs;
			return result;
		}
	}

	private FluidNeighborResult BuildNeighbors(int count, uint32[] output, out FluidNeighborStats stats)
	{
		stats = default;
		for (int i = 0; i < count; i++)
		{
			Vector2D position = positions[i];
			cellEntries[i] = CellEntry(CellCoordinate(position.x), CellCoordinate(position.y)) | (uint64)i;
			degrees[i] = 0;
		}
		Span<uint64> entries = .(cellEntries, 0, count);
		entries.Sort(scope (a, b) => a < b ? -1 : a == b ? 0 : 1);

		double supportSquared = (double)parameters.supportRadius * parameters.supportRadius;
		for (int a = 0; a < count; a++)
		{
			int rowStart = stats.requiredPairs;
			Vector2D position = positions[a];
			int x = CellCoordinate(position.x);
			int y = CellCoordinate(position.y);
			for (int dy = -1; dy <= 1; dy++)
				for (int dx = -1; dx <= 1; dx++)
					ScanCell(entries, CellEntry(x + dx, y + dy), a, position, supportSquared, output, ref stats);

			if (stats.requiredPairs <= output.Count && stats.peakNeighbors <= MaxNeighbors && stats.requiredPairs - rowStart > 1)
			{
				Span<uint32> row = .(output, rowStart, stats.requiredPairs - rowStart);
				row.Sort(scope (a, b) => a < b ? -1 : a == b ? 0 : 1);
			}
		}
		if (stats.peakNeighbors > MaxNeighbors)
			return .NeighborLimitExceeded;
		if (stats.requiredPairs > output.Count)
			return .PairCapacityExceeded;

		stats.publishedPairs = stats.requiredPairs;
		return .Success;
	}

	private void ScanCell(Span<uint64> entries, uint64 cell, int a, Vector2D position, double supportSquared, uint32[] output, ref FluidNeighborStats stats)
	{
		// The low bits sort cell members by ordinal. Start after a to test each
		// unordered pair once, even when all particles occupy one cell.
		uint64 first = cell + (uint64)a + 1;
		int low = 0;
		int high = entries.Length;
		while (low < high)
		{
			int middle = (low + high) / 2;
			if (entries[middle] < first)
				low = middle + 1;
			else
				high = middle;
		}
		for (int i = low; i < entries.Length && (entries[i] & ~(uint64)OrdinalMask) == cell; i++)
		{
			int b = (int)(entries[i] & OrdinalMask);
			stats.candidateChecks++;
			double dx = (double)positions[b].x - position.x;
			double dy = (double)positions[b].y - position.y;
			if (dx * dx + dy * dy >= supportSquared)
				continue;

			int pairIndex = stats.requiredPairs++;
			stats.peakNeighbors = Math.Max(stats.peakNeighbors, Math.Max(++degrees[a], ++degrees[b]));
			if (pairIndex < output.Count && stats.peakNeighbors <= MaxNeighbors)
				output[pairIndex] = (uint32)((a << OrdinalBits) | b);
		}
	}

	private ParticleDef Definition(Vector2D position, Vector2D velocity)
	{
		ParticleDef definition = .();
		definition.position = position;
		definition.velocity = velocity;
		definition.radius = parameters.particleRadius;
		definition.inverseMass = 1.0f / parameters.particleMass;
		return definition;
	}

	private bool Supports(Vector2D position)
	{
		if (parameters.useBounds && !parameters.bounds.Contains(position))
			return false;
		// Leave one cell on either side for the lookup stencil. Comparisons also
		// reject nonfinite inputs before converting a value to an integer.
		double x = position.x / cellWidth;
		double y = position.y / cellWidth;
		return x >= 1 - CellBias && x < CellBias - 1 && y >= 1 - CellBias && y < CellBias - 1;
	}

	private int CellCoordinate(float coordinate)
	{
		// A cell is twice the support radius. A pair inside support therefore
		// fits within the adjacent-cell stencil even at a rounded quotient.
		double scaled = coordinate / cellWidth;
		int truncated = (int)scaled;
		return scaled < truncated ? truncated - 1 : truncated;
	}

	private static uint64 CellEntry(int x, int y)
		=> ((uint64)(x + CellBias) << (CellBits + OrdinalBits)) | ((uint64)(y + CellBias) << OrdinalBits);

	private static bool Positive(float value) => value > 0 && value <= float.MaxValue;

	private static bool Finite(Vector2D value)
		=> PhysicsMath.Abs(value.x) <= float.MaxValue && PhysicsMath.Abs(value.y) <= float.MaxValue;
}
