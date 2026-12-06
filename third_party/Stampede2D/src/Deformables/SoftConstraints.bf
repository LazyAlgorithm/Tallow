using System;
using Stampede2D.Globals;

namespace Stampede2D.Deformables;

public enum SoftConstraintKind
{
	Stretch,
	Area,
	Bend,
	Weld // cloth seam endpoint pair
}

// A copied row in canonical solve order. A distance row has no third vertex;
// its rest axis gives coincident endpoints a deterministic separation direction.
public struct SoftConstraintRow
{
	public SoftConstraintKind kind;
	public ParticleHandle a;
	public ParticleHandle b;
	public ParticleHandle c;
	public float restValue;
	public Vector2D restAxis;
	public float compliance;
	public float dampingRate;
}

// Borrows one particle pool, which must outlive this solver. Creation and
// stepping are explicit. There is no worker dispatch or rigid-world state.
public class SoftConstraints
{
	public const int MaxRows = 8192;
	public const int Iterations = 4;
	private const int ClothOverlapIterations = 32;
	private const double ClothAreaAndBendRelaxation = 0.125;
	public const float StretchCompliance = 1e-6f;
	public const float AreaCompliance = 1e-6f;
	public const float BendCompliance = 1e-5f;

	private struct Displacement
	{
		public double x;
		public double y;
	}

	private readonly ParticleStorage pool;
	private SoftConstraintRow[] rows ~ delete _;
	private Displacement[] multipliers ~ delete _;
	private Displacement[] corrections ~ delete _;
	private int count;

	private this(ParticleStorage pool, int reservation)
	{
		this.pool = pool;
		rows = new SoftConstraintRow[reservation];
		multipliers = new Displacement[reservation];
		corrections = new Displacement[reservation > 0 ? pool.GetStats().reservedCapacity : 0];
	}

	public static ParticleResult Create(ParticleStorage pool, int reservation, out SoftConstraints constraints)
	{
		constraints = null;
		if (pool == null || reservation < 0)
			return .InvalidInput;
		if (reservation > MaxRows)
			return .CapacityExceeded;
		constraints = new .(pool, reservation);
		return .Success;
	}

	public int Capacity => rows.Count;
	public int ReservedBytes => rows.Count * (sizeof(SoftConstraintRow) + sizeof(Displacement))
		+ corrections.Count * sizeof(Displacement);
	public int Count
	{
		get
		{
			using (pool.[Friend]syncMonitor.Enter())
				return count;
		}
	}

	public bool TryGetAt(int ordinal, out SoftConstraintRow row)
	{
		row = default;
		using (pool.[Friend]syncMonitor.Enter())
		{
			if (ordinal < 0 || ordinal >= count)
				return false;
			row = rows[ordinal];
			return true;
		}
	}

	// Drops all rows and retains the reservation. Reauthor topology after
	// retiring any participating particle; stale rows reject a whole substep.
	public void Clear()
	{
		using (pool.[Friend]syncMonitor.Enter())
			count = 0;
	}

	public ParticleResult AddStretch(ParticleHandle a, ParticleHandle b, float compliance = StretchCompliance, float dampingRate = 0)
		=> Add(.Stretch, a, b, default, compliance, dampingRate);

	// Connect the opposite vertices of two adjacent triangles to resist
	// in-plane bending. Stretch and bend have separate row keys.
	public ParticleResult AddBend(ParticleHandle a, ParticleHandle b, float compliance = BendCompliance, float dampingRate = 0)
		=> Add(.Bend, a, b, default, compliance, dampingRate);

	// Vertices must wind counterclockwise in the authored rest configuration.
	public ParticleResult AddArea(ParticleHandle a, ParticleHandle b, ParticleHandle c, float compliance = AreaCompliance, float dampingRate = 0)
		=> Add(.Area, a, b, c, compliance, dampingRate);

