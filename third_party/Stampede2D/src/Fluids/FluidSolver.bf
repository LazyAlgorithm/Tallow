using System;
using Stampede2D.Deformables;

namespace Stampede2D.Fluids;

extension FluidStorage
{
	public const int DensityIterations = 4;
	public const float MaxSubstep = ParticleStorage.MaxSubstep;
	private const double GradientRegularizer = 1e-6;
	private const double KernelScale = 1.2732395447351626862; // 4 / pi

	private struct SolverVector
	{
		public double x;
		public double y;

		public double LengthSquared => x * x + y * y;
	}

	private struct DensityRow
	{
		public double relativeDensity;
		public double neighborGradientSquared;
		public double lambda;
	}

	private DensityRow[] densityRows ~ delete _;
	private SolverVector[] sums ~ delete _;
	private Vector2D[] velocities ~ delete _;
	private uint32[] solverPairs ~ delete _;

	private int SolverReservedBytes => densityRows.Count * (sizeof(DensityRow) + sizeof(SolverVector) + sizeof(Vector2D))
		+ solverPairs.Count * sizeof(uint32);

	private void ReserveSolver(int capacity, int pairCapacity)
	{
		densityRows = new DensityRow[capacity];
		sums = new SolverVector[capacity];
		velocities = new Vector2D[capacity];
		solverPairs = new uint32[pairCapacity];
	}

	// Advance one substep. Bounds are inclusive center limits as in Create and
	// Set. The published particles and neighbor list change only on success.
	public FluidStepResult Step(float delta, Vector2D gravity, out FluidStepStats stats)
		=> StepCoupled(delta, gravity, out stats, null);

	private FluidStepResult StepCoupled(float delta, Vector2D gravity, out FluidStepStats stats, WorldFluids boundary)
	{
		stats = default;
		if (!(delta > 0 && delta <= MaxSubstep) || !Finite(gravity))
			return .InvalidInput;

		using (syncMonitor.Enter())
		using (particles.[Friend]syncMonitor.Enter())
		{
			let slots = particles.[Friend]activeSlots;
			int count = slots.Count;
			for (int i = 0; i < count; i++)
			{
				int slot = slots[i];
				let velocity = particles.[Friend]velocities[slot] + gravity * delta;
				let previous = particles.[Friend]positions[slot];
				var position = previous + velocity * delta;
				if (boundary != null)
				{
					velocities[i] = .Zero;
					position = boundary.Project(i, previous, position, true, ref velocities[i]);
				}
				if (!Finite(velocity) || !TryProject(position, out positions[i]))
					return .InvalidState;
			}

			double h = parameters.supportRadius;
			double invH2 = 1.0 / (h * h);
			double self = KernelScale * invH2 * parameters.particleMass / parameters.restDensity;
			double gradientScale = -6.0 * invH2 * self;
			var result = BuildSolverNeighbors(count, ref stats, var pairCount);
			for (int pass = 0; pass < DensityIterations; pass++)
			{
				if (result != .Success)
					return result;
				ProjectDensity(count, pairCount, invH2, self, gradientScale);
				double scale = boundary == null ? 1 : BoundaryPressureScale(count);
				for (int i = 0; i < count; i++)
				{
					Vector2D corrected = .((float)(positions[i].x + sums[i].x * scale), (float)(positions[i].y + sums[i].y * scale));
					if (boundary != null)
					{
						corrected = boundary.Project(i, positions[i], corrected, false, ref velocities[i]);
					}
					if (!TryProject(corrected, out positions[i]))
						return .InvalidState;
				}
				stats.completedIterations++;
				result = BuildSolverNeighbors(count, ref stats, out pairCount);
			}
			if (result != .Success)
				return result;

			for (int i = 0; i < count; i++)
			{
				let previous = particles.[Friend]positions[slots[i]];
				Vector2D velocity = .((float)(((double)positions[i].x - previous.x) / delta),
					(float)(((double)positions[i].y - previous.y) / delta));
				if (boundary != null)
					velocity -= velocities[i] / delta;
				if (!Finite(velocity))
					return .InvalidState;
				velocities[i] = WallVelocity(positions[i], velocity);
				sums[i] = default;
			}
			ApplyViscosity(pairCount, invH2);
			for (int i = 0; i < count; i++)
			{
				Vector2D velocity = .((float)(velocities[i].x + sums[i].x), (float)(velocities[i].y + sums[i].y));
				if ((boundary != null && !boundary.Exchange(i, positions[i], ref velocity)) || !Finite(velocity))
					return .InvalidState;
				velocities[i] = WallVelocity(positions[i], velocity);
			}

			for (int i = 0; i < count; i++)
			{
				int slot = slots[i];
				particles.[Friend]previousPositions[slot] = particles.[Friend]positions[slot];
				particles.[Friend]positions[slot] = positions[i];
				particles.[Friend]velocities[slot] = velocities[i];
			}
			let oldPairs = pairs;
			pairs = solverPairs;
			solverPairs = oldPairs;
			publishedPairs = pairCount;
			return .Success;
		}
	}

