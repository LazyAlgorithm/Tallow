using Stampede2D.Colliders;

namespace Stampede2D.Fluids;

public struct FluidParameters
{
	public float particleRadius; // m
	public float supportRadius; // m
	public float particleMass; // kg
	public float restDensity; // kg/m²
	public float viscosity; // Dimensionless blend in [0, 1].
	public bool useBounds;
	public AABB bounds; // Inclusive limits on particle centers, in m.
}

public enum FluidNeighborResult
{
	Success,
	PairCapacityExceeded,
	NeighborLimitExceeded
}

public struct FluidNeighborPair
{
	// Particle ordinals in ascending token order, with a < b.
	public int a;
	public int b;
}

public struct FluidNeighborStats
{
	public int requiredPairs;
	public int publishedPairs;
	public int peakNeighbors;
	public int candidateChecks;
}

public enum FluidStepResult
{
	Success,
	InvalidInput,
	PairCapacityExceeded,
	NeighborLimitExceeded,
	InvalidState
}

public struct FluidStepStats
{
	public int completedIterations;
	public int peakPairs;
	public int peakNeighbors;
	public int candidateChecks;
}