	private ParticleResult Add(SoftConstraintKind kind, ParticleHandle a, ParticleHandle b, ParticleHandle c,
		float compliance, float dampingRate)
	{
		using (pool.[Friend]syncMonitor.Enter())
		{
			bool area = kind == .Area;
			if (!pool.[Friend]IsLive(a) || !pool.[Friend]IsLive(b) || (area && !pool.[Friend]IsLive(c)))
				return .InvalidHandle;
			if (!(compliance >= 0 && compliance <= float.MaxValue && dampingRate >= 0 && dampingRate <= float.MaxValue)
				|| a.token == b.token || (area && (a.token == c.token || b.token == c.token)))
				return .InvalidInput;

			SoftConstraintRow row = .();
			row.kind = kind;
			row.compliance = compliance;
			row.dampingRate = dampingRate;
			if (area && b.token < a.token && b.token < c.token)
				(row.a, row.b, row.c) = (b, c, a);
			else if (area && c.token < a.token && c.token < b.token)
				(row.a, row.b, row.c) = (c, a, b);
			else if (!area && b.token < a.token)
				(row.a, row.b) = (b, a);
			else
				(row.a, row.b, row.c) = (a, b, c);

			Vector2D[] positions = pool.[Friend]positions;
			row.restValue = Evaluate(row, positions, let restGradient, ?, ?);
			if (!(kind == .Weld ? row.restValue == 0 : row.restValue > 0 && row.restValue <= float.MaxValue))
				return .InvalidInput;
			if (!area)
				row.restAxis = -restGradient;

			int first = LowerBound(row);
			if (first < count && !Before(row, rows[first]))
				return .InvalidInput;
			if (count == rows.Count)
				return .CapacityExceeded;
			for (int i = count; i > first; i--)
				rows[i] = rows[i - 1];
			rows[first] = row;
			count++;
			return .Success;
		}
	}

	private int LowerBound(SoftConstraintRow row)
	{
		int first = 0;
		int end = count;
		while (first < end)
		{
			int middle = first + (end - first) / 2;
			if (Before(rows[middle], row))
				first = middle + 1;
			else
				end = middle;
		}
		return first;
	}

	private int WeldIndex(ParticleHandle a, ParticleHandle b)
	{
		var key = SoftConstraintRow { kind = .Weld, a = a, b = b };
		if (a.token > b.token)
			(key.a, key.b) = (b, a);
		int index = LowerBound(key);
		return (index < count && !Before(key, rows[index])) ? index : -1;
	}

	private void RemoveWeld(ParticleHandle a, ParticleHandle b)
	{
		int index = WeldIndex(a, b);
		if (index < 0)
			return;
		count--;
		for (int i = index; i < count; i++)
			rows[i] = rows[i + 1];
	}

	private double WeldReactionSquared(ParticleHandle a, ParticleHandle b)
	{
		int index = WeldIndex(a, b);
		if (index < 0)
			return 0;
		let reaction = multipliers[index];
		return reaction.x * reaction.x + reaction.y * reaction.y;
	}

	private static bool Before(SoftConstraintRow a, SoftConstraintRow b)
	{
		if (a.kind != b.kind)
			return (int)a.kind < (int)b.kind;
		if (a.a.token != b.a.token)
			return a.a.token < b.a.token;
		if (a.kind != .Area)
			return a.b.token < b.b.token;
		uint64 aMiddle = Math.Min(a.b.token, a.c.token);
		uint64 bMiddle = Math.Min(b.b.token, b.c.token);
		if (aMiddle != bMiddle)
			return aMiddle < bMiddle;
		return Math.Max(a.b.token, a.c.token) < Math.Max(b.b.token, b.c.token);
	}

	// Predict, project, then commit as one monitored operation. Failure leaves
	// positions, velocities, previous positions and accumulated forces intact.
	public ParticleResult Step(float delta, Vector2D gravity)
	{
		if (!ParticleStorage.[Friend]ValidSubstep(delta, gravity))
			return .InvalidInput;
		using (pool.[Friend]syncMonitor.Enter())
		{
			ParticleResult result = Predict(delta, gravity);
			if (result == .Success)
				pool.[Friend]CommitPrediction();
			return result;
		}
	}