	private bool TryProject(Vector2D candidate, out Vector2D position)
	{
		position = candidate;
		if (!Finite(candidate))
			return false;
		if (parameters.useBounds)
			position = candidate.Clamp(parameters.bounds.min, parameters.bounds.max);
		return Supports(position) && ParticleStorage.[Friend]FiniteBounds(position, parameters.particleRadius);
	}

	private Vector2D WallVelocity(Vector2D position, Vector2D velocity)
	{
		if (!parameters.useBounds)
			return velocity;
		Vector2D result = velocity;
		let bounds = parameters.bounds;
		if ((position.x <= bounds.min.x && result.x < 0) || (position.x >= bounds.max.x && result.x > 0))
			result.x = 0;
		if ((position.y <= bounds.min.y && result.y < 0) || (position.y >= bounds.max.y && result.y > 0))
			result.y = 0;
		return result;
	}

	private FluidStepResult BuildSolverNeighbors(int count, ref FluidStepStats stats, out int pairCount)
	{
		let result = BuildNeighbors(count, solverPairs, let neighbors);
		pairCount = neighbors.publishedPairs;
		stats.peakPairs = Math.Max(stats.peakPairs, neighbors.requiredPairs);
		stats.peakNeighbors = Math.Max(stats.peakNeighbors, neighbors.peakNeighbors);
		stats.candidateChecks += neighbors.candidateChecks;
		switch (result)
		{
		case .Success: return .Success;
		case .PairCapacityExceeded: return .PairCapacityExceeded;
		case .NeighborLimitExceeded: return .NeighborLimitExceeded;
		}
	}

	private void ProjectDensity(int count, int pairCount, double invH2, double self, double gradientScale)
	{
		for (int i = 0; i < count; i++)
		{
			densityRows[i] = .() { relativeDensity = self };
			sums[i] = default;
		}
		for (int i = 0; i < pairCount; i++)
		{
			PairGeometry(i, invH2, let a, let b, let dx, let dy, let t, ?);
			double density = self * t * t * t;
			double scale = gradientScale * t * t;
			double gx = dx * scale;
			double gy = dy * scale;
			double squared = gx * gx + gy * gy;
			densityRows[a].relativeDensity += density;
			densityRows[b].relativeDensity += density;
			densityRows[a].neighborGradientSquared += squared;
			densityRows[b].neighborGradientSquared += squared;
			Accumulate(a, b, gx, gy);
		}
		for (int i = 0; i < count; i++)
		{
			ref DensityRow row = ref densityRows[i];
			double compression = Math.Max(row.relativeDensity - 1.0, 0.0);
			row.lambda = -compression / (row.neighborGradientSquared + sums[i].LengthSquared + GradientRegularizer);
			sums[i] = default;
		}
		for (int i = 0; i < pairCount; i++)
		{
			PairGeometry(i, invH2, let a, let b, let dx, let dy, let t, ?);
			double scale = (densityRows[a].lambda + densityRows[b].lambda) * gradientScale * t * t;
			Accumulate(a, b, dx * scale, dy * scale);
		}
	}

	// Wall projection can bring distinct particles arbitrarily close together.
	// Scale the whole pass uniformly to preserve symmetric pressure exchange.
	private double BoundaryPressureScale(int count)
	{
		double radius = parameters.particleRadius;
		double limit = radius * radius;
		double peak = limit;
		for (int i < count)
			peak = Math.Max(peak, sums[i].LengthSquared);
		return peak == limit ? 1 : radius / Math.Sqrt(peak);
	}

	private void ApplyViscosity(int pairCount, double invH2)
	{
		double blend = (double)parameters.viscosity / MaxNeighbors;
		if (blend == 0)
			return;
		for (int i = 0; i < pairCount; i++)
		{
			PairGeometry(i, invH2, let a, let b, let dx, let dy, let t, let distanceSquared);
			if (distanceSquared == 0)
				continue;
			double relativeX = (double)velocities[b].x - velocities[a].x;
			double relativeY = (double)velocities[b].y - velocities[a].y;
			double scale = blend * t * t * t * (relativeX * dx + relativeY * dy) / distanceSquared;
			Accumulate(a, b, dx * scale, dy * scale);
		}
	}

	[Inline]
	private void PairGeometry(int index, double invH2, out int a, out int b, out double dx, out double dy,
		out double weightBase, out double distanceSquared)
	{
		uint32 packed = solverPairs[index];
		a = (int)(packed >> OrdinalBits);
		b = (int)(packed & OrdinalMask);
		dx = (double)positions[a].x - positions[b].x;
		dy = (double)positions[a].y - positions[b].y;
		distanceSquared = dx * dx + dy * dy;
		weightBase = Math.Max(1.0 - distanceSquared * invH2, 0.0);
	}

	[Inline]
	private void Accumulate(int a, int b, double x, double y)
	{
		sums[a].x += x;
		sums[a].y += y;
		sums[b].x -= x;
		sums[b].y -= y;
	}
}