	// The caller holds the particle lock and decides when to publish the prediction.
	private ParticleResult Predict(float delta, Vector2D gravity, ClothSeams cloth = null, SoftRigidCoupling boundaries = null,
		ClothSelfCollision selfCollision = null)
	{
		if (!RowsAreLive())
			return .InvalidHandle;
		if (!pool.[Friend]Predict(delta, gravity))
			return .InvalidInput;
		if (count == 0)
		{
			if (selfCollision != null && (!selfCollision.Project() || !PredictionIsFinite()))
				return .InvalidInput;
			return .Success;
		}
		cloth?.SampleStrain(pool.[Friend]nextPositions);
		double inverseDeltaSquared = 1.0 / ((double)delta * delta);
		ResetProjection();
		if (boundaries != null && boundaries.[Friend]HasDeepOverlap())
		{
			// Settle deeply overlapping placements without turning the position
			// correction into launch velocity. Normal motion still uses four passes.
			if (!ProjectPasses(inverseDeltaSquared, boundaries, ClothOverlapIterations, null))
				return .InvalidInput;
			boundaries.[Friend]ProjectBoundaries();
			ResetProjection();
		}
		if (!ProjectPasses(inverseDeltaSquared, boundaries, Iterations, selfCollision))
			return .InvalidInput;

		Vector2D[] velocity = pool.[Friend]nextVelocities;
		float[] masses = pool.[Friend]inverseMasses;
		for (int slot in pool.[Friend]activeSlots)
		{
			if (masses[slot] == 0)
				continue;
			// Add the projected displacement to the kick-drift motion
			// before rounding it into a world-space position.
			velocity[slot] += .((float)(corrections[slot].x / delta), (float)(corrections[slot].y / delta));
		}
		for (int i = 0; i < count; i++)
		{
			if (rows[i].dampingRate > 0)
				Damp(rows[i], delta);
		}
		return PredictionIsFinite() ? .Success : .InvalidInput;
	}

	private void ResetProjection()
	{
		for (int i = 0; i < count; i++)
			multipliers[i] = default;
		for (int slot in pool.[Friend]activeSlots)
			corrections[slot] = default;
	}

	private bool ProjectPasses(double inverseDeltaSquared, SoftRigidCoupling boundaries, int passes, ClothSelfCollision selfCollision)
	{
		let normals = boundaries?.[Friend]projectionNormals;
		int materialCount = count;
		while (materialCount > 0 && rows[materialCount - 1].kind == .Weld)
			materialCount--;
		for (int pass = 0; pass < passes; pass++)
		{
			boundaries?.[Friend]ProjectBoundaries();
			// With rigid contacts, finish the material solve with stretch so area
			// and bend corrections cannot dominate the contact-induced compression.
			for (int offset = 0; offset < materialCount; offset++)
			{
				int i = boundaries == null ? offset : materialCount - 1 - offset;
				if (!Project(rows[i], inverseDeltaSquared, ref multipliers[i].x, normals))
					return false;
			}
			for (int i = materialCount; i < count; i++)
				ProjectWeld(rows[i], ref multipliers[i]);
			if (selfCollision != null && !selfCollision.Project())
				return false;
		}
		return true;
	}

	private bool RowsAreLive()
	{
		for (int i = 0; i < count; i++)
		{
			ref SoftConstraintRow row = ref rows[i];
			if (!pool.[Friend]IsLive(row.a) || !pool.[Friend]IsLive(row.b)
				|| (row.kind == .Area && !pool.[Friend]IsLive(row.c)))
				return false;
		}
		return true;
	}

	private bool PredictionIsFinite()
	{
		for (int slot in pool.[Friend]activeSlots)
		{
			if (!ParticleStorage.[Friend]FiniteBounds(pool.[Friend]nextPositions[slot], pool.[Friend]radii[slot])
				|| !ParticleStorage.[Friend]Finite(pool.[Friend]nextVelocities[slot]))
				return false;
		}
		return true;
	}

	private static float Evaluate(SoftConstraintRow row, Vector2D[] positions, out Vector2D ga, out Vector2D gb, out Vector2D gc)
	{
		Vector2D ab = positions[row.b.index] - positions[row.a.index];
		if (row.kind == .Area)
		{
			Vector2D ac = positions[row.c.index] - positions[row.a.index];
			gb = Vector2D.Cross(ac, 0.5f);
			gc = Vector2D.Cross(0.5f, ab);
			ga = -gb - gc;
			return 0.5f * Vector2D.Cross(ab, ac);
		}
		float length = ab.Length;
		gb = length > 0 ? ab / length : row.restAxis;
		ga = -gb;
		gc = .Zero;
		return length;
	}

	private double InverseEffectiveMass(SoftConstraintRow row, Vector2D ga, Vector2D gb, Vector2D gc)
	{
		float[] masses = pool.[Friend]inverseMasses;
		double weight = (double)masses[row.a.index] * ga.LengthSquared + (double)masses[row.b.index] * gb.LengthSquared;
		if (row.kind == .Area)
			weight += (double)masses[row.c.index] * gc.LengthSquared;
		return weight;
	}

	private void ProjectWeld(SoftConstraintRow row, ref Displacement lambda)
	{
		let next = pool.[Friend]nextPositions;
		let masses = pool.[Friend]inverseMasses;
		double weight = (double)masses[row.a.index] + masses[row.b.index];
		if (weight == 0)
			return;
		let a = next[row.a.index];
		let b = next[row.b.index];
		double x = ((double)b.x - a.x) / weight;
		double y = ((double)b.y - a.y) / weight;
		lambda.x += x;
		lambda.y += y;
		ApplyVertex(next, row.a.index, .(1, 0), x, true);
		ApplyVertex(next, row.b.index, .(-1, 0), x, true);
		ApplyVertex(next, row.a.index, .(0, 1), y, true);
		ApplyVertex(next, row.b.index, .(0, -1), y, true);
	}

	private static Vector2D FreeGradient(Vector2D gradient, Vector2D normal, double numerator)
	{
		float alignment = Vector2D.Dot(gradient, normal);
		if ((double)alignment * numerator < 0)
			return gradient - normal * alignment;
		return gradient;
	}

	private bool Project(SoftConstraintRow row, double inverseDeltaSquared, ref double lambda, Vector2D[] normals)
	{
		Vector2D[] next = pool.[Friend]nextPositions;
		float value = Evaluate(row, next, var ga, var gb, var gc);
		double alpha = row.compliance * inverseDeltaSquared;
		double numerator = (double)row.restValue - value - alpha * lambda;
		if (normals != null)
		{
			ga = FreeGradient(ga, normals[row.a.index], numerator);
			gb = FreeGradient(gb, normals[row.b.index], numerator);
			if (row.kind == .Area)
				gc = FreeGradient(gc, normals[row.c.index], numerator);
		}
		double weight = InverseEffectiveMass(row, ga, gb, gc);
		if (!(PhysicsMath.Abs(value) <= float.MaxValue && weight >= 0 && weight <= double.MaxValue))
			return false;
		if (weight == 0)
			return true;
		double change = numerator / (weight + alpha);
		// Relax the area and bend multiplier updates while the boundary constrains
		// particle motion. This preserves the XPBD compliance of each row.
		if (normals != null && row.kind != .Stretch)
			change *= ClothAreaAndBendRelaxation;
		lambda += change;
		Apply(row, next, ga, gb, gc, change, true);
		return true;
	}

	private void Damp(SoftConstraintRow row, float delta)
	{
		Evaluate(row, pool.[Friend]nextPositions, let ga, let gb, let gc);
		double weight = InverseEffectiveMass(row, ga, gb, gc);
		if (weight == 0)
			return;
		Vector2D[] velocity = pool.[Friend]nextVelocities;
		double speed = (double)Vector2D.Dot(ga, velocity[row.a.index]) + Vector2D.Dot(gb, velocity[row.b.index]);
		if (row.kind == .Area)
			speed += Vector2D.Dot(gc, velocity[row.c.index]);
		double rateStep = (double)row.dampingRate * delta;
		Apply(row, velocity, ga, gb, gc, -speed * (rateStep / (1.0 + rateStep)) / weight, false);
	}

	private void Apply(SoftConstraintRow row, Vector2D[] values, Vector2D ga, Vector2D gb, Vector2D gc, double change, bool trackDisplacement)
	{
		ApplyVertex(values, row.a.index, ga, change, trackDisplacement);
		ApplyVertex(values, row.b.index, gb, change, trackDisplacement);
		if (row.kind == .Area)
			ApplyVertex(values, row.c.index, gc, change, trackDisplacement);
	}

	private void ApplyVertex(Vector2D[] values, int slot, Vector2D gradient, double change, bool trackDisplacement)
	{
		float mass = pool.[Friend]inverseMasses[slot];
		if (mass > 0)
		{
			double scale = mass * change;
			double x = gradient.x * scale;
			double y = gradient.y * scale;
			values[slot] += .((float)x, (float)y);
			if (trackDisplacement)
			{
				corrections[slot].x += x;
				corrections[slot].y += y;
			}
		}
	}
}
